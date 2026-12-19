"""Simulated Registry adapter used by the installed NixOS terminal test."""
import getpass
import hashlib
from pathlib import Path
import json
import os
import pwd
import sys

fixture = json.load(open(sys.argv[1], encoding="utf-8"))["responses"]
assert sys.argv[2:] == ["--config", "/etc/arbor-registry/config.json"]
assert not any(key in os.environ for key in ("ARBOR_REGISTRY_CONFIG", "PYTHONPATH", "SENTINEL_ENV"))
request = json.load(sys.stdin)
assert set(request) == {"data", "operation", "version", "protocol"}
assert request["version"] == 1 and request["protocol"] == "arbor-manager/runtime-adapter"
operation, fields = request["operation"], request["data"]
account = pwd.getpwuid(os.geteuid()).pw_name
state = Path("/run/arbor-tui-fixture")
if operation in ("runtime/capabilities", "delivery/projection"):
    assert account in ("viewer", "operator")
else:
    assert account == "arbor-registry"
    with (state / "calls").open("a") as calls:
        calls.write(operation + "\n")
print("simulated backend stderr marker", file=sys.stderr)
response = dict(format="arbor-manager/runtime-response", version=1, status="accepted", operation=operation)
if operation in fixture:
    response.update(fixture[operation])
if operation == "runtime/capabilities":
    if Path("/tmp/arbor-tui-empty-capabilities").exists():
        Path("/tmp/arbor-tui-empty-capabilities").unlink()
        response["operations"] = []
    if os.path.exists("/tmp/arbor-tui-incompatible"):
        response["version"] = 99
elif operation == "delivery/projection":
    if os.path.exists("/tmp/arbor-tui-unavailable"):
        sys.exit(1)
    pending = response["deliveries"][0]
    pending["secretValue"] = "simulated result marker"
    pending["grantId"] = "a" * 64
    history = {key: value for key, value in pending.items() if key != "withdrawalStatus"}
    response["deliveries"].append(dict(history, issuerId="unknown", recipientId="issuer"))
    for index, stage in enumerate(("imported", "failed", "withdrawn", "unknown"), 2):
        response["deliveries"].append(dict(history, grantId=f"g-{index}",
                                          receiptStage=stage, observation="observed"))
    response["deliveries"].append(dict(history, grantId="invalid-id", issuerId="/invalid"))
    missing = dict(history, grantId="missing-id")
    missing.pop("issuerId")
    response["deliveries"].append(missing)
    if Path("/tmp/arbor-tui-confirm-withdrawal").exists():
        pending.pop("withdrawalStatus")
        pending["receiptStage"] = "withdrawn"
elif operation == "identity/inspect":
    identity = state / "identity"
    response["initialized"] = identity.exists()
    if response["initialized"]:
        response.update(nodeId=identity.read_text(), localGenesis=True, publicFingerprint="a" * 64)
    if os.isatty(2) or Path("/dev/tty").exists():
        try:
            with open("/dev/tty", "w") as tty:
                tty.write("Simulated protected identity adapter reached.\n")
        except OSError:
            pass
elif operation == "identity/init-self":
    (state / "identity").write_text(fields["nodeId"])
    response.update(nodeId=fields["nodeId"], localGenesis=True)
elif operation == "enrollment/status":
    response.update(authorityTrusted=True, canApprove=True, enrollmentState="pending",
                    authorityId=fields["authorityId"])
elif operation == "enrollment/request":
    artifact = dict(nodeId=fields["nodeId"], requestedParent=fields["authorityId"], platform=fields["platform"])
    request_digest = hashlib.sha256(json.dumps(artifact, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    response.update(request=artifact, requestDigest=request_digest)
elif operation == "enrollment/approve":
    response["approval"] = dict(recordId=fields["request"]["nodeId"], issuer=fields["authorityId"],
                                payload=dict(enrollmentRequestDigest=fields["requestDigest"]))
elif operation == "enrollment/finish":
    response["nodeId"] = fields["nodeId"]
elif operation == "credentials/inspect":
    response.update({key: value for key, value in fields.items() if key != "action"})
    if fields["credentialId"] == "stale":
        revision = state / "revision"
        response["revision"] = revision.read_text() if revision.exists() else "d" * 64
        revision.write_text("e" * 64)
elif operation.startswith("credentials/") and operation not in fixture:
    assert len(fields["requestId"]) == 32
    revision = ((state / "revision").read_text() if fields["credentialId"] == "stale"
                else fixture["credentials/inspect"]["revision"])
    if fields["expectedRevision"] != revision:
        response.update(status="rejected", reason="stale-preview")
    else:
        with (state / "mutations").open("a") as ledger:
            ledger.write(f"{operation} {fields['credentialId']}\n")
        if operation == "credentials/import":
            assert getpass.getpass("Simulated protected value: ") == "simulated-hidden-input"
        response.update(requestId=fields["requestId"], credentialId=fields["credentialId"])
elif operation.startswith("pairing/") and operation not in fixture:
    assert fields["parent"] == "issuer" and fields["child"] == "recipient"
    assert len(fields["requestId"]) == 32
    assert fields["expectedRevision"] == fixture["pairing/status"]["revision"]
    response.update(fixture["pairing/status"])
    response.update(paired=True, digest="c" * 64)
    (state / "paired").touch()
elif operation == "pairing/status" and (state / "paired").exists():
    response.update(paired=True, digest="c" * 64)
print(json.dumps(response))
