"""Private Registry HTTP gateway. Only nginx can connect to the activation socket."""
import base64
from collections import deque
from http.server import BaseHTTPRequestHandler
import hmac
import json
import os
from pathlib import Path
import re
import secrets
import socket
import socketserver
import threading
import time

HOME = "https://arbor.home.arpa"
PREFIX = "/registry-admin/"
ROOT = Path(__file__).parent
ASSETS = {"": ("index.html", "text/html"), "style.css": ("style.css", "text/css"),
          "admin.js": ("admin.js", "text/javascript")}
READS = {"identity/inspect", "registry/summary", "registry/status", "registry/projection",
         "registry/outcome", "registry/accepted", "registry/quarantine", "runtime/capabilities", "delivery/projection",
         "credentials/list", "credentials/inspect", "enrollment/status", "pairing/status", "services/resolve"}
PENDING = {}
WINDOWS = {}
WINDOW_SECONDS = 600
LOCK = threading.Lock()
AUDIT = Path("/var/lib/arbor-registry-web/actions.jsonl")
AUDIT_LIMIT = 4 * 1024 * 1024


class Refusal(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status = status


def require(condition, status=400, message="Invalid request."):
    if not condition:
        raise Refusal(status, message)


def principal(headers):
    # nginx drops all inbound identity headers and copies these from its auth subrequest.
    username = headers.get("X-Arbor-User", "")
    groups = headers.get("X-Arbor-Groups", "").split("|")
    require(username in {"ash", "akadmin"} and "authentik Admins" in groups, 403, "Administrator access required.")
    try:
        _, encoded, _ = headers.get("X-Arbor-Token", "").split(".")
        claims = json.loads(base64.urlsafe_b64decode(encoded + "==="))
        uid, sid = claims["sub"], claims["sid"]
        if all(isinstance(v, str) and re.fullmatch("[0-9a-f]{64}", v) for v in (uid, sid)):
            return dict(username=username, uid=uid, sid=sid)
    except (TypeError, ValueError, KeyError):
        pass
    raise Refusal(403, "Sign in again at Arbor to refresh your session.")


def call(service, packet, body=b""):
    payload = json.dumps(packet, separators=(",", ":"), allow_nan=False).encode()
    require(len(payload) <= 65535, 413, "Request is too large.")
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
        conn.settimeout(125)
        conn.connect(f"/run/arbor-registry-{service}.sock")
        conn.sendall(payload + b"\n" + body)
        conn.shutdown(socket.SHUT_WR)
        with conn.makefile("rb") as stream:
            response = stream.readline(1048578)
        require(len(response) <= 1048577, 502, "Reply exceeds the display limit.")
        result = json.loads(response)
    if result.get("ok") is not True:
        raise Refusal(409, result.get("error", "Operation declined. Refresh and try again."))
    return result["result"]


def audit(actor, operation, request, outcome):
    entry = dict(time=int(time.time()), actor=actor, operation=operation, requestId=request, outcome=outcome)
    with LOCK:
        if AUDIT.exists() and AUDIT.stat().st_size >= AUDIT_LIMIT:
            AUDIT.replace(AUDIT.with_suffix(".previous"))
        with AUDIT.open("a") as log:
            log.write(json.dumps(entry) + "\n")
    print(json.dumps(entry), flush=True)


def broker(actor, operation, data, body=b""):
    return call("broker", dict(actor=actor, operation=operation, data=data), body)


def issue(identity, op, data, preview, body, window):
    # Never retain the value or a reusable verifier. A one-use random key
    # binds the approval to exactly the bytes reviewed for this request.
    key = secrets.token_bytes(32)
    binding = (key, hmac.digest(key, body, "sha256")) if body else None
    challenge = secrets.token_urlsafe(32)
    now = time.monotonic()
    with LOCK:
        for key in list(PENDING):
            if PENDING[key][0] < now:
                del PENDING[key]
        require(len(PENDING) < 128, 429, "Too many pending approvals. Try again shortly.")
        PENDING[challenge] = (now + 120, identity, op, data, preview["revision"], secrets.token_hex(16), binding, window)
    return dict(preview=preview, challenge=challenge)


def take(identity, token):
    with LOCK:
        entry = PENDING.pop(token, None)
    require(entry and entry[0] >= time.monotonic() and entry[1] == identity, 409,
            "This approval expired, was used or belongs to another session. Preview again.")
    return entry[2:]


def revoke(window, identity=None):
    # A live denial applies across tabs for this outpost session.
    with LOCK:
        owner = WINDOWS.get(window, (None, identity))[1]
        if owner is None:
            return
        for key, (_, user) in list(WINDOWS.items()):
            if user == owner:
                del WINDOWS[key]
        for challenge, pending in list(PENDING.items()):
            if pending[1] == owner:
                del PENDING[challenge]


def dispatch(identity, route, packet, body=b"", window=""):
    try:
        return authorized(identity, route, packet, body, window)
    except Refusal as exc:
        if exc.status == 403:
            revoke(window, identity if route in ("entry", "unlock") else None)
        raise


def authorized(identity, route, packet, body, window):
    actor = identity["username"]
    if route == "entry":
        require(call("verify", identity) is True, 403, "Administrator access expired.")
        return issue(identity, "entry", {}, {"operator": actor, "revision": None}, b"", None)
    if route == "unlock":
        challenge = packet.get("challenge")
        require(isinstance(challenge, str) and isinstance(packet.get("assertion"), dict))
        require(take(identity, challenge)[0] == "entry", 409)
        require(call("verify", dict(identity, **packet)) is True, 403, "Passkey or session rejected.")
        token = secrets.token_urlsafe(32)
        now = time.monotonic()
        with LOCK:
            for key in list(WINDOWS):
                if WINDOWS[key][0] <= now:
                    del WINDOWS[key]
            require(len(WINDOWS) < 128, 429, "Too many active sessions.")
            WINDOWS[token] = (now + WINDOW_SECONDS, identity)
        return dict(window=token, seconds=WINDOW_SECONDS)
    with LOCK:
        expires, owner = WINDOWS.get(window, (0, None))
    require(owner == identity and expires > time.monotonic(), 403, "Verify your passkey to continue.")
    if route == "apply":
        challenge = packet.get("challenge")
        require(isinstance(challenge, str) and isinstance(packet.get("assertion"), dict))
        op, data, revision, request, binding, issued_for = take(identity, challenge)
        require(window == issued_for, 409)
        require((op == "credentials/import") == bool(body))
        if binding:
            key, digest = binding
            require(hmac.compare_digest(digest, hmac.digest(key, body, "sha256")), 409, "Import changed. Preview again.")
        require(call("verify", dict(identity, **packet)) is True, 403, "Passkey or session rejected.")
        require(window in WINDOWS and expires > time.monotonic(), 403)
        audit(actor, op, request, "requested")
        try:
            result = broker(actor, op, dict(data, expectedRevision=revision, requestId=request), body)
        except Refusal as exc:
            if str(exc) in {"stale-preview", "replayed", "rejected"}:
                audit(actor, op, request, "declined")
                raise
        except (OSError, ValueError, KeyError, TypeError):
            pass
        else:
            audit(actor, op, request, "accepted")
            return result
        audit(actor, op, request, "unconfirmed")
        raise Refusal(502, f"Outcome unconfirmed. Check request {request} in Activity before retrying.")
    require(call("verify", identity) is True, 403, "Session or administrator access expired.")
    require(window in WINDOWS and expires > time.monotonic(), 403)
    if route == "overview":
        result = {"operator": actor, "host": socket.gethostname()}
        for key, op in [("identity", "identity/inspect"), ("registry", "registry/status"),
                        ("delivery", "delivery/projection"), ("bao", "health")]:
            try:
                result[key] = call("health", {}) if key == "bao" else broker(actor, op, {})
            except (OSError, ValueError, Refusal):
                result[key] = {"state": "unavailable"}
        return result
    if route == "activity":
        with LOCK:
            if not AUDIT.exists():
                return []
            with AUDIT.open() as log:
                return [json.loads(line) for line in reversed(deque(log, 200))]
    op, data = packet.get("operation"), packet.get("data")
    require(isinstance(op, str) and re.fullmatch("[a-z]+/[a-z-]+", op) and isinstance(data, dict))
    if route == "read":
        require(op in READS)
        return broker(actor, op, data)
    require(route == "preview" and op not in READS and not {"expectedRevision", "requestId"} & data.keys())
    require((op == "credentials/import") == bool(body))
    if body:
        require(all(byte >= 32 and byte != 127 for byte in body))
        body.decode("utf-8")
    preview = broker(actor, "preview", {"operation": op, "data": data})
    return issue(identity, op, data, preview, body, window)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, value, mime="application/json"):
        raw = value if isinstance(value, bytes) else json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Type", mime + "; charset=utf-8")
        self.send_header("Content-Length", str(len(raw)))
        self.send_header("Cache-Control", "private, no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Content-Security-Policy", "default-src 'self'; object-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
        self.end_headers()
        self.wfile.write(raw)

    def handle_request(self):
        require(self.path.startswith(PREFIX), 404)
        window = self.headers.get("X-Arbor-Window", "")
        try:
            identity = principal(self.headers)
        except Refusal:
            revoke(window)
            raise
        route = self.path[len(PREFIX):]
        if self.command == "GET":
            require(route in ASSETS, 404)
            path, mime = ASSETS[route]
            return self.reply(200, (ROOT / path).read_bytes(), mime)
        require(route in {"entry", "unlock", "read", "preview", "apply", "overview", "activity"}, 404)
        require(self.headers.get("Origin") == HOME and self.headers.get("X-Arbor-Request") == "1", 403)
        length = int(self.headers.get("Content-Length", "-1"))
        require(0 < length <= 65536, 413)
        raw = self.rfile.read(length)
        require(len(raw) == length)
        if route in ("preview", "apply") and self.headers.get("Content-Type") == "application/octet-stream":
            packet = json.loads(base64.b64decode(self.headers["X-Arbor-Approval"], validate=True))
            body = raw
        else:
            require(self.headers.get("Content-Type") == "application/json", 415)
            packet, body = json.loads(raw), b""
        require(isinstance(packet, dict))
        if route in ("apply", "unlock"):
            require(packet.keys() == {"challenge", "assertion"})
        result = dispatch(identity, route, packet, body, window)
        self.reply(200, result)

    def do_GET(self):
        try:
            self.handle_request()
        except Refusal as exc:
            self.reply(exc.status, {"error": str(exc)})
        except (ValueError, TypeError, RecursionError, KeyError):
            self.reply(400, {"error": "Invalid request or reply."})
        except OSError:
            self.reply(503, {"error": "A local service did not respond. Check its state before retrying."})

    do_POST = do_GET


class WebServer(socketserver.ThreadingUnixStreamServer):
    def handle_error(self, request, client_address):
        print("Registry request failed", flush=True)


if __name__ == "__main__":
    os.umask(0o077)
    with WebServer("", Handler, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = socket.socket(fileno=3)
        server.serve_forever()
