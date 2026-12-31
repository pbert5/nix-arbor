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
staged = "homepage-only" in sys.argv
web = "web" in sys.argv
calls = []


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.server is auth:
            assert self.path == "/outpost.goauthentik.io/auth/nginx", self.path
            assert self.headers["X-Original-URL"].startswith("https://" + self.headers["Host"] + "/")
            self.send_response({"admin": 200, "games": 200, "missing": 200, "yes": 200, "viewer": 200, "denied": 200, "no": 403, "error": 500}.get(self.headers["Cookie"], 401))
            self.send_header("X-Authentik-Uid", "verified")
            if self.headers["Cookie"] != "missing":
                self.send_header("X-Authentik-Username", "verified-user")
            self.send_header("X-Authentik-Groups", {
                "admin": "arbor-homepage|authentik Admins",
                "games": "arbor-warhammer|arbor-homepage|arbor-romm",
                "viewer": "arbor-homepage|arbor-grafana",
                "missing": "arbor-grafana|authentik Admins",
            }.get(self.headers["Cookie"], "arbor-homepage|arbor-administrators|arbor-grafana-extra|xauthentik Admins"))
        elif self.path == "/api/dashboards/uid/arbor-registry":
            # Homepage's outpost cookie alone must never grant dashboard access.
            self.send_response({"viewer": 200, "denied": 403}.get(self.headers["Cookie"], 401))
        else:
            calls.append(self.headers)
            self.send_response(200)
            if self.headers["Host"] in ("arbor.home.arpa", "r640-0.arbor.home.arpa"):
                self.send_header("X-Arbor-User", "untrusted")
                self.send_header("X-Arbor-Admin", "untrusted")
        self.end_headers()


    do_HEAD = do_GET

def backend():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


auth, app = backend(), backend()
processes = []
context = ssl.create_default_context(cafile="pki/ca.pem")
Path("depot.conf").write_text('proxy_set_header X-Arbor-Proxy-Key "fixture";\n')


def request(port, name, path, cookie, expected, method="GET"):
    host = name + ".arbor.home.arpa" if name else "arbor.home.arpa"
    with socket.create_connection(("127.0.0.1", port), timeout=5) as raw:
        conn = http.client.HTTPSConnection(host, context=context)
        conn.sock = context.wrap_socket(raw, server_hostname=host)
        conn.request(method, path, headers={"Cookie": cookie, "X-Arbor-Subject": "forged",
                                          "X-Authentik-Username": "forged", "X-Arbor-Admin": "forged",
                                          "X-Authentik-Groups": "arbor-grafana|authentik Admins", "X-Arbor-Proxy-Key": "forged"})
        response = conn.getresponse()
        assert response.status == expected, (port, host, path, response.status)
        if name in ("", "r640-0") and expected == 200 and cookie != "missing" and not path.startswith("/api/arbor/"):
            assert response.headers.get_all("X-Arbor-User") == ["verified-user"]
            assert "no-store" in response.headers["Cache-Control"]
        else:
            assert "X-Arbor-User" not in response.headers
        if expected == 308:
            assert response.headers["Location"] == "https://arbor.home.arpa" + path
        elif name == "auth" and expected == 200:
            assert b"Trust Arbor on this device" in response.read()
        elif expected == 302 and name == "grafana" and path.startswith("/arbor/"):
            assert response.headers["Location"].endswith("/login?redirectTo=/d/arbor-registry")
        elif expected == 302:
            assert response.headers["Location"].startswith(f"https://{host}/outpost.goauthentik.io/start?")
        conn.close()
        return response.headers


