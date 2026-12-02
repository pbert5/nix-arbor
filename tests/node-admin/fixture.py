"""Disposable VM processes. No generated credentials leave the guest."""
import datetime
import hashlib
import hmac
import http.client
import json
import os
from pathlib import Path
import secrets
import socket
import struct
import sys
import tempfile
import time

PRIVATE = Path("/run/node-admin-test")
CUSTODY = Path("/var/lib/arbor-node-custody")
API = "/run/arbor-node-openbao/api.sock"
CHALLENGE = "/run/node-admin-verifier/check.sock"
KV = "secret/data/demo"
APPLICATION_UID = 23002
RECEIPT = Path("/run/example-api/receipt.json")


def request(method, path, token=None, body=None, expected=None):
    conn = http.client.HTTPConnection("localhost", timeout=5)
    with socket.socket(socket.AF_UNIX) as sock:
        sock.settimeout(120 if path == "sys/init" else 10)
        sock.connect(API)
        conn.sock = sock
        headers = {"X-Vault-No-Request-Forwarding": "true", "Content-Type": "application/json"}
        if token:
            headers["X-Vault-Token"] = token
        conn.request(method, "/v1/" + path, json.dumps(body) if body is not None else None, headers)
        resp = conn.getresponse()
        contents = resp.read()
        if expected is None and resp.status // 100 != 2 or expected is not None and resp.status != expected:
            raise RuntimeError(f"{method} {path} returned {resp.status}")
        return json.loads(contents) if contents else {}


def write_private(path, value):
    with path.open("x", encoding="utf-8") as f:
        f.write(value)


def seed():
    os.umask(0o077)
    PRIVATE.mkdir(mode=0o700)
    for _ in range(120):
        try:
            if request("GET", "sys/init")["initialized"] is False:
                break
        except OSError:
            pass
        time.sleep(0.25)
    storage = Path("/var/lib/arbor-node-openbao").stat()
    storage_id = f"{storage.st_dev}:{storage.st_ino}"
    write_private(CUSTODY / "storage.json", json.dumps({"nodeId": "node-admin-vm", "storageId": storage_id, "exclusiveLocalStorage": True}))
    init = request("PUT", "sys/init", body={"secret_shares": 1, "secret_threshold": 1})
    root = init["root_token"]
    request("PUT", "sys/unseal", body={"key": init["keys_base64"][0]})
    for _ in range(100):
        try:
            health = request("GET", "sys/health")
            break
        except (OSError, RuntimeError):
            time.sleep(0.2)
    request("POST", "sys/mounts/secret", root, {"type": "kv", "options": {"version": "2"}})
    meta = 'path "secret/metadata/demo" { capabilities = ["read"] }\n'
    grants = {
        "provider": 'path "secret/data/demo" { capabilities = ["read"] }',
        "reader": meta,
        "operator": meta + 'path "secret/data/demo" { capabilities = ["read","patch","create","update"] }',
        "observer": 'path "sys/storage/raft/configuration" { capabilities = ["read", "sudo"] }',
    }
    for name, policy in grants.items():
        request("PUT", f"sys/policies/acl/{name}", root, {"policy": policy})
        # Orphan tokens survive retirement of the initial root.
        token = request("POST", "auth/token/create-orphan", root, {"policies": [name], "ttl": "1h"})["auth"]["client_token"]
        write_private(CUSTODY / "observer.token" if name == "observer" else PRIVATE / name, token)
    first = secrets.token_urlsafe(32)
    write_private(PRIVATE / "first", first)
    write_private(PRIVATE / "second", secrets.token_urlsafe(32))
    request("POST", KV, root, {"options": {"cas": 0}, "data": {"password": first, "sibling": "retain"}})
    request("POST", "auth/token/revoke-self", root)
    request("GET", "auth/token/lookup-self", root, expected=403)
    write_private(CUSTODY / "retirement.json", json.dumps({
        "nodeId": "node-admin-vm", "clusterId": health["cluster_id"], "storageId": storage_id, "operatorBootstrapComplete": True, "initialRootRetired": True, "exclusiveLocalStorage": True,
    }))


def current():
    return request("GET", KV, (PRIVATE / "provider").read_text())["data"]


