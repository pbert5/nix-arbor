"""Exercise real Registry locking, sockets, key files and reconciliation in isolation."""

import io
import json
import os
from pathlib import Path
import secrets
import socket
import tempfile
import threading
import time
import unittest
from unittest.mock import patch

from arbor_registry_runtime import delivery, policy, runtime

from admin_daemon import AdminServer
import broker
import pair_peer


class Node:
    def __init__(self, root, authorities=None):
        root.mkdir(mode=0o700)
        self.config = root / "config.json"
        self.keys = root / "state" / "keys"
        self.token = secrets.token_hex(32)
        (root / "token").write_text(self.token)
        (root / "authorities").write_text(json.dumps(authorities or {}))
        self.cfg = dict(tokenFile=str(root / "token"), bootstrapAuthoritiesFile=str(root / "authorities"),
                        socket=str(root / "registry.sock"), stateDir=str(root / "state"), syncInterval=600,
                        syncMaxBackoff=600)
        self.config.write_text(json.dumps(self.cfg))
        (root / "raw").mkdir(mode=0o700)
        (root / "raw" / "records.jsonl").touch(mode=0o600)
        self.start()

    def start(self):
        root = self.config.parent
        with patch("arbor_registry_runtime.daemon.DELIVERY_CONFIG", root / "absent"):
            self.server = AdminServer(self.cfg)
        self.server.runtime.provider = runtime.FileProvider(root / "raw" / "records.jsonl")
        self.thread = threading.Thread(target=self.server.serve, daemon=True)
        self.thread.start()
        until = time.monotonic() + 5
        while not self.server.sync_worker.status().get("lastSyncAt") and time.monotonic() < until:
            time.sleep(0.01)

    def stop(self):
        self.server.stop_event.set()
        self.thread.join(5)
        self.server.close()

    def call(self, op, data, *, actor="ash", fail=None):
        request = dict(actor=actor, operation=op, data=data)
        out = io.BytesIO()
        with patch.object(broker, "CONFIG", self.config):
            broker.run(io.BytesIO(json.dumps(request).encode() + b"\n"), out)
        response = json.loads(out.getvalue())
        if fail:
            expected = dict(ok=False, error=fail)
            if fail == "unconfirmed":
                expected["requestId"] = data["requestId"]
            assert response == expected, (op, response)
        else:
            assert response.get("ok") is True, (op, response)
            return response["result"]

    def proposal(self, op, **data):
        preview = self.call("preview", dict(operation=op, data=data))
        return dict(**data, requestId=secrets.token_hex(16), expectedRevision=preview["revision"])

    def write(self, op, **data):
        return self.call(op, self.proposal(op, **data))

    def init(self, name):
        return self.write("identity/init-self", nodeId=name, domain="lab")


