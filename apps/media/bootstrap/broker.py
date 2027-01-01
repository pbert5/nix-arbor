"""Translate a trusted Authentik identity to application-local sessions."""
import http.server
import json
import re
import socket
import socketserver
import sys
import threading
from urllib.parse import parse_qs, urlsplit

import admin
import bindings
import libraries
import requests_stack

LIBRARIES = {"tdarr", "jellyfin", "kavita", "audiobookshelf"}
SESSION_LOCKS = {app: threading.Lock() for app in LIBRARIES}
COOKIES = {"seerr", "tautulli", "recyclarr"}


def identity(headers, grants):
    app = headers.get("X-Arbor-App", "")
    groups = set(headers.get("X-Arbor-Groups", "").split("|"))
    uid = headers.get("X-Arbor-Uid", "")
    username = headers.get("X-Arbor-Username", "").encode("latin1").decode("utf8")
    if (app not in LIBRARIES | COOKIES or f"arbor-{grants[app]}" not in groups
            or not re.fullmatch(r"[a-zA-Z0-9_-]{1,128}", uid)
            or not username or not username.isprintable() or len(username) > 150):
        raise PermissionError()
    return app, uid, username, {"authentik Admins", "arbor-media-admins"} <= groups


class Handler(http.server.BaseHTTPRequestHandler):
    # No request logs, cookies or query strings.
    def log_message(self, *args):
        pass

    def set_cookies(self, cookies):
        for name, token in cookies.items():
            if not re.fullmatch(r"[a-zA-Z0-9_./=+%-]+", token):
                raise ValueError("invalid cookie")
            self.send_header("Set-Cookie", name + "_token=" + token
                             + "; Secure; Path=/; HttpOnly; SameSite=Lax")

    def do_GET(self):
        try:
            app, uid, username, elevated = identity(self.headers, self.server.grants)
            path = urlsplit(self.path)
            if app == "audiobookshelf" and self.headers.get("X-Arbor-Session") == "refresh":
                if path.path != "/auth/refresh" or self.headers.get("X-Arbor-Method") != "POST":
                    raise PermissionError()
                with SESSION_LOCKS[app]:
                    result, cookies = bindings.refresh_abs(self.headers, uid, elevated)
                payload = json.dumps(result).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.set_cookies(cookies)
            elif app in LIBRARIES and self.headers.get("X-Arbor-Session") == "check":
                cookie = bindings.check(self.headers, app, uid, elevated)
                self.send_response(204)
                if cookie:
                    self.send_header("X-Arbor-Backend-Cookie", cookie)
                payload = b""
            elif app in LIBRARIES:
                if path.path != "/_arbor/session" or self.headers.get("X-Arbor-Session") != "1":
                    raise PermissionError()
                device = parse_qs(path.query, max_num_fields=2).get("device", [""])[0]
                if device and not re.fullmatch(r"[0-9a-fA-F-]{32,36}", device):
                    raise PermissionError()
                with SESSION_LOCKS[app]:
                    if app == "tdarr":
                        result = admin.tdarr_session()
                    else:
                        result = libraries.session(app, uid, username, elevated, device)
                        bindings.remember(app, uid, elevated, result)
                cookies = {}
                for name in ("refresh", "access"):
                    token = result.pop("_" + name + "_cookie", None)
                    if token:
                        if app != "audiobookshelf" or not re.fullmatch(r"[a-zA-Z0-9_./=+%-]+", token):
                            raise ValueError("unexpected session cookie")
                        cookies[name] = token
                payload = json.dumps(result, allow_nan=False).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.set_cookies(cookies)
            else:
                if self.headers.get("X-Arbor-Session") != "internal":
                    raise PermissionError()
                if app == "recyclarr":
                    cookie = admin.recyclarr_cookie()
                else:
                    original = self.headers.get("X-Arbor-Original-URI", "").partition("?")[0]
                    logout = original in ("/api/v1/auth/logout", "/auth/logout")
                    cookie = requests_stack.session(app, uid, username, elevated, logout=logout)["cookie"]
                if not cookie or not re.fullmatch(r"[ -~]{1,16384}", cookie):
                    raise ValueError("invalid session")
                payload = b""
                self.send_response(204)
                self.send_header("X-Arbor-Backend-Cookie", cookie)
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "private, no-store")
            self.end_headers()
            self.wfile.write(payload)
        except PermissionError:
            self.send_error(403)
        except Exception as exc:
            print("Arbor session unavailable:", type(exc).__name__, file=sys.stderr, flush=True)
            self.send_error(503)


class Server(socketserver.ThreadingUnixStreamServer):
    def get_request(self):
        conn, address = super().get_request()
        conn.settimeout(30)
        return conn, address

    def handle_error(self, request, client_address):
        print("Session request failed", file=sys.stderr, flush=True)


if __name__ == "__main__":
    with Server("", Handler, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = socket.socket(fileno=3)
        with open(sys.argv[1]) as f:
            server.grants = json.load(f)
        server.serve_forever()
