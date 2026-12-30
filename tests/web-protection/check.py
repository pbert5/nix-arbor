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


def request(socket_path, path, addr="192.168.1.12"):
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(3)
        s.connect(socket_path)
        s.sendall((f"PROXY TCP4 {addr} 172.18.0.2 54321 19096\r\n"
                   f"GET {path} HTTP/1.1\r\nHost: depot.test:19096\r\n"
                   "X-Forwarded-For: 203.0.113.1\r\nConnection: close\r\n\r\n").encode())
        res = http.client.HTTPResponse(s)
        res.begin()
        return res.status, res.read()


for enforce, source in enumerate(sys.argv[1:]):
    socket_path = str(pathlib.Path.cwd() / "nginx.sock")
    conf = pathlib.Path(source).read_text()
    assert "listen unix:/run/depot-protection/nginx.sock proxy_protocol;" in conf
    assert "set $depot_lan web:81;" in conf
    conf = (conf.replace("/run/depot-protection/nginx.sock", socket_path)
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
                    assert request(socket_path, "/?token=omit-me") == (200, b"192.168.1.12")
                    break
                except (ConnectionRefusedError, FileNotFoundError):
                    time.sleep(.05)
            else:
                raise RuntimeError("nginx did not start")
            assert request(socket_path, "/api/depot-lan-access")[0] == 404
            assert request(socket_path, "/?q=%3Cscript%3Ealert(1)%3C/script%3E",
                           "192.168.1.13")[0] == (403 if enforce else 200)
            assert [request(socket_path, "/")[0] for _ in range(3)] == [200, 200, 429 if enforce else 200]
            assert request(socket_path, "/", "192.168.1.14")[0] == 200
        finally:
            proc.terminate()
            proc.wait(timeout=5)
    log = pathlib.Path("access.log").read_text()
    assert '192.168.1.12 - - [' in log and 'omit-me' not in log
    diagnostics = pathlib.Path("errors").read_text()
    assert "ModSecurity:" in diagnostics and "limiting requests" in diagnostics, diagnostics