class TestAdmin(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.index = 0

    def node(self, authorities=None):
        self.index += 1
        node = Node(self.root / str(self.index), authorities)
        self.addCleanup(node.stop)
        return node

    def test_socket_permissions_and_replay(self):
        node = self.node()
        direct = dict(operation="admin/v1", token=node.token,
                      request=dict(actor="ash", operation="registry/status", data={}))
        for uid in (None, os.geteuid()+1):
            self.assertFalse(node.server.handle(direct, peer_uid=uid)["ok"])
        direct["token"] = "incorrect"
        self.assertFalse(node.server.handle(direct, peer_uid=os.geteuid())["ok"])
        self.assertTrue(broker.exchange(node.cfg["socket"], dict(operation="health", token=node.token))["ok"])
        node.call("registry/status", {}, actor="unlisted", fail="rejected")
        node.call("registry/status", {}, actor="akadmin")
        op = "identity/init-self"
        request = node.proposal(op, nodeId="first", domain="lab")
        node.call(op, request, actor="akadmin", fail="stale-preview")
        node.call(op, dict(request, nodeId="different"), fail="stale-preview")
        self.node().call(op, request, fail="stale-preview")
        self.assertTrue(node.call(op, request)["selfRooted"])
        node.call(op, request, fail="replayed")
        node.call("preview", dict(operation="ingest", data={}), fail="rejected")
        node.call("preview", dict(operation="identity/init-self", data={"nodeId": "../x", "domain": "lab"}),
                  fail="rejected")

    def test_signed_projection_and_rollback(self):
        node = self.node()
        node.init("host")
        self.assertEqual(node.call("registry/summary", {"nodeId": "host"})["records"]["accepted"], 1)
        item = dict(issuer="host", name="example", host="host.lab", protocol="https", port=443, status="active")
        stale = node.proposal("endpoints/set", **item)
        for invalid in [{"port": True}, {"port": 70000}, {"host": "http://bad:pass@host"},
                        {"path": "/etc/shadow"}, {"issuer": "unknown"}]:
            node.call("preview", dict(operation="endpoints/set", data={**item, **invalid}), fail="rejected")
        node.write("endpoints/set", **item)
        node.call("endpoints/set", stale, fail="stale-preview")
        node.write("services/set", issuer="host", name="portal", endpoint="example", status="active")
        result = node.call("services/resolve", dict(name="portal"))
        self.assertEqual(result["matches"][0]["endpoint"]["payload"]["port"], 443)
        node.write("endpoints/set", **dict(item, status="withdrawn"))
        self.assertEqual(node.call("services/resolve", dict(name="portal"))["matches"], [])
        for status in ("standby", "active", "suspended", "active", "severed"):
            node.write("relationships/set", issuer="host", subject="other", kind="parent", status=status)
        for caps in (["observe", "publish"], ["observe"], []):
            node.write("capabilities/set", issuer="host", subject="other", capabilities=caps)
        for op in ("facts/set", "intent/set"):
            node.write(op, issuer="host", name="platform", value="linux", status="active")
        self.assertEqual(node.write("registry/sync")["sync"]["state"], "idle")
        state = node.call("registry/projection", {})["records"]
        self.assertEqual(state["admin:host:relationships:parent:other"]["payload"]["status"], "severed")
        self.assertEqual(state["admin:host:capabilities:other"]["payload"]["capabilities"], [])
        self.assertEqual(state["admin:host:facts:platform"]["schema"], "machine-fact")
        self.assertEqual(state["admin:host:intent:platform"]["schema"], "configuration-intent")
        self.assertGreater(len(node.call("registry/quarantine", {})["records"]), 0)
        self.assertGreater(len(node.call("registry/accepted", {})["records"]), 1)
        request = node.proposal("endpoints/set", **item)
        with patch.object(node.server.runtime.provider, "append", side_effect=OSError("unavailable")):
            node.call("endpoints/set", request, fail="unconfirmed")
        outcome = node.call("registry/outcome", dict(requestId=request["requestId"]))
        self.assertEqual(outcome["outcome"], "unconfirmed")
        self.assertEqual(node.call("registry/projection", {})["records"], state)

    def test_cycle_and_untrusted_authority(self):
        node = self.node()
        rt = node.server.runtime
        for name in ("root", "child", "unknown"):
            rt.public_keys[name] = runtime.generate_keypair(node.keys, name).public_key
        rt.authority_issuers.update(("root", "child"))
        edge = dict(issuer="root", subject="child", kind="parent", status="active")
        node.write("relationships/set", **edge)
        reverse = dict(edge, issuer="child", subject="root")
        node.call("preview", dict(operation="relationships/set", data=reverse), fail="rejected")
        node.call("preview", dict(operation="capabilities/set",
                                   data=dict(issuer="unknown", subject="child", capabilities=["publish"])),
                  fail="rejected")
        self.assertEqual(len(node.call("registry/projection", {})["records"]), 1)

    def test_pair(self):
        parent, child = self.node(), self.node()
        ids = [parent.init("top"), child.init("leaf")]
        names = {"parent": "top", "child": "leaf"}
        first = parent.write("pairing/offer", **names)
        parent.write("pairing/cancel", **names)
        offer = parent.write("pairing/offer", **names)["offer"]
        self.assertNotEqual(first["offer"], offer)
        def peer(action, bundle, answer="yes"):
            terminal = io.StringIO()
            terminal.readline = lambda limit: answer + "\n"
            with patch.object(broker, "CONFIG", child.config), patch.dict(os.environ, SUDO_USER="ash"), \
                    patch("sys.stdin", io.StringIO(json.dumps(bundle, indent=2))):
                return pair_peer.perform(action, "top", "leaf", terminal)
        with self.assertRaises(ValueError):
            peer("accept", offer, "no")
        request = peer("accept", offer)
        self.assertFalse(child.call("pairing/status", names)["paired"])
        parent.call("preview", dict(operation="pairing/approve",
                                    data=dict(**names, request=dict(request, session="0"*64))), fail="rejected")
        approval = parent.write("pairing/approve", **names, request=request)["approval"]
        self.assertEqual(parent.call("pairing/status", names)["pending"]["approval"], approval)
        parent.call("preview", dict(operation="pairing/cancel", data=names), fail="rejected")
        certificate = peer("finish", approval)
        child_result = peer("status", {})
        with patch("time.time", return_value=request["expires"] + 1):
            parent.write("pairing/cancel", **names)
            parent.write("pairing/offer", **names)
            parent_result = parent.write("pairing/confirm", **names, certificate=certificate)
        self.assertEqual(child_result["digest"], parent_result["digest"])
        self.assertEqual(parent_result["parentFingerprint"], ids[0]["publicFingerprint"])
        self.assertEqual(parent_result["childFingerprint"], ids[1]["publicFingerprint"])
        for node in parent, child:
            records = node.call("registry/projection", {})["records"]
            self.assertEqual(sorted(r["schema"] for r in records.values()), ["node-identity", "relationship"])

        parent.write("endpoints/set", issuer="top", name="host", host="top.lab",
                     protocol="https", port=443, status="active")
        parent.write("services/set", issuer="top", name="portal", endpoint="host", status="active")
        parent.write("capabilities/set", issuer="top", subject="leaf", capabilities=["publish"])
        child.server.runtime.ingest(parent.server.runtime.accepted(), retain=False)

        def visible():
            return bool(child.call("services/resolve", dict(name="portal"))["matches"])

        self.assertFalse(visible())
        peer("trust-services", {})
        self.assertTrue(visible())
        self.assertNotIn("top", child.server.runtime.public_keys)
        service, = [r for r in parent.server.runtime.accepted() if r["schema"] == "service"]
        forged = dict(service, payload=dict(service["payload"], status="withdrawn"))
        outcome, = child.server.runtime.ingest([forged], retain=False)
        self.assertEqual(outcome["reason"], "invalid-signature")
        self.assertTrue(visible())
        self.assertNotIn("admin:top:capabilities:leaf", child.server.runtime.projection())
        peer("suspend", {})
        self.assertFalse(visible())
        child.write("pairing/control", **names, status="active")
        self.assertTrue(visible())
        child.write("services/trust", **names, status="withdrawn")
        self.assertFalse(visible())
        child.write("pairing/control", **names, status="severed")
        child.call("preview", dict(operation="pairing/control", data=dict(names, status="active")), fail="rejected")

    def trusted_service(self, authorities=None):
        parent, child = self.node(), self.node(authorities)
        parent.init("top")
        child.init("leaf")
        names = {"parent": "top", "child": "leaf"}
        offer = parent.write("pairing/offer", **names)["offer"]
        request = child.write("pairing/accept", **names, offer=offer)["request"]
        approval = parent.write("pairing/approve", **names, request=request)["approval"]
        certificate = child.write("pairing/finish", **names, approval=approval)["certificate"]
        parent.write("pairing/confirm", **names, certificate=certificate)
        child.write("services/trust", **names, status="active")
        parent.write("endpoints/set", issuer="top", name="host", host="top.lab",
                     protocol="https", port=443, status="active")
        parent.write("services/set", issuer="top", name="portal", endpoint="host", status="active")
        records = [r for r in parent.server.runtime.accepted() if r["schema"] in ("endpoint", "service")]
        return child, names, records, runtime.load_keypair(parent.keys, "top")

    def test_malformed_host_cannot_stall_remote_sync(self):
        child, _, records, _ = self.trusted_service()
        rt = child.server.runtime
        endpoint, = [r for r in records if r["schema"] == "endpoint"]
        for value in (["bad"], {"bad": True}):
            rt.provider.append(dict(endpoint, payload=dict(endpoint["payload"], host=value)))
        self.assertEqual(child.write("registry/sync")["sync"]["state"], "idle")
        self.assertNotIn(endpoint["recordId"], rt.projection())
        for record in records:
            rt.provider.append(record)
        self.assertEqual(child.write("registry/sync")["sync"]["state"], "idle")
        self.assertTrue(child.call("services/resolve", dict(name="portal"))["matches"])

    def test_service_trust_follows_only_reapproved_generation(self):
        child, names, records, initial = self.trusted_service()
        rt = child.server.runtime
        rt.ingest(records, retain=False)
        self.assertTrue(child.call("services/resolve", dict(name="portal"))["matches"])
        stale = child.proposal("services/trust", **names, status="active")
        successor = runtime.generate_keypair(self.root / "replacement", "top")
        for generation, key in enumerate((initial, successor), 1):
            rt.pin_delivery_identities({"top": dict(generation=generation, publicKey=key.public_key)},
                                       {"top": key.public_key})
        self.assertNotIn(records[0]["recordId"], rt.projection())
        child.call("services/trust", stale, fail="stale-preview")
        child.stop()
        child.start()
        rt = child.server.runtime
        status = child.call("pairing/status", names)
        self.assertEqual(status["serviceGeneration"], 2)
        self.assertEqual(status["serviceTrust"], "reapproval-required")
        self.assertFalse(child.call("services/resolve", dict(name="portal"))["matches"])
        replacement = [dict(r, signature=successor.sign(runtime._without_signature(r))) for r in records]
        self.assertTrue(all(r["status"] == "quarantined" for r in rt.ingest(records + replacement, retain=False)))
        child.write("services/trust", **names, status="active")
        self.assertTrue(child.call("services/resolve", dict(name="portal"))["matches"])
        self.assertTrue(all(r["status"] == "quarantined" for r in rt.ingest(records, retain=False)))
        child.stop()
        child.start()
        self.assertTrue(child.call("services/resolve", dict(name="portal"))["matches"])
        self.assertNotIn("top", child.server.runtime.public_keys)

    def test_service_trust_rejects_revocation_in_same_batch_and_after_restart(self):
        root = runtime.generate_keypair(self.root / "authority", "root")
        child, names, records, _ = self.trusted_service({"root": root.public_key})
        rt = child.server.runtime
        rt.ingest(records, retain=False)
        self.assertTrue(child.call("services/resolve", dict(name="portal"))["matches"])
        revocation = runtime.make_revocation(root, "top", 1, "lost")
        outcomes = rt.ingest([revocation, *records], retain=False)
        self.assertEqual(outcomes[0]["status"], "accepted")
        self.assertTrue(all(r["status"] == "quarantined" for r in outcomes[1:]))
        self.assertNotIn(records[0]["recordId"], rt.projection())
        child.stop()
        child.start()
        self.assertFalse(child.call("services/resolve", dict(name="portal"))["matches"])
        child.call("preview", dict(operation="services/trust", data=dict(names, status="active")), fail="rejected")
        self.assertTrue(all(r["status"] == "quarantined"
                            for r in child.server.runtime.ingest(records, retain=False)))

    def test_expiry_and_lost_reply(self):
        node = self.node()
        node.init("host")
        now = int(time.time())
        expiry = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now + 600))
        data = dict(issuer="host", subject="peer", capabilities=["read"])
        op = "capabilities/set"
        request = node.proposal(op, **data, expiry=expiry)
        original = broker.exchange

        def lose_ack(*args):
            original(*args)
            raise TimeoutError()

        with patch.object(broker, "exchange", lose_ack):
            node.call(op, request, fail="unconfirmed")
        receipt = node.call("registry/outcome", {"requestId": request["requestId"]})
        self.assertEqual(receipt["outcome"], "completed")
        with patch("arbor_registry_runtime.daemon.DELIVERY_CONFIG", self.root / "absent"):
            reopened = AdminServer(node.cfg)
        try:
            self.assertEqual(reopened.admin.outcome(request["requestId"]), receipt)
        finally:
            reopened.runtime.close()
        record_id = receipt["result"]["recordId"]
        self.assertIn(record_id, node.call("registry/projection", {})["records"])
        with patch("time.time", return_value=now + 601):
            self.assertNotIn(record_id, node.call("registry/projection", {})["records"])
        node.write("registry/sync")
        self.assertNotIn(record_id, node.call("registry/projection", {})["records"])
        self.assertEqual(node.write(op, **data)["generation"], 2)

    def test_enrollment(self):
        authority = self.node()
        key = runtime.generate_keypair(authority.keys, "root")
        rt = authority.server.runtime
        rt.public_keys["root"] = key.public_key
        rt.authority_issuers.add("root")
        leaf = self.node({"root": key.public_key})
        request = leaf.write("enrollment/request", nodeId="leaf", authorityId="root", platform="linux")
        approval = authority.write("enrollment/approve", authorityId="root", request=request["request"],
                                   requestDigest=request["requestDigest"])
        leaf.write("enrollment/finish", nodeId="leaf", approval=approval["approval"])
        self.assertTrue(leaf.call("identity/inspect", {})["initialized"])
        subject = dict(subject="leaf", generation=1)
        new = leaf.write("recovery/stage", **subject)
        rt.approver_roles["operator"].add("root")
        approval = authority.write("recovery/approve", **subject, issuer="root", role="operator",
                                   newPublicKey=new["newPublicKey"])
        authority.write("identity/revoke", **subject, issuer="root", reason="retired")
        self.assertNotIn("leaf", rt.projection())
        leaf.server.runtime.ingest(rt.accepted(), retain=False)
        self.assertFalse(leaf.call("identity/inspect", {})["initialized"])
        authority.write("recovery/authorize", **subject, issuer="root", newPublicKey=new["newPublicKey"],
                        approvals=[approval["approval"]])
        leaf.server.runtime.ingest(rt.accepted(), retain=False)
        leaf.write("recovery/activate", **subject)
        self.assertEqual(leaf.call("identity/inspect", {})["generation"], 2)

    def test_recovery(self):
        authority = self.node()
        key = runtime.generate_keypair(authority.keys, "root")
        rt = authority.server.runtime
        rt.public_keys["root"] = key.public_key
        rt.authority_issuers.add("root")
        rt.approver_roles["operator"].add("root")
        lost = runtime.generate_keypair(authority.keys, "leaf")
        rt.ingest([runtime.make_identity_generation(key, "leaf", 1, lost.public_key)])
        subject = dict(subject="leaf", generation=1)
        new = authority.write("recovery/stage", **subject)
        approval = authority.write("recovery/approve", **subject, issuer="root", role="operator",
                                   newPublicKey=new["newPublicKey"])
        authority.write("identity/revoke", **subject, issuer="root", reason="retired")
        data = dict(**subject, issuer="root", newPublicKey=new["newPublicKey"], approvals=[approval["approval"]])
        bad = dict(data, approvals=[dict(approval["approval"], signature="A"*86)])
        authority.call("recovery/authorize", authority.proposal("recovery/authorize", **bad), fail="unconfirmed")
        authority.write("recovery/authorize", **data)
        authority.write("recovery/activate", **subject)
        self.assertEqual(runtime.load_keypair(authority.keys, "leaf").public_key, new["newPublicKey"])

    def test_manager_delivery_actions(self):
        # Use the actual delivery state machine. Isolate the external issuer,
        # pinned network route, trustworthy clock and recipient key fixture.
        node = self.node()
        node.init("source")
        rt = node.server.runtime
        engine = delivery.Delivery(rt, node.keys, dict(slots={}, clockWitness="/unused"))
        node.server.delivery = engine
        engine.me, engine.other, engine.realm = "source", "target", "lab"
        engine.key = runtime.load_keypair(node.keys, "source")
        peer = runtime.generate_keypair(self.root / "peer", "target")
        engine.provision([dict(identity=k.issuer, publicKey=k.public_key) for k in (engine.key, peer)])
        engine.route = {"connected": False, "digest": "a" * 64}
        engine.edge = {"from": "source", "to": "target", "status": "active"}
        fixture = Path(runtime.__file__).parents[1] / "tests" / "policy.json"
        age = json.loads(fixture.read_text())["records"]["b"]["payload"]["ageRecipient"]
        rt.ingest([runtime.make_policy_record(peer, policy.BIND, dict(
            realm="lab", recipient="target", recipientGeneration=1, keyGeneration=1, ageRecipient=age))])
        now = int(time.time())

        def issuer(op, **args):
            if op in ("generate", "import"):
                return dict(version=args["version"] + 1), b""
            if op == "issue":
                return dict(observed=True, confirmed=True), b""
            if op == "binding-key":
                return dict(recipient=age), b""
            if op == "seal":
                return {}, b"synthetic" + str(args["version"]).encode()
            raise AssertionError(op)

        def exchange(path, request, body):
            self.assertEqual(path, broker.OPERATOR)
            return node.server._delivery_request(request, os.geteuid(), body)

        with patch.object(broker, "exchange", exchange), patch.object(delivery, "broker", issuer), \
                patch.object(engine, "prepare"), patch.object(delivery, "clock", return_value=(now, True)), \
                patch.object(rt.provider, "_request", create=True):
            source = dict(credentialId="demo")
            issued = node.write("credentials/generate", **source)
            outcome = node.server.admin.outcome(issued["requestId"])
            self.assertEqual(outcome["outcome"], "completed")
            self.assertEqual(outcome["result"]["sourceVersion"], 1)
            self.assertEqual(node.call("credentials/list", {})["credentials"][0]["credentialId"], "demo")
            expiry = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(now + 600))
            node.write("credentials/grant", **source, recipientId="target", slot="web", expiry=expiry)
            grant = node.call("credentials/inspect", source)["grantId"]
            node.write("credentials/retry", **source, grantId=grant)
            engine.edge["status"] = "suspended"
            self.assertFalse(engine.decision(engine.releases("source")[0])["allowed"])
            node.call("preview", dict(operation="credentials/retry", data=dict(source, grantId=grant)),
                      fail="rejected")
            engine.edge["status"] = "active"
            self.assertEqual(node.write("credentials/rotate", **source)["sourceVersion"], 2)
            node.write("credentials/revoke", **source, grantId=grant)
            status = node.call("delivery/projection", {})
            self.assertEqual(status["deliveries"][0]["withdrawalStatus"], "unconfirmed")
            self.assertIn("credentials/import", node.call("runtime/capabilities", {})["operations"])

    def test_protected_import(self):
        path = self.root / "delivery.sock"
        op = "credentials/import"
        raw = b"SYNTHETIC-test-value"
        data = dict(credentialId="web", requestId="unique", expectedRevision="a"*64)
        request = dict(actor="ash", operation=op, data=data)
        received = []
        with socket.socket(socket.AF_UNIX) as server, patch.object(broker, "OPERATOR", str(path)):
            server.bind(str(path))
            server.listen(1)
            server.settimeout(3)

            def receive():
                conn, _ = server.accept()
                with conn, conn.makefile("rb") as stream:
                    received.extend([stream.readline(), stream.read()])
                    response = dict(format="arbor-manager/runtime-response", version=1, operation=op,
                                    status="accepted", requestId="unique", credentialId="web", secret=raw.decode())
                    conn.sendall(json.dumps(response).encode() + b"\n")

            thread = threading.Thread(target=receive)
            thread.start()
            out = io.BytesIO()
            broker.run(io.BytesIO(json.dumps(request).encode() + b"\n" + raw), out)
            thread.join()
            self.assertTrue(json.loads(out.getvalue())["ok"])
            self.assertNotIn(raw, out.getvalue())
            self.assertNotIn(raw, received[0])
            self.assertEqual(json.loads(received[0])["data"], data)
            self.assertEqual(received[1], raw)
            for bad in (b"", b"\x00", b"x"*65537, b"\xff", b"a\nb"):
                with self.assertRaises(ValueError):
                    broker.dispatch(request, bad)


if __name__ == "__main__":
    unittest.main()