def provider():
    query = json.load(sys.stdin)
    if query.get("path") != KV or query.get("field") != "password":
        raise ValueError("unexpected provider reference")
    json.dump({"data": current()}, sys.stdout)


def verifier():
    with socket.socket(socket.AF_UNIX) as server:
        Path(CHALLENGE).unlink(missing_ok=True)
        server.bind(CHALLENGE)
        os.chmod(CHALLENGE, 0o666)
        server.listen()
        while True:
            client, _ = server.accept()
            with client:
                client.settimeout(3)
                if struct.unpack("3i", client.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))[1] != APPLICATION_UID:
                    continue
                # Bind a fresh challenge to the authoritative current KV version.
                generation = current()
                nonce = secrets.token_hex(32)
                version = generation["metadata"]["version"]
                challenge = f"{version}:{nonce}".encode()
                with client.makefile("rwb", buffering=0) as stream:
                    stream.write(challenge + b"\n")
                    proof = stream.readline(256).strip()
                    expected = hmac.digest(generation["data"]["password"].encode(), challenge, "sha256").hex().encode()
                    stream.write(b"accepted\n" if hmac.compare_digest(proof, expected) else b"denied\n")


def application():
    credential = json.loads((Path(os.environ["CREDENTIALS_DIRECTORY"]) / "versioned").read_bytes())
    with socket.socket(socket.AF_UNIX) as client:
        client.settimeout(5)
        client.connect(CHALLENGE)
        with client.makefile("rwb", buffering=0) as stream:
            challenge = stream.readline(256).strip()
            if challenge.split(b":", 1)[0] != str(credential["version"]).encode():
                raise ValueError("stale delivered generation")
            stream.write(hmac.digest(credential["value"].encode(), challenge, "sha256").hex().encode() + b"\n")
            if stream.readline(20) != b"accepted\n":
                raise ValueError("application authentication failed")
    with tempfile.NamedTemporaryFile("w", dir=RECEIPT.parent, delete=False) as f:
        json.dump({"binding": "demo", "appliedVersion": credential["version"], "outcome": "applied",
                   "observedAt": datetime.datetime.now(datetime.timezone.utc).isoformat().replace("+00:00", "Z")}, f)
        f.flush()
        os.fchmod(f.fileno(), 0o644)
        os.replace(f.name, RECEIPT)


def disconnected_writer():
    """Send one competing CAS and disconnect before reading its response."""
    token = (PRIVATE / "operator").read_text()
    with socket.socket(socket.AF_UNIX) as sock:
        sock.connect(API)
        conn = http.client.HTTPConnection("localhost")
        conn.sock = sock
        body = {"options": {"cas": 3}, "data": {"password": (PRIVATE / "first").read_text(), "sibling": "retain"}}
        conn.request("POST", "/v1/" + KV, json.dumps(body),
                     {"Content-Type": "application/json", "X-Vault-Token": token, "X-Vault-No-Request-Forwarding": "true"})
        sock.shutdown(socket.SHUT_WR)


def assert_version(version):
    generation = current()
    assert generation["metadata"]["version"] == version
    assert generation["data"]["sibling"] == "retain"
    assert generation["data"]["password"] == (PRIVATE / ("second" if version == 2 else "first")).read_text()
    receipt = json.loads(Path("/run/arbor-provider-receipts/demo/receipt.json").read_text())
    assert receipt["materializedVersion"] == receipt["retrievedVersion"] == version
    assert json.loads(RECEIPT.read_text())["appliedVersion"] == version
    for text in (PRIVATE / "first", PRIVATE / "second", PRIVATE / "operator", PRIVATE / "reader"):
        secret = text.read_text()
        public = Path("/run/arbor-node-admin/authority.json").read_text() + RECEIPT.read_text() + json.dumps(receipt)
        assert secret not in public and hashlib.sha256(secret.encode()).hexdigest() not in public


if __name__ == "__main__":
    if sys.argv[1] == "check":
        assert_version(int(sys.argv[2]))
    else:
        {"seed": seed, "provider": provider, "verify": verifier, "apply": application, "disconnect": disconnected_writer}[sys.argv[1]]()
