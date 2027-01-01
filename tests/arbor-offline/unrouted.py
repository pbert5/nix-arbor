"""Exercise real signed pairs with no uniquely usable route in a disposable VM."""

import json
import secrets
import socket
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path
from unittest.mock import patch

from arbor_registry_runtime import policy
from arbor_registry_runtime.delivery import Delivery, sha
from arbor_registry_runtime.runtime import FileProvider, OrbitDBProvider, Runtime, generate_keypair, make_policy_record

REALM = "nix-arbor-live-v1"


class Transport(FileProvider, OrbitDBProvider):
    """Keep the records local while modeling the sidecar's configured peer."""

    def __init__(self, path, index):
        super().__init__(path)
        self.artifacts = []
        self.status = dict(peerId="12D3KooW" + index * 44, realmId=REALM, protocolEpoch=1,
                           bootstrapPeers=[], pairedRoute=False, connectedPeers=[])

    def _request(self, request):
        if request["operation"] == "status":
            return self.status
        assert request["operation"] == "artifact-set" and self.status["pairedRoute"]
        self.artifacts = request["items"]
        return {}


def node(name, index):
    path = base / name
    key = generate_keypair(path / "keys", name)
    provider = Transport(path / "raw" / "records", index)
    rt = Runtime(path / "db", provider, {}, node_key=key)
    stack.callback(rt.close)
    rt.local_genesis(name, REALM)
    return Delivery(rt, path / "keys", dict(slots={}, clockWitness="/unused"))


def rpc(op, data):
    with socket.socket(socket.AF_UNIX) as sock:
        sock.connect("/run/arbor-registry/registry.sock")
        token = Path("/run/arbor-registry/socket-token").read_text().strip()
        sock.sendall(json.dumps(dict(operation="pair/" + op, token=token, **data)).encode() + b"\n")
        response = json.loads(sock.makefile().readline())
        assert response["ok"]
        return response["result"]


def pair(call, index):
    child = node("child" + index, index)
    session = secrets.token_hex(32)
    request = child.pair.handle("request", dict(parent=call("identity", {}), session=session))
    approval = call("approve", dict(request=request, session=session))
    cert = child.pair.handle("accept", dict(approval=approval, session=session))
    assert call("commit", dict(certificate=cert))["paired"]
    child.prepare()
    return child


def check_withdrawal():
    engine = node("parent", "1")
    peer = pair(engine.pair.handle, "2")
    transport = engine.rt.provider
    now = int(time.time())
    expiry = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now + 600))
    target = dict(recipientId=peer.me, slot="demo", expiry=expiry)
    age = "age1w7mhqdsne2s52caugewlrgd6vdl22x9wjwc8ad0vsv78mjwxaevs9ehm9s"

    def helper(op, **args):
        if op == "generate":
            return dict(version=args["version"] + 1), b""
        if op == "issue":
            return dict(observed=True), b""
        if op == "binding-key":
            return dict(recipient=age), b""
        assert op == "seal"
        return {}, b"test-ciphertext"

    stack.enter_context(patch("arbor_registry_runtime.delivery.broker", side_effect=helper))
    stack.enter_context(patch("arbor_registry_runtime.delivery.clock", return_value=(now, True)))

    def apply(action, **fields):
        op = "credentials/" + action
        data = dict(credentialId="local", **fields)
        preview = engine.handle("credentials/inspect", dict(data, action=op))
        return engine.handle(op, dict(data, requestId=secrets.token_hex(16), expectedRevision=preview["revision"]))

    def denied(action, **fields):
        try:
            apply(action, **fields)
        except ValueError:
            return
        raise AssertionError("unexpected remote authority")

    assert apply("generate")["sourceVersion"] == 1
    denied("grant", **target)
    route = "/ip4/10.0.0.2/tcp/4600/p2p/" + peer.local["peerId"]
    transport.status.update(bootstrapPeers=[route], pairedRoute=True)
    engine.prepare()
    binding = make_policy_record(peer.key, policy.BIND, dict(
        realm=REALM, recipient=peer.me, recipientGeneration=1, keyGeneration=1, ageRecipient=age))
    assert engine.rt.ingest([binding])[0]["status"] == "accepted"
    apply("grant", **target)
    assert transport.artifacts
    grant_id, = engine.grants
    sent = transport.fetch()
    transport.status.update(bootstrapPeers=[])
    engine.tick()
    assert not transport.artifacts and not engine.route
    info = engine.handle("credentials/inspect", dict(credentialId="local"))
    assert info["recipientFingerprint"] == sha(peer.key.public_key.encode())
    assert info["withdrawalStatus"] == "unconfirmed"
    denied("retry", grantId=grant_id)
    apply("revoke", grantId=grant_id)
    assert engine.grants[grant_id]["status"] == "revoked"
    assert transport.fetch() == sent
    assert engine.db.execute("SELECT COUNT(*) FROM delivery_outbox").fetchone()[0] == 1
    # Restore the route and drain only the signed revocation.
    transport.status.update(bootstrapPeers=[route])
    engine.tick()
    assert engine.route and not transport.artifacts
    assert transport.fetch()[-1][1]["payload"]["status"] == "revoked"
    pair(engine.pair.handle, "3")
    assert apply("rotate")["sourceVersion"] == 2
    assert not engine.route and set(engine.ids) == {engine.me}
    denied("grant", **target)


with ExitStack() as stack:
    base = Path(stack.enter_context(tempfile.TemporaryDirectory()))
    if len(sys.argv) == 2:
        pair(rpc, sys.argv[1])
    else:
        check_withdrawal()
