"""One private Unix socket connection per authenticated web request.

The service account and socket permissions authenticate the web process. Never
put private imports in JSON, argv, the environment, diagnostics or receipts.
"""

import json
import os
from pathlib import Path
import socket
import sys

from arbor_registry_runtime import daemon, delivery
from arbor_registry_runtime.bao_local import require
from arbor_registry_runtime.manager_adapter import MAX_BYTES, validate_request

MAX_RESPONSE = 1024 * 1024
OPERATOR = "/run/arbor-delivery/operator.sock"
CONFIG = Path(os.getenv("ARBOR_REGISTRY_CONFIG", "/etc/arbor-registry/config.json"))


def exchange(path, request, body=b""):
    frame = json.dumps(request, allow_nan=False, separators=(",", ":")).encode() + b"\n"
    require(len(frame) <= MAX_BYTES + 1024)
    with socket.socket(socket.AF_UNIX) as conn:
        conn.settimeout(120)
        conn.connect(str(path))
        conn.sendall(frame + body)
        conn.shutdown(socket.SHUT_WR)
        with conn.makefile("rb") as stream:
            raw = stream.readline(MAX_RESPONSE + 1)
    require(len(raw) <= MAX_RESPONSE and raw.endswith(b"\n"))
    response = json.loads(raw)
    require(isinstance(response, dict))
    return response


# The operator socket can return only public Manager metadata. Project fields
# here as well, so a mismatched helper cannot echo a submitted import.
DELIVERY_FIELDS = set("""
    operation status credentialId issuerId issuerFingerprint recipientId
    recipientFingerprint sourceVersion rotationPending grantId grantRevision
    slot scope expiry receiptStage withdrawalStatus revision requestId nodeId
    publicFingerprint generation observation connection kind digest from to
""".split())


def delivery_result(result):
    safe = {k: v for k, v in result.items() if k in DELIVERY_FIELDS and type(v) in (str, bool, int)}
    for key in ("credentials", "nodes", "relationships", "deliveries"):
        if key in result:
            safe[key] = [delivery_result(item) for item in result[key]]
    if "operations" in result:
        from arbor_registry_runtime.manager_adapter import OPERATIONS
        safe["operations"] = sorted(OPERATIONS.intersection(result["operations"]))
    return safe


def operator(op, data, body, actor=None):
    request = dict(protocol="arbor-manager/runtime-adapter", version=1, operation=op, data=data)
    validate_request(request)
    require(bool(body) == (op == "credentials/import"))
    if body:
        require(len(body) <= MAX_BYTES and all(c >= 32 and c != 127 for c in body))
        body.decode("utf-8")
    if op in delivery.ACTIONS:
        request["adminActor"] = actor
    result = exchange(OPERATOR, request, body)
    require(result.get("operation") == op and result.get("format") == "arbor-manager/runtime-response"
            and result.get("version") == 1)
    if result.get("status") != "accepted":
        reason = result.get("reason")
        if reason in ("stale-preview", "replayed", "permission-denied"):
            return dict(ok=False, error=reason)
        return dict(ok=False, error="unconfirmed" if op in delivery.ACTIONS else "rejected")
    result = delivery_result(result)
    if "requestId" in data:
        require(result["requestId"] == data["requestId"] and result["credentialId"] == data["credentialId"])
    return dict(ok=True, result=result)


def dispatch(request, body):
    require(isinstance(request, dict) and request.keys() == {"operation", "actor", "data"})
    op, data = request["operation"], request["data"]
    require(request["actor"] in ("ash", "akadmin") and isinstance(op, str) and isinstance(data, dict))
    if op in delivery.OPS:
        return operator(op, data, body, request["actor"])
    require(not body)
    if op == "preview" and data.get("operation") in delivery.ACTIONS:
        require(data.keys() == {"operation", "data"} and "action" not in data["data"])
        result = operator("credentials/inspect", dict(data["data"], action=data["operation"]), b"")
        if result["ok"]:
            result["result"]["nodeId"] = result["result"]["issuerId"]
        return result
    config = daemon._config(CONFIG)
    response = exchange(config.get("socket", "/run/arbor-registry/registry.sock"), dict(
        operation="admin/v1", token=daemon._token(Path(config["tokenFile"])), request=request))
    if response.get("ok") is True and isinstance(response.get("result"), dict):
        return {"ok": True, "result": response["result"]}
    error = response.get("error")
    if error in ("stale-preview", "replayed", "rejected", "unconfirmed"):
        return {"ok": False, "error": error}
    return {"ok": False, "error": "unconfirmed" if "expectedRevision" in data else "unavailable"}


def run(stream, output):
    write = False
    try:
        raw = stream.readline(MAX_BYTES + 2)
        require(len(raw) <= MAX_BYTES + 1 and raw.endswith(b"\n"))
        request = json.loads(raw)
        body = stream.read(MAX_BYTES + 1)
        data = request.get("data")
        write = isinstance(data, dict) and "expectedRevision" in data and "requestId" in data
        result = dispatch(request, body)
        if write and result.get("error") == "unconfirmed":
            result["requestId"] = data["requestId"]
        response = json.dumps(result, allow_nan=False, separators=(",", ":")).encode()
        require(len(response) < MAX_RESPONSE)
    except Exception as exc:
        if write:
            rid = data["requestId"]
            response = json.dumps(dict(ok=False, error="unconfirmed",
                                       requestId=rid if isinstance(rid, str) and len(rid) <= 64 else None)).encode()
        else:
            response = json.dumps(dict(ok=False, error="unavailable" if isinstance(exc, OSError)
                                       else "rejected")).encode()
    output.write(response + b"\n")


if __name__ == "__main__":
    run(sys.stdin.buffer, sys.stdout.buffer)
