"""Exercise the production nginx config with a disposable HTTP origin."""
import http.client
import http.server
import pathlib
import socket
import subprocess
import sys
import threading
import time


class Origin(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200)
        self.end_headers()
        self.wfile.write(self.headers["X-Forwarded-For"].encode())

    def log_message(self, *args):
        pass


origin = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Origin)
threading.Thread(target=origin.serve_forever, daemon=True).start()


def request(port, path, addr="192.168.1.12"):
    with socket.create_connection(("127.0.0.1", port), timeout=3) as s:
        s.sendall((f"PROXY TCP4 {addr} 172.18.0.2 54321 19096\r\n"
                   f"GET {path} HTTP/1.1\r\nHost: depot.test:19096\r\n"
                   "X-Forwarded-For: 203.0.113.1\r\nConnection: close\r\n\r\n").encode())
        res = http.client.HTTPResponse(s)
        res.begin()
        return res.status, res.read()


for enforce, source in enumerate(sys.argv[1:]):
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    conf = pathlib.Path(source).read_text()
    assert "listen 127.0.0.1:18081 proxy_protocol;" in conf
    assert "set $depot_lan web:81;" in conf
    conf = (conf.replace(":18081 ", f":{port} ")
            .replace("web:81", f"127.0.0.1:{origin.server_port}")
            .replace("/tmp/nginx.pid", str(pathlib.Path.cwd() / "nginx.pid"))
            .replace("/dev/stdout", str(pathlib.Path.cwd() / "access.log"))
            .replace("rate=30r/s", "rate=1r/m").replace("burst=100", "burst=2"))
    path = pathlib.Path("nginx.conf").absolute()
    path.write_text(conf)
    with open("errors", "w") as errors:
        proc = subprocess.Popen(["nginx", "-e", "stderr", "-c", str(path)], stderr=errors)
        try:
            for _ in range(100):
                if proc.poll() is not None:
                    raise RuntimeError(pathlib.Path("errors").read_text())
                try:
                    assert request(port, "/?token=omit-me") == (200, b"192.168.1.12")
                    break
                except ConnectionRefusedError:
                    time.sleep(.05)
            else:
                raise RuntimeError("nginx did not start")
            assert request(port, "/api/depot-lan-access")[0] == 404
            assert request(port, "/?q=%3Cscript%3Ealert(1)%3C/script%3E",
                           "192.168.1.13")[0] == (403 if enforce else 200)
            assert [request(port, "/")[0] for _ in range(3)] == [200, 200, 429 if enforce else 200]
            assert request(port, "/", "192.168.1.14")[0] == 200
        finally:
            proc.terminate()
            proc.wait(timeout=5)
    log = pathlib.Path("access.log").read_text()
    assert '192.168.1.12 - - [' in log and 'omit-me' not in log
    diagnostics = pathlib.Path("errors").read_text()
    assert "ModSecurity:" in diagnostics and "limiting requests" in diagnostics, diagnostics
