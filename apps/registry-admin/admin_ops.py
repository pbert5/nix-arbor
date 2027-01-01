"""Fixed operations executed inside the daemon's serialization lock."""

import hashlib
import json
import re
import secrets
import time

from arbor_registry_runtime import enrollment, pairing, policy, runtime
from arbor_registry_runtime.bao_local import require
from arbor_registry_runtime.runtime import _digest

READS = {
    "identity/inspect": "", "registry/summary": "nodeId", "enrollment/status": "authorityId",
    "registry/status": "", "registry/projection": "", "registry/accepted": "",
    "registry/quarantine": "", "pairing/status": "parent child", "services/resolve": "name",
}
WRITES = {
    "identity/init-self": "nodeId domain",
    "registry/sync": "",
    "enrollment/request": "nodeId authorityId platform",
    "enrollment/approve": "authorityId request requestDigest",
    "enrollment/finish": "nodeId approval",
    "pairing/offer": "parent child",
    "pairing/accept": "parent child offer",
    "pairing/approve": "parent child request",
    "pairing/finish": "parent child approval",
    "pairing/confirm": "parent child certificate",
    "pairing/cancel": "parent child",
    "pairing/probe": "parent child",
    "relationships/set": "issuer subject kind status",
    "capabilities/set": "issuer subject capabilities",
    "endpoints/set": "issuer name host port protocol status",
    "services/set": "issuer name endpoint status",
    "facts/set": "issuer name value status",
    "intent/set": "issuer name value status",
    "identity/revoke": "issuer subject generation reason",
    "recovery/stage": "subject generation",
    "recovery/approve": "issuer subject generation newPublicKey role",
    "recovery/authorize": "issuer subject generation newPublicKey approvals",
    "recovery/activate": "subject generation",
}


def validate(op, data, fields):
    require(isinstance(data, dict))
    if op == "identity/inspect" and fields is READS:
        require(data.keys() <= {"nodeId"})
    elif op in ("registry/accepted", "registry/quarantine", "registry/projection") and fields is READS:
        require(data.keys() <= {"cursor"} and type(data.get("cursor", 0)) is int
                and 0 <= data.get("cursor", 0) < 2**31)
    else:
        require(data.keys() == set(fields[op].split()))
    for name in data.keys() & {"nodeId", "authorityId", "parent", "child", "issuer", "subject",
                               "name", "endpoint", "reason", "value", "platform"}:
        enrollment._identifier(data[name])
    if "domain" in data:
        pairing._text(data["domain"], pairing._DOMAIN)
    if "generation" in data:
        require(type(data["generation"]) is int and 1 <= data["generation"] < 2**31)
    if "newPublicKey" in data:
        pairing._binary(data["newPublicKey"], 32)
    if "role" in data:
        require(data["role"] in ("operator", "parent", "peer"))
    if op == "enrollment/approve":
        enrollment._validate_request(data["request"])
        require(_digest(data["request"]) == data["requestDigest"])
    if op == "enrollment/finish":
        enrollment._validate_approval(data["approval"])
    if op == "relationships/set":
        require(data["kind"] in ("parent", "peer", "recovery")
                and data["status"] in ("active", "standby", "suspended", "severed"))
    elif "status" in data:
        require(data["status"] in ("active", "withdrawn"))
    if op == "capabilities/set":
        caps = data["capabilities"]
        require(isinstance(caps, list) and len(caps) <= 64 and len(set(caps)) == len(caps))
        for item in caps:
            enrollment._identifier(item)
    if op == "endpoints/set":
        require(data["protocol"] in ("https", "http", "tcp", "udp")
                and type(data["port"]) is int and 1 <= data["port"] <= 65535)
        require(len(data["host"]) <= 253 and all(
            re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?", part)
            for part in data["host"].split(".")))
    if op == "recovery/authorize":
        approvals = data["approvals"]
        require(isinstance(approvals, list) and 0 < len(approvals) <= 32)
        for item in approvals:
            pairing._fields(item, "issuer", "approver", "subject", "generation", "operation", "decision",
                            "newPublicKey", "newGeneration", "role", "approverGeneration", "proposalDigest", "signature")
            enrollment._identifier(item["issuer"])
            pairing._binary(item["signature"], 64)
            require(all(type(item[k]) is int for k in ("approverGeneration", "generation", "newGeneration")))


