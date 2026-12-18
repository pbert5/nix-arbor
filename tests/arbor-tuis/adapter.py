"""Simulated Registry adapter used by the installed NixOS terminal test."""
import getpass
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
if operation not in ("runtime/capabilities", "delivery/projection"):
    assert pwd.getpwuid(os.geteuid()).pw_name == "arbor-registry"
print("simulated backend stderr marker", file=sys.stderr)
response = dict(format="arbor-manager/runtime-response", version=1, status="accepted", operation=operation)
if operation in fixture:
    response.update(fixture[operation])
if operation == "runtime/capabilities":
    if os.path.exists("/tmp/arbor-tui-incompatible"):
        response["version"] = 99
elif operation == "delivery/projection":
    if os.path.exists("/tmp/arbor-tui-unavailable"):
        sys.exit(1)
    response["deliveries"][0]["secretValue"] = "simulated result marker"
elif operation == "identity/inspect":
    response["initialized"] = False
elif operation == "credentials/inspect":
    response.update({key: value for key, value in fields.items() if key != "action"})
elif operation.startswith("credentials/") and operation not in fixture:
    assert fields["expectedRevision"] == fixture["credentials/inspect"]["revision"]
    assert len(fields["requestId"]) == 32
    if fields["credentialId"] == "stale":
        response.update(status="rejected", reason="stale-preview")
    else:
        if operation == "credentials/import":
            assert getpass.getpass("Simulated protected value: ") == "simulated-hidden-input"
        response.update(requestId=fields["requestId"], credentialId=fields["credentialId"])
elif operation.startswith("pairing/") and operation not in fixture:
    assert fields["parent"] == "issuer" and fields["child"] == "recipient"
    assert len(fields["requestId"]) == 32
    assert fields["expectedRevision"] == fixture["pairing/status"]["revision"]
    response.update(fixture["pairing/status"])
    if operation != "pairing/offer":
        response.update(paired=True, digest="c" * 64)
print(json.dumps(response))
