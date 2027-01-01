"""Replay signed metadata into an isolated local policy check after recovery."""
import json
import sqlite3
import tempfile
from pathlib import Path

from arbor_registry_runtime import policy
from arbor_registry_runtime.delivery import Delivery
from arbor_registry_runtime.runtime import (
    FileProvider, Runtime, RuntimeKey, load_keypair, make_identity_generation,
    make_recovery_approval, make_recovery_authorization, make_revocation,
)
from nacl.signing import SigningKey

state = Path("/var/lib/arbor-registry")
db = sqlite3.connect(f"file:{state}/registry.sqlite3?mode=ro", uri=True)
history = [json.loads(r) for (r,) in db.execute("SELECT envelope FROM delivery_history")]
pins = dict(db.execute("SELECT issuer,public_key FROM delivery_identity_pins WHERE generation=1"))
assert set(pins) == {"alpha", "beta"}
endpoints = [dict(identity=name, publicKey=key) for name, key in pins.items()]
local = load_keypair(state / "keys", "alpha")
assert local.public_key == pins["alpha"]
release = next(r for r in history if r["schema"] == policy.RELEASE and r["issuer"] == "beta")
scope = release["payload"]
assert scope["slot"] == "demo" and scope["recipient"] == "alpha"
active = [r for r in history if r["schema"] in {policy.BIND, policy.GRANT, policy.RELEASE}
          and (r["recordId"] in {scope["bindingId"], scope["grantRecordId"], release["recordId"]})]
assert len(active) == 3

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    runtime = Runtime(root / "db", FileProvider(root / "records"), {"alpha": local.public_key},
                      authority_issuers={"alpha"})
    engine = Delivery(runtime, root / "keys", dict(slots={"demo": "beta"}, clockWitness="/run/trusted-time"))
    engine.me, engine.other, engine.realm = "alpha", "beta", "test"
    engine.key, engine.route = local, {"connected": True}
    engine.provision(endpoints)
    runtime.ingest(active, retain=False)
    assert engine.decision(release)["allowed"]
    engine.cfg["slots"].clear()
    assert engine.decision(release)["reason"] == "local-denial"
    engine.cfg["slots"]["demo"] = "beta"
    assert not engine.decision(release, "0" * 64)["allowed"]
    for patch in (dict(slot="wrong"), dict(recipient="gamma"), dict(issuerGeneration=2)):
        bad = release | {"payload": scope | patch}
        assert runtime.ingest([bad], retain=False)[0]["status"] == "quarantined"
    runtime.ingest(active, retain=False)
    assert len(engine.releases("beta")) == 1
    assert engine.decision(release)["allowed"]
    next_key = RuntimeKey("beta", SigningKey.generate())
    approval = make_recovery_approval(local, "beta", 1, role="operator", approver_generation=1,
                                      new_public_key=next_key.public_key, new_generation=2)
    auth = make_recovery_authorization(local, "beta", 1, next_key.public_key, [approval])
    replacement = make_identity_generation(local, "beta", 2, next_key.public_key,
                                            predecessor="beta:1", recovery_authorization=auth)
    runtime.ingest([make_identity_generation(local, name, 1, key) for name, key in pins.items()]
                   + [make_revocation(local, "beta", 1, "lost"), auth, replacement], retain=False)
    engine.provision(endpoints)
    assert engine.ids["beta"]["generation"] == 2
    assert engine.ids["beta"]["previousKeys"] == [pins["beta"]]
    assert not engine.decision(release)["allowed"]
    runtime.ingest(active, retain=False)
    assert not engine.decision(release)["allowed"]
    runtime.close()
