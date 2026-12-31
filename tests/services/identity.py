"""Run the rendered HTTPS ingress against disposable outpost and app fixtures."""
import http.client
import http.server
import json
from pathlib import Path
import socket
import ssl
import subprocess
import sys
import threading
import time

hosts = json.loads(Path(sys.argv[1]).read_text())
root = Path.cwd()
calls = []


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.server is auth:
            assert self.path == "/outpost.goauthentik.io/auth/nginx", self.path
            assert self.headers["X-Original-URL"].startswith("https://" + self.headers["Host"] + "/")
            self.send_response({"yes": 200, "no": 403, "error": 500}.get(self.headers["Cookie"], 401))
            self.send_header("X-Authentik-Uid", "verified")
        elif self.path == "/api/dashboards/uid/arbor-registry":
            # Homepage's outpost cookie alone must never grant dashboard access.
            self.send_response({"viewer": 200, "denied": 403}.get(self.headers["Cookie"], 401))
        else:
            calls.append(self.headers)
            self.send_response(200)
        self.end_headers()


def backend():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


auth, app = backend(), backend()
processes = []
context = ssl.create_default_context(cafile="pki/ca.pem")
Path("depot.conf").write_text('proxy_set_header X-Arbor-Proxy-Key "fixture";\n')


def request(port, name, path, cookie, expected):
    host = name + ".arbor.home.arpa"
    with socket.create_connection(("127.0.0.1", port), timeout=5) as raw:
        conn = http.client.HTTPSConnection(host, context=context)
        conn.sock = context.wrap_socket(raw, server_hostname=host)
        conn.request("GET", path, headers={"Cookie": cookie, "X-Arbor-Subject": "forged",
                                          "X-Arbor-Proxy-Key": "forged"})
        response = conn.getresponse()
        assert response.status == expected, (port, host, path, response.status)
        if expected == 302 and name == "grafana":
            assert response.headers["Location"].endswith("/login?redirectTo=/d/arbor-registry")
        elif expected == 302:
            assert response.headers["Location"].startswith(f"https://{host}/outpost.goauthentik.io/start?")
        conn.close()


try:
    for i, (host, cfg) in enumerate(hosts.items()):
        port = 23443 + i
        guard = Path(cfg["guard"]).read_text()
        assert guard.index("fib daddr type local tcp dport") < guard.index('iifname { "lo", "tailscale0" }')
        assert ("19096" if not i else "8095") in guard
        conf = Path(cfg["nginx"]).read_text()
        if i:
            assert "proxy_cookie_flags ~ secure;" in conf
        assert all(line.strip().startswith("listen " + cfg["ip"] + ":")
                   for line in conf.splitlines() if line.strip().startswith("listen "))
        conf = (conf.replace(cfg["ip"] + ":443", f"127.0.0.1:{port}")
                .replace(cfg["ip"] + ":80", f"127.0.0.1:{23080+i}")
                .replace("https://100.110.27.100", "https://127.0.0.1:23443")
                .replace("100.97.17.20", "127.0.0.1")
                .replace("100.64.0.0/10", "127.0.0.0/8")
                .replace("worker_processes auto;", "worker_processes 1;")
                .replace("/run/nginx/nginx.pid", str(root / f"{host}.pid"))
                .replace("/var/log/nginx/access.log", str(root / "access.log"))
                .replace("/var/lib/arbor-identity/ca.pem", str(root / "pki/ca.pem"))
                .replace("/var/lib/arbor-identity/", str(root / "pki" / host) + "/")
                .replace("/run/arbor-identity/depot.conf", str(root / "depot.conf"))
                .replace("127.0.0.1:9000", f"127.0.0.1:{auth.server_port}"))
        for upstream in (3080, 3200, 19099, 19095, 19097):
            conf = conf.replace(f"127.0.0.1:{upstream}", f"127.0.0.1:{app.server_port}")
        # On the primary, simulate a distinct peer address for local browser requests.
        if not i:
            conf = conf.replace("127.0.0.1 $http_x_original_url;", "127.0.0.2 $http_x_original_url;")
        else:
            conf = conf.replace("proxy_ssl_verify on;", "proxy_bind 127.0.0.2; proxy_ssl_verify on;")
        conf = conf.replace("allow 127.0.0.1;", "allow 127.0.0.2;")
        file = root / f"{host}.conf"
        file.write_text(conf)
        proc = subprocess.Popen(["nginx", "-e", "stderr", "-c", str(file)])
        processes.append(proc)
        for _ in range(100):
            assert proc.poll() is None
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.1):
                    break
            except OSError:
                time.sleep(0.05)
        if not i:
            for path in ["/arbor/registry", "/arbor/coordination"]:
                request(port, "grafana", path, "yes", 302)
                request(port, "grafana", path, "denied", 403)
                request(port, "grafana", path, "viewer", 200)
        for name in ["home", host] + ([] if i else ["depot", "launcher", "munda"]):
            before = len(calls)
            request(port, name, "/", "", 302)
            request(port, name, "/api/services", "", 401)
            request(port, name, "/api/services", "no", 403)
            request(port, name, "/api/services", "error", 500)
            assert len(calls) == before
            request(port, name, "/api/services", "yes", 200)
            assert len(calls) == before + 1
            if name == "depot":
                assert calls[-1].get_all("X-Arbor-Subject") == ["verified"]
                assert calls[-1].get_all("X-Arbor-Proxy-Key") == ["fixture"]
                request(port, name, "/api/depot-lan-access", "yes", 404)
finally:
    for proc in processes:
        proc.terminate()
        proc.wait(timeout=5)
