"""Exercise both generated NixOS configurations in the build sandbox."""
import http.client
import http.server
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time

fixtures = json.loads(Path(sys.argv[1]).read_text())
hosts = fixtures["hosts"]
snapshot = fixtures["snapshot"]
processes = []


def start(*args, **kwargs):
    proc = subprocess.Popen(args, **kwargs)
    processes.append(proc)
    return proc


def ready(proc, port):
    for _ in range(200):
        assert proc.poll() is None, proc.args
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.1):
                return
        except OSError:
            time.sleep(0.05)
    raise AssertionError(proc.args)


def dns(port, name, *options):
    return subprocess.check_output(
        ["dig", "@127.0.0.1", "-p", str(port), "+time=2", "+tries=1",
         name + ".", "A", *options], text=True)


def check_dns():
    for i, (host, cfg) in enumerate(hosts.items()):
        port = 21100 + i
        core = cfg["core"]
        assert f'bind {cfg["ip"]}' in core and "forward" not in core
        path = Path(host + ".core")
        path.write_text(core.replace(cfg["ip"], "127.0.0.1")
                        .replace("100.64.0.0/10", "127.0.0.1/32")
                        .replace(":53 ", f":{port} "))
        proc = start("coredns", "-conf", str(path))
        ready(proc, port)
        for name, addresses in snapshot["records"].items():
            for transport in ["+tcp", "+notcp"]:
                answer = dns(port, name, transport, "+short")
                assert sorted(answer.split()) == sorted(addresses), (name, answer)
        zone = snapshot["zone"]
        assert "status: REFUSED" in dns(port, "example.org")
        assert "status: NXDOMAIN" in dns(port, "unknown." + zone)
        assert "status: REFUSED" in dns(port, zone, "-b", "127.0.0.2")
        assert str(snapshot["ttl"]) in dns(port, zone, "+noall", "+answer").split()
        # Only one authority is running at a time.
        proc.terminate()
        proc.wait(timeout=10)


upload_started = threading.Event()
download_started = threading.Event()
chunk = b"x" * 65536


class Fixture(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        assert self.rfile.read(len(chunk)) == chunk
        upload_started.set()
        assert self.rfile.read(31 * len(chunk)) == chunk * 31
        self.send_response(200)
        self.send_header("Content-Length", str(32 * len(chunk)))
        self.end_headers()
        self.wfile.write(chunk)
        assert download_started.wait(5)
        self.wfile.write(chunk * 31)

    def do_GET(self):
        if self.headers.get("Upgrade") == "websocket":
            assert self.headers["Connection"].lower() == "upgrade"
            self.send_response(101)
            self.send_header("Connection", "Upgrade")
            self.send_header("Upgrade", "websocket")
            self.end_headers()
            self.close_connection = True
            return
        data = json.dumps([self.server.name, self.path, dict(self.headers)]).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def get(port, host, path="/", source="127.0.0.1", **headers):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10, source_address=(source, 0))
    conn.request("GET", path, headers={"Host": host, **headers})
    response = conn.getresponse()
    data = response.read()
    conn.close()
    return response.status, data


def stream(port, host):
    # Neither end sends the remaining bytes before its peer reads a chunk.
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    conn.putrequest("POST", "/stream", skip_host=True)
    conn.putheader("Host", host)
    conn.putheader("Content-Length", str(32 * len(chunk)))
    conn.endheaders()
    conn.send(chunk)
    assert upload_started.wait(5)
    conn.send(chunk * 31)
    response = conn.getresponse()
    assert response.status == 200 and response.read(len(chunk)) == chunk
    download_started.set()
    assert response.read() == chunk * 31
    conn.close()


def check_http():
    backends = {}
    for name, service in snapshot["services"].items():
        if service["proxy"]["enable"]:
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
            server.name = name
            threading.Thread(target=server.serve_forever, daemon=True).start()
            backends[service["upstreamUrl"]] = f"http://127.0.0.1:{server.server_port}"
    for i, (host, cfg) in enumerate(hosts.items()):
        ip = cfg["ip"]
        port = 21200 + i
        home_port = 21300 + i
        dashboard = Path(host).resolve()
        dashboard.mkdir()
        for name, source in cfg["dashboard"].items():
            (dashboard / name).write_bytes(Path(source).read_bytes())
        yaml = (dashboard / "services.yaml").read_text()
        for service in snapshot["services"].values():
            if service["homepage"]["enable"]:
                assert service["url"] in yaml and service["healthUrl"] in yaml
                if service["direct"]:
                    assert service["directUrl"] in yaml
        home = start("homepage", env=dict(os.environ, HOMEPAGE_CONFIG_DIR=str(dashboard),
                     NIXPKGS_HOMEPAGE_CACHE_DIR=str(dashboard / "cache"),
                     HOMEPAGE_ALLOWED_HOSTS=cfg["allowedHosts"], HOSTNAME="127.0.0.1",
                     PORT=str(home_port), LOG_TARGETS="stdout"))
        ready(home, home_port)
        conf = Path(cfg["nginx"]).read_text()
        listeners = [line.strip() for line in conf.splitlines() if line.strip().startswith("listen ")]
        assert listeners and all(line.startswith(f"listen {ip}:80") for line in listeners)
        conf = (conf.replace(f"listen {ip}:80", f"listen 127.0.0.1:{port}")
                .replace("100.64.0.0/10", "127.0.0.1/32")
                .replace("worker_processes auto;", "worker_processes 1;")
                .replace("/run/nginx/nginx.pid", str(dashboard / "nginx.pid"))
                .replace("http {", "http {\n    access_log off;")
                .replace("127.0.0.1:3080", f"127.0.0.1:{home_port}"))
        for url, local in backends.items():
            conf = conf.replace(url, local)
        path = dashboard / "nginx.conf"
        path.write_text(conf)
        proc = start("nginx", "-e", "stderr", "-c", str(path))
        ready(proc, port)
        assert get(port, "unknown.invalid")[0] == 404
        assert get(port, ip, source="127.0.0.2")[0] == 403
        for alias in cfg["allowedHosts"].split(","):
            status, data = get(port, alias)
            assert status == 200 and b"html" in data, (alias, status, data[:200])
        for name, service in snapshot["services"].items():
            if not service["proxy"]["enable"]:
                continue
            fqdn = service["fqdn"]
            origin = "http://" + fqdn
            status, data = get(port, fqdn, "/test?q=1", Origin=origin,
                               **{"X-Forwarded-For": "spoof", "Forwarded": "spoof"})
            if service["host"] != host:
                assert status == 404
                continue
            assert status == 200, (name, status, data[:200])
            backend, path, headers = json.loads(data)
            assert (backend, path) == (name, "/test?q=1")
            assert headers["Host"] == fqdn and headers["Origin"] == origin
            assert headers["X-Forwarded-For"] == "127.0.0.1" and "Forwarded" not in headers
            assert headers["X-Forwarded-Proto"] == "http"
            assert get(port, fqdn, source="127.0.0.2")[0] == 403
            if name == "romm":
                stream(port, fqdn)
            if service["proxy"]["websockets"]:
                assert get(port, fqdn, Connection="Upgrade", Upgrade="websocket")[0] == 101
        proc.terminate()
        proc.wait(timeout=10)
        home.terminate()
        home.wait(timeout=10)


try:
    check_dns()
    check_http()
finally:
    for process in processes:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=10)
