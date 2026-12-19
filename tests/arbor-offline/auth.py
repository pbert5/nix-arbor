"""Disposable in-guest authenticator. Values never leave guest custody."""

import hmac
import json
import sqlite3
import os
import socket
import socketserver
import struct
import sys
from pathlib import Path
import re

path = Path("/run/auth-sources")


def authenticate(value):
    with socket.create_connection((sys.argv[2], 4601), timeout=4) as sock:
        challenge = sock.recv(32, socket.MSG_WAITALL)
        selector = sys.argv[3].encode() if sys.argv[1] == "issue" else b"-" * 64
        sock.sendall(selector + hmac.digest(value, challenge, "sha256"))
        return sock.recv(1) == b"1"


class Service(socketserver.BaseRequestHandler):
    def handle(self):
        self.request.settimeout(3)
        nonce = os.urandom(32)
        self.request.sendall(nonce)
        selector = self.request.recv(64, socket.MSG_WAITALL)
        response = self.request.recv(32, socket.MSG_WAITALL)
        if selector == b"-" * 64:
            db = sqlite3.connect("file:/var/lib/arbor-registry/registry.sqlite3?mode=ro", uri=True)
            state = json.loads(db.execute("SELECT body FROM delivery_state").fetchone()[0])
            selector = state["sources"]["synthetic"]["id"].encode()
        if not re.fullmatch(rb"[0-9a-f]{64}", selector):
            return
        ok = hmac.compare_digest(response, hmac.digest((path / selector.decode()).read_bytes(), nonce, "sha256"))
        self.request.sendall(b"1" if ok else b"0")


if sys.argv[1] == "server":
    socketserver.TCPServer(("", 4601), Service).serve_forever()
elif sys.argv[1] == "issue":
    data = sys.stdin.buffer.read()
    (size,) = struct.unpack("!I", data[:4])
    old, new = data[4 : 4 + size], data[4 + size :]
    os.umask(0o077)
    assert re.fullmatch("[0-9a-f]{64}", sys.argv[3])
    path.mkdir(mode=0o700, exist_ok=True)
    (path / sys.argv[3]).write_bytes(new)
    assert authenticate(new)
    if old:
        assert not authenticate(old)
        Path("/run/rejected-old").touch()
    print("verified")
else:
    assert authenticate((Path(os.environ["CREDENTIALS_DIRECTORY"]) / "arbor").read_bytes())
