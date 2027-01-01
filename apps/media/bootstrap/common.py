"""Local media clients. No Internet transport or redirect following."""
import http.client
import json
import os
import re
import secrets
import socket
import stat
import tempfile
from pathlib import Path

STATE = Path("/var/lib/arbor-media-identity")
SOCKETS = Path("/run/arbor-media")


class LocalConnection(http.client.HTTPConnection):
    def __init__(self, app):
        if not re.fullmatch(r"[a-z]+", app):
            raise ValueError("invalid application")
        self.path = SOCKETS / (app + ".sock")
        super().__init__(app + ".arbor.home.arpa", timeout=20)

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(str(self.path))


def request(app, method, path, data=None, headers=None):
    """Return status, decoded JSON or text, and headers. Never log payloads."""
    if not path.startswith("/") or path.startswith("//"):
        raise ValueError("expected local path")
    headers = dict(headers or {})
    if data is not None and not isinstance(data, (bytes, str)):
        headers.setdefault("Content-Type", "application/json")
        data = json.dumps(data).encode()
    client = LocalConnection(app)
    try:
        client.request(method, path, body=data, headers=headers)
        response = client.getresponse()
        raw = response.read(8 * 1024 * 1024 + 1)
        if len(raw) > 8 * 1024 * 1024:
            raise ValueError("oversized API response")
        try:
            body = json.loads(raw)
        except (ValueError, UnicodeError):
            body = raw.decode("utf-8", errors="replace")
        return response.status, body, response.headers
    finally:
        client.close()


def secret(name):
    """Atomically create once. Missing/invalid existing files never rotate silently."""
    if not re.fullmatch(r"[a-zA-Z0-9_.-]{1,180}", name) or name.startswith("."):
        raise ValueError("invalid credential name")
    path = STATE / name
    if not path.exists():
        with tempfile.NamedTemporaryFile(dir=STATE) as new:
            new.write(("Aa9!" + secrets.token_hex(24)).encode())
            new.flush()
            os.fsync(new.fileno())
            try:
                os.link(new.name, path)
            except FileExistsError:
                pass
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)) as f:
        meta = os.fstat(f.fileno())
        if not stat.S_ISREG(meta.st_mode) or meta.st_mode & 0o077 or meta.st_size != 52:
            raise RuntimeError("invalid media credential")
        return f.read()