try:
    for i, (host, cfg) in enumerate(hosts.items()):
        port = 23443 + i
        guard = Path(cfg["guard"]).read_text()
        if not staged:
            assert guard.index("fib daddr type local tcp dport") < guard.index('iifname { "lo", "tailscale0" }')
        assert ("19096" if not i else "8095") in guard
        conf = Path(cfg["nginx"]).read_text()
        assert ("127.0.0.1:3080" in conf) == (i == 0)
        if i and not staged:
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
                .replace("/var/lib/arbor-identity/public/", str(root / "central/public") + "/")
                .replace("/var/lib/arbor-identity/", str(root / "pki" / host) + "/")
                .replace("/run/arbor-identity/depot.conf", str(root / "depot.conf"))
                .replace("127.0.0.1:9000", f"127.0.0.1:{auth.server_port}"))
        for upstream in (3080, 3081, 3082, 3200, 19099, 19095, 19097, 19096, 8095):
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
        for domain in ["arbor.home.arpa", "home.arbor.home.arpa"]:
            connection = http.client.HTTPConnection("127.0.0.1", 23080+i, timeout=4)
            connection.request("GET", "/?a=1", headers={"Host":domain})
            response = connection.getresponse()
            assert response.status == 308 and response.headers["Location"] == "https://arbor.home.arpa/?a=1"
            connection.close()
        request(port, "home", "/?a=1", "", 308)
        if not i:
            request(port, "auth", "/trust/", "", 200)
            request(port, "", "/", "yes", 200, method="HEAD")
            request(port, host, "/", "", 302, method="HEAD")
            connection = http.client.HTTPConnection("127.0.0.1", 23080, timeout=4)
            connection.request("GET", "/trust/", headers={"Host":"auth.arbor.home.arpa"})
            response = connection.getresponse()
            assert response.status == 200 and b"Trust Arbor on this device" in response.read()
            for filename, mime_type in [
                ("Arbor-Home-CA.cer", "application/x-x509-ca-cert"),
                ("arbor-home-ca.crt", "application/x-pem-file"),
            ]:
                connection.request("GET", "/trust/" + filename, headers={"Host": "auth.arbor.home.arpa"})
                response = connection.getresponse()
                assert response.status == 200, (filename, response.status)
                assert response.headers["Content-Type"] == mime_type
                assert response.headers["Cache-Control"] == "no-store"
                assert response.read() == (root / "guide" / filename).read_bytes()
            connection.close()
        if not i and web:
            for name in ("", host):
                for cookie, expected in [("yes", []), ("missing", []), ("admin", ["Admin"]),
                                         ("games", ["Games", "RomM"]), ("viewer", ["Grafana"])]:
                    headers = request(port, name, "/", cookie, 200, "HEAD")
                    assert [key for key in ("Admin", "Games", "RomM", "Grafana")
                            if "X-Arbor-" + key in headers] == expected, headers
                    if cookie == "viewer":
                        cards = json.loads(headers["X-Arbor-Grafana"])
                        assert any(c["href"] == "https://grafana.arbor.home.arpa/d/arbor-identity" for c in cards)
                        for page in ("registry", "coordination"):
                            assert any(c["href"] == "https://grafana.arbor.home.arpa/arbor/" + page for c in cards)
                for widget, role in [("stats", "viewer"), ("alerts", "admin"), ("bans", "admin")]:
                    url = "/api/arbor/" + widget
                    before = len(calls)
                    for cookie, status in [("", 401), ("yes", 403), ("missing", 403), ("error", 500),
                                           ("viewer" if role == "admin" else "admin", 403)]:
                        request(port, name, url, cookie, status)
                    assert len(calls) == before
                    assert "no-store" in request(port, name, url + "?override=1", role, 200)["Cache-Control"]
                    assert len(calls) == before + 1 and "Cookie" not in calls[-1]
        if not i and not staged:
            for path in ["/arbor/registry", "/arbor/coordination"]:
                request(port, "grafana", path, "yes", 302)
                request(port, "grafana", path, "denied", 403)
                request(port, "grafana", path, "viewer", 200)
                if web:
                    request(port, "grafana", path, "no", 403)
        apps = [] if i or staged else ["depot", "launcher", "munda"]
        if web:
            apps += ["romm"] if i else ["grafana"]
            for name in apps:
                domain = name + ".arbor.home.arpa"
                connection = http.client.HTTPConnection("127.0.0.1", 23080+i, timeout=4)
                connection.request("GET", "/?a=1", headers={"Host":domain})
                response = connection.getresponse()
                assert response.status == 308 and response.headers["Location"] == f"https://{domain}/?a=1"
                connection.close()
        if i:
            request(port, "", "/", "yes", 404)
            request(port, host, "/?a=1", "", 308)
        for name in ([] if i else ["", host]) + apps:
            before = len(calls)
            request(port, name, "/", "", 302)
            request(port, name, "/api/services", "", 401)
            request(port, name, "/api/services", "no", 403)
            request(port, name, "/api/services", "error", 500)
            assert len(calls) == before
            request(port, name, "/api/services", "yes", 200)
            assert len(calls) == before + 1
            if name == "depot":
                assert calls[-1].get_all("X-Arbor-Subject") == (None if web else ["verified"])
                assert calls[-1].get_all("X-Arbor-Proxy-Key") == (None if web else ["fixture"])
                request(port, name, "/api/depot-lan-access", "yes", 404)
finally:
    for proc in processes:
        proc.terminate()
        proc.wait(timeout=5)