def fingerprint(key):
    return hashlib.sha256(key.encode("ascii")).hexdigest()


def summary(record):
    # Neither arbitrary quarantine data nor private pairing transcripts belong
    # in a general list view. Only project public schema fields.
    if not isinstance(record, dict):
        return {}
    fields = set("""identity authorityRoot domain platform kind from to status subject capabilities scope
                    name endpoint host protocol port category value generation publicKey approverGeneration
                    role reason grantId recipient revision slot sourceVersion stage releaseId expiresAt
                    lostGeneration newGeneration proposalDigest digest""".split())
    payload = record.get("payload", {})
    return {**{k: record[k] for k in ("issuer", "generation", "schema", "recordId", "predecessor")
               if type(record.get(k)) in (int, str)},
            "digest": _digest(record),
            "payload": {k: v for k, v in payload.items() if k in fields and (
                type(v) in (str, int) or (type(v) is list and all(type(i) is str for i in v)))}}


def progress(state):
    # Provider-side error messages and cursors can contain private details.
    return {k: state[k] for k in ("state", "records", "pages", "backlog", "lastSyncAt") if k in state}


class Admin:
    def __init__(self, server):
        self.server = server
        self.rt = server.runtime
        self.db = self.rt.db
        self.pair = pairing.Pairing(self.rt, server.key_dir)
        self.db.executescript("""
          CREATE TABLE IF NOT EXISTS admin_actions(
            id TEXT PRIMARY KEY, actor TEXT, operation TEXT, revision TEXT, requested INTEGER, outcome TEXT);
          CREATE TABLE IF NOT EXISTS admin_pairs(
            parent TEXT, child TEXT, body TEXT, PRIMARY KEY(parent,child));
          CREATE TABLE IF NOT EXISTS admin_instance(id INTEGER PRIMARY KEY, nonce TEXT);
          INSERT OR IGNORE INTO admin_instance VALUES (1,hex(randomblob(32)));
        """)
        self.instance, = self.db.execute("SELECT nonce FROM admin_instance WHERE id=1").fetchone()

    def handle(self, request):
        request_id = None
        try:
            pairing._fields(request, "actor", "operation", "data")
            actor, op, data = request["actor"], request["operation"], request["data"]
            require(actor in ("ash", "akadmin") and isinstance(data, dict))
            if op == "preview":
                pairing._fields(data, "operation", "data")
                result = self.preview(actor, data["operation"], data["data"])
            elif op in READS:
                validate(op, data, READS)
                result = self.read(op, data)
            else:
                data = data.copy()
                proposed = pairing._text(data.pop("requestId"), r"[A-Za-z0-9][A-Za-z0-9_-]{0,63}")
                expected = pairing._text(data.pop("expectedRevision"), policy.HEX)
                if self.db.execute("SELECT 1 FROM admin_actions WHERE id=?", (proposed,)).fetchone():
                    return dict(ok=False, error="replayed")
                if self.preview(actor, op, data)["revision"] != expected:
                    return dict(ok=False, error="stale-preview")
                # Reserve before any side effect. A lost response is uncertain
                # until readback. Never execute the same approval twice.
                with self.db:
                    self.db.execute("INSERT INTO admin_actions VALUES (?,?,?,?,?,?)",
                                    (proposed, actor, op, expected, int(time.time()), "requested"))
                request_id = proposed
                result = self.write(op, data, request_id)
                with self.db:
                    self.db.execute("UPDATE admin_actions SET outcome='completed' WHERE id=?", (request_id,))
                result["requestId"] = request_id
            return dict(ok=True, result=result)
        except Exception:
            self.db.rollback()
            if request_id:
                with self.db:
                    self.db.execute("UPDATE admin_actions SET outcome='unconfirmed' WHERE id=?", (request_id,))
            return dict(ok=False, error="rejected")

    def manager(self, op, data):
        return self.server._manager_request(dict(protocol="arbor-manager/runtime-adapter",
                                                 version=1, operation=op, data=data))

    def read(self, op, data):
        if op == "registry/status":
            status = self.rt.status()
            return {**{k: status[k] for k in ("records", "accepted", "quarantined", "projected")},
                    "sync": progress(status["sync"]), "worker": progress(self.server.sync_worker.status()),
                    "pending": [dict(parent=p, child=c, stage=json.loads(body)["stage"])
                                for p, c, body in self.db.execute("SELECT * FROM admin_pairs")]}
        if op in ("registry/projection", "registry/accepted", "registry/quarantine"):
            return self.records(op, data.get("cursor", 0))
        if op == "services/resolve":
            return self.resolve(data["name"])
        if op == "pairing/status":
            return self.pair_state(data)
        return self.manager(op, data)

    def records(self, op, cursor):
        # Page by both count and encoded bytes so an untrusted provider
        # cannot disable inspection simply by filling the quarantine.
        filtered = "quarantined" if op == "registry/quarantine" else "accepted"
        projection = op == "registry/projection"
        if projection:
            query = ("SELECT r.envelope,r.reason FROM records r JOIN projection p "
                     "ON r.record_id=p.record_id AND r.generation=p.generation "
                     "WHERE r.status=? ORDER BY r.record_id")
        else:
            query = "SELECT envelope,reason FROM records WHERE status=? ORDER BY record_key"
        total, = self.db.execute("SELECT COUNT(*) FROM (" + query + ")", (filtered,)).fetchone()
        rows = self.db.execute(query + " LIMIT 250 OFFSET ?", (filtered, cursor))
        result = {} if projection else []
        size = 0
        for raw, reason in rows:
            record = json.loads(raw)
            if filtered == "quarantined":
                item = dict(reason=reason, digest=_digest(record))
                for key in ("schema", "recordId"):
                    value = record.get(key) if isinstance(record, dict) else None
                    if isinstance(value, str) and re.fullmatch(r"[A-Za-z0-9_.:-]{1,300}", value):
                        item[key] = value
            else:
                item = summary(record)
            size += len(json.dumps(item))
            if size > 900000 and result:
                break
            if projection:
                result[record["recordId"]] = item
            else:
                result.append(item)
        end = cursor + len(result)
        return dict(records=result, total=total, nextCursor=end if end < total else None)

    def preview(self, actor, op, data):
        validate(op, data, WRITES)
        local = self.manager("identity/inspect", {})
        result = {"nodeId": local["nodeId"] or data.get("issuer") or data.get("nodeId"),
                  "publicFingerprint": local.get("publicFingerprint")}
        if op.startswith("pairing/"):
            result.update(self.pair_state(data))
            self.check_step(op, data, result)
        if op.startswith("enrollment/"):
            authority = data["approval"]["issuer"] if op == "enrollment/finish" else data["authorityId"]
            result.update(self.manager("enrollment/status", {"authorityId": authority}))
        if "issuer" in data:
            key = self.signer(data["issuer"])
            result.update(issuer=key.issuer, issuerFingerprint=fingerprint(key.public_key))
        if "subject" in data:
            result.update(self.impact(data["subject"]))
        if op.endswith("/set"):
            schema, record_id, payload = self.projection_record(op, data)
            current = self.rt.projection().get(record_id)
            result.update(recordId=record_id, schema=schema, proposed=payload,
                          current=summary(current) if current else None)
        # Include quarantined envelopes and current decisions. A node switch,
        # changed action, changed signer or concurrent write invalidates consent.
        state = hashlib.sha256()
        for row in self.db.execute("SELECT envelope,status FROM records ORDER BY record_key"):
            state.update(runtime.canonical_json(row))
        result["revision"] = _digest([self.instance, actor, op, data, local, result, state.hexdigest()])
        return result

    def write(self, op, data, request_id):
        if op == "registry/sync":
            return {"sync": progress(self.rt.sync())}
        if op.startswith("pairing/"):
            return self.step(op, data, request_id)
        if op.endswith("/set"):
            return self.publish(data["issuer"], *self.projection_record(op, data))
        if op.startswith("recovery/") or op == "identity/revoke":
            return self.lifecycle(op, data)
        return self.manager(op, data)

    def pair_state(self, data):
        parent, child = data["parent"], data["child"]
        names = dict(parent=parent, child=child)
        preview = self.pair.handle("preview", names)
        local = preview["local"]
        require(parent != child and local["identity"] in (parent, child))
        row = self.db.execute("SELECT body FROM admin_pairs WHERE parent=? AND child=?", (parent, child)).fetchone()
        result = dict(**names, nodeId=local["identity"], publicFingerprint=fingerprint(local["publicKey"]),
                      realm=local["domain"], generation=1, pending=json.loads(row[0]) if row else None,
                      revision=preview["revision"], paired=preview["paired"], digest=preview["digest"])
        if preview["paired"]:
            certificate = preview["certificate"]
            request = pairing._certificate(certificate)
            result.update(certificate=certificate, **self.fingerprints(request))
        return result

    @staticmethod
    def fingerprints(request):
        result = {}
        for name in ("parent", "child"):
            result[name + "Fingerprint"] = fingerprint(request[name]["publicKey"])
            result[name + "Transport"] = request[name].get("peerId", "unbound")
        return result

    def check_step(self, op, data, state):
        """Validate exchanged public bundles before showing a signable preview."""
        if op == "pairing/probe":
            require(state["paired"])
            return
        require(not state["paired"])
        pending = state["pending"] or {}
        now = int(time.time())
        if op == "pairing/cancel":
            # A signed approval cannot be rescinded after export.
            require(pending and (pending["stage"] != "approval" or pending["expires"] <= now))
            return
        parent_side = op in ("pairing/offer", "pairing/approve", "pairing/confirm")
        local = self.pair.handle("identity", {})
        require(local["identity"] == data["parent" if parent_side else "child"])
        if op in ("pairing/offer", "pairing/accept"):
            require(not pending or pending["expires"] <= now)
        if op == "pairing/offer":
            return
        if op == "pairing/accept":
            offer = data["offer"]
            pairing._fields(offer, "type", "parent", "child", "session", "expires", "signature")
            pairing._endpoints(offer["parent"], local)
            pairing._verify(offer, "offer", offer["parent"])
            pairing._text(offer["session"], policy.HEX)
            require(type(offer["expires"]) is int and now < offer["expires"] <= now + pairing.LIFETIME
                    and offer["child"] == data["child"] and offer["parent"]["identity"] == data["parent"])
            request = dict(parent=offer["parent"], child=local)
        elif op == "pairing/approve":
            offer = pending["offer"]
            request = pairing._request(data["request"], offer["session"])
            require(now < offer["expires"] and request["parent"] == local == offer["parent"]
                    and request["child"]["identity"] == data["child"])
        elif op == "pairing/finish":
            request = pairing._approval(data["approval"], pending["request"]["session"])
            require(request == pending["request"] and request["child"] == local)
        else:
            certificate = data["certificate"]
            request = pairing._certificate(certificate)
            require(certificate["approval"] == pending["approval"] and request["parent"] == local)
        state.update(self.fingerprints(request))

    def step(self, op, data, request_id):
        names = {k: data[k] for k in ("parent", "child")}
        state = self.pair_state(names)
        self.check_step(op, data, state)
        parent_side = state["nodeId"] == data["parent"]
        scope = dict(**names, action="pairing/offer" if parent_side else "pairing/accept",
                     requestId=request_id, expectedRevision=state["revision"])
        if op == "pairing/probe":
            outcome = self.pair.handle("probe", dict(**names, nonce=secrets.token_hex(32)))
            require(outcome["status"] == "accepted")
            return outcome
        if op == "pairing/offer":
            local, key = self.pair._local()
            value = pairing._sign(key, "offer", parent=local, child=data["child"],
                                  expires=int(time.time()) + pairing.LIFETIME, session=secrets.token_hex(32))
            stage, expires = "offer", value["expires"]
        elif op == "pairing/accept":
            offer = data["offer"]
            value = self.pair.handle("request", dict(scope=scope, parent=offer["parent"],
                                                     session=offer["session"]))["value"]
            stage, expires = "request", value["expires"]
        elif op == "pairing/approve":
            request = data["request"]
            value = self.pair.handle("approve", dict(scope=scope, request=request,
                                                     session=request["session"]))["value"]
            stage, expires = "approval", request["expires"]
        else:
            if op == "pairing/finish":
                approval = data["approval"]
                self.pair.handle("accept", dict(scope=scope, approval=approval,
                                                session=approval["request"]["session"]))
            elif op == "pairing/confirm":
                self.pair.handle("commit", dict(scope=scope, certificate=data["certificate"]))
            else:
                require(op == "pairing/cancel")
            with self.db:
                self.db.execute("DELETE FROM admin_pairs WHERE parent=? AND child=?", (data["parent"], data["child"]))
            return self.pair_state(names)
        pending = dict(stage=stage, expires=expires, **{stage: value})
        with self.db:
            self.db.execute("INSERT OR REPLACE INTO admin_pairs VALUES (?,?,?)",
                            (data["parent"], data["child"], json.dumps(pending)))
        return {**self.pair_state(names), stage: value}

    def signer(self, issuer):
        key = runtime.load_keypair(self.server.key_dir, issuer)
        require(key and key.public_key == self.rt.public_keys.get(issuer))
        if issuer in self.rt.local_authorities:
            require(self.rt.state_summary(issuer)["localIdentity"]["selfRooted"])
        else:
            enrollment._external(self.rt, issuer)
        return key

    def impact(self, subject):
        projected = self.rt.projection()
        affected = {subject}
        while True:
            children = {r["payload"]["to"] for r in projected.values()
                        if r["schema"] == "relationship" and r["payload"].get("kind") == "parent"
                        and r["payload"].get("from") in affected and r["payload"].get("status") == "active"}
            if children <= affected:
                break
            affected |= children
        return {"descendants": sorted(affected - {subject}),
                "services": sorted(k for k, v in projected.items() if v["schema"] == "service"
                                   and v["payload"].get("authorityRoot") in affected)}

    def projection_record(self, op, data):
        issuer = data["issuer"]
        payload = dict(authorityRoot=issuer)
        if issuer in self.rt.local_authorities:
            payload["domain"] = self.rt.local_authorities[issuer][0]
        target = data.get("subject", data.get("name"))
        if op == "relationships/set":
            require(issuer != target)
            schema = "relationship"
            target = data["kind"] + ":" + target
            payload.update({"from": issuer, "to": data["subject"], "kind": data["kind"],
                            "scope": [], "status": data["status"], "autonomy": "dependent"})
            if data["kind"] == "parent":
                require(not self.db.execute(
                    "SELECT 1 FROM parent_pairs WHERE parent_name=? AND child_name=?",
                    (issuer, data["subject"])).fetchone())
            if data["kind"] == "parent" and data["status"] == "active":
                require(issuer not in self.impact(data["subject"])["descendants"])
                for record in self.rt.projection().values():
                    p = record["payload"]
                    if (record["schema"] == "relationship" and p.get("kind") == "parent"
                            and p.get("to") == data["subject"] and p.get("status") == "active"):
                        require(p["from"] == issuer and "pairingProtocol" not in p)
        elif op == "capabilities/set":
            require(issuer != target)
            schema = "capability"
            payload.update(subject=target, capabilities=sorted(data["capabilities"]))
        else:
            # The candidate has no fact or intent wire family. Preserve the
            # category in a disjoint public service metadata namespace.
            schema = "endpoint" if op == "endpoints/set" else "service"
            payload.update(category=op.split("/")[0], **{k: v for k, v in data.items() if k != "issuer"})
        record_id = f"admin:{issuer}:{op.split('/')[0]}:{target}"
        if schema == "relationship":
            payload["relationshipId"] = record_id
        return schema, record_id, payload

    def publish(self, issuer, schema, record_id, payload):
        current = self.rt.projection().get(record_id)
        generation = current["generation"] + 1 if current else 1
        if current:
            require(current["schema"] == schema and current["payload"]["authorityRoot"] == issuer)
        unsigned = dict(protocolEpoch=1, wireVersion=1, schemaVersion=1, recordVersion=generation,
                        generation=generation, recordId=record_id, schema=schema, issuer=issuer,
                        predecessor=f"{record_id}:{generation-1}" if current else None, payload=payload)
        record = dict(unsigned, signature=self.signer(issuer).sign(unsigned))
        self.admit(record)
        return summary(record)

    def admit(self, record):
        # Refuse invalid transitions *before* sending anything to retention.
        # Rollback also restores the previous projection on a rejected cycle.
        with self.db:
            outcome, = self.rt.ingest([record], retain=False, commit=False)
            require(outcome["status"] == "accepted")
            if record["schema"] in self.rt._PROJECTION_SCHEMAS:
                current = self.rt.projection()[record["recordId"]]
                require(current["generation"] == record["generation"] and current["payload"] == record["payload"])
            self.rt.provider.append(record)

    def resolve(self, name):
        records = self.rt.projection()
        matches = []
        for key, record in records.items():
            payload = record["payload"]
            if (record["schema"] != "service" or payload.get("category") != "services"
                    or payload.get("name") != name or payload.get("status") != "active"):
                continue
            root = payload["authorityRoot"]
            require(key == f"admin:{root}:services:{name}")
            endpoint = records.get(f"admin:{root}:endpoints:{payload['endpoint']}")
            if (endpoint and endpoint["schema"] == "endpoint" and endpoint["payload"].get("status") == "active"
                    and endpoint["payload"].get("authorityRoot") == root):
                matches.append(dict(service=summary(record), endpoint=summary(endpoint)))
        return {"matches": matches}

    def lifecycle(self, op, data):
        subject, generation = data["subject"], data["generation"]
        require(subject not in self.rt.local_authorities)
        # Only the issuer responsible for this published generation may
        # retire or replace it. Never promote an arbitrary submitted key.
        history = [(status, reason, json.loads(raw)) for status, reason, raw in self.db.execute(
            "SELECT status,reason,envelope FROM records WHERE record_id=? AND generation=?",
            (subject, generation))]
        old, = [r for status, reason, r in history if (status == "accepted" or reason == "revoked-generation")
                and r["schema"] in ("node-identity", "identity-generation")
                and r["payload"].get("identity") == subject]
        issuer = old["issuer"]
        enrollment._external(self.rt, issuer)
        require(issuer != subject)
        next_gen = generation + 1
        if op in ("recovery/stage", "recovery/activate"):
            active = runtime.load_keypair(self.server.key_dir, subject)
            require(not active or active.public_key == old["payload"]["publicKey"])
            if op == "recovery/stage":
                candidate = runtime.load_keypair(self.server.key_dir, f"{subject}.g{next_gen}")
                if not candidate:
                    candidate = runtime.stage_keypair(self.server.key_dir, subject, next_gen)
                return dict(subject=subject, generation=generation, newPublicKey=candidate.public_key)
            current = self.rt.projection()[subject]
            require(current["generation"] == next_gen and current["schema"] == "identity-generation")
            raw, = self.db.execute("SELECT envelope FROM records WHERE status='accepted' AND record_id=?",
                                   (f"{subject}:recovery:{generation}",)).fetchone()
            authorization = json.loads(raw)
            require(authorization["issuer"] == issuer and
                    current["payload"]["recoveryAuthorizationDigest"] == _digest(authorization))
            key = self.rt.activate_recovery_keypair(self.server.key_dir, subject, next_gen, authorization)
            return dict(subject=subject, generation=next_gen, publicFingerprint=fingerprint(key.public_key))
        key = self.signer(data["issuer"])
        if op == "recovery/approve":
            require(key.issuer != subject and key.issuer in self.rt.approver_roles[data["role"]])
            return dict(approval=runtime.make_recovery_approval(
                key, subject, generation, role=data["role"], approver_generation=1,
                new_public_key=data["newPublicKey"]))
        require(issuer == key.issuer)
        if op == "identity/revoke":
            # Legacy node-identity records without identityGeneration are
            # not actually retired by a generation revocation.
            require(old["schema"] == "identity-generation"
                    or old["payload"].get("identityGeneration") == generation)
            record = runtime.make_revocation(key, subject, generation, data["reason"])
            self.admit(record)
            return summary(record)
        require(op == "recovery/authorize" and old["schema"] == "identity-generation"
                and old["payload"]["publicKey"] != data["newPublicKey"])
        # The candidate only materializes successors of retired generations.
        require(any(reason == "revoked-generation" and r == old for _, reason, r in history))
        authorization = runtime.make_recovery_authorization(
            key, subject, generation, data["newPublicKey"], data["approvals"])
        successor = runtime.make_identity_generation(
            key, subject, next_gen, data["newPublicKey"], predecessor=f"{subject}:{generation}",
            recovery_authorization=authorization)
        with self.db:
            outcomes = self.rt.ingest([authorization, successor], retain=False, commit=False)
            require(all(r["status"] == "accepted" for r in outcomes))
            require(self.rt.projection()[subject]["payload"] == successor["payload"])
            self.rt.provider.append(authorization)
            self.rt.provider.append(successor)
        return dict(authorization=summary(authorization), replacement=summary(successor))
