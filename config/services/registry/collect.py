"""Read three fixed local operations and publish numeric Node Exporter gauges."""

import json
import os
from pathlib import Path
import socket
import sys
import tempfile
import time


def request(path, token, operation, *, transport=False, **fields):
    if len(token) < 32:
        raise ValueError
    payload = {"operation": operation, "token": token, **fields}
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as client:
        client.settimeout(10)
        client.connect(path)
        # The Registry serializes reads behind sync and can exit on a broken
        # reply pipe. Allow the whole sync budget set by the systemd unit.
        if not transport:
            client.settimeout(None)
        client.sendall(json.dumps(payload).encode() + b"\n")
        with client.makefile("rb") as stream:
            line = stream.readline(65537)
    if len(line) > 65536 or not line.endswith(b"\n"):
        raise ValueError
    return json.loads(line)


def count(value):
    if type(value) is not int or not 0 <= value < 2**53:
        raise ValueError
    return value


def flag(value):
    if type(value) is not bool:
        raise ValueError
    return int(value)


def summary(reply, host):
    if not (
        reply["format"] == "arbor-manager/runtime-response"
        and count(reply["version"]) == 1
        and reply["status"] == "accepted"
        and reply["operation"] == "registry/summary"
        and reply["nodeId"] == host
    ):
        raise ValueError
    records = reply["records"]
    gauges = {
        "initialized": flag(reply["initialized"]),
        "self_rooted": flag(reply["selfRooted"]),
        "local_genesis": flag(reply["localGenesis"]),
        "parents": count(reply["parents"]),
        "peers": count(reply["peers"]),
        "records": count(records["total"]),
        "accepted": count(records["accepted"]),
        "quarantined": count(records["quarantined"]),
        "projected": count(reply["projection"]["total"]),
    }
    if (gauges["accepted"] + gauges["quarantined"] > gauges["records"]
            or gauges["projected"] > gauges["accepted"]):
        raise ValueError
    if reply["generation"] is not None:
        gauges["generation"] = count(reply["generation"])
    return gauges


def worker(reply):
    if reply["ok"] is not True or reply["status"] != "ok":
        raise ValueError
    sync = reply["syncWorker"]
    state = {"idle": 2, "ok": 1, "error": 0}[sync["state"]]
    gauges = {"sync_state": state}
    if state != 2:
        stamp = sync["lastSyncAt"]
        if type(stamp) not in (int, float) or not 0 < stamp <= time.time():
            raise ValueError
        gauges["sync_attempt_seconds"] = int(stamp)
    return gauges


def transport(reply):
    def size(key):
        entries = reply[key]
        if not isinstance(entries, list) or not all(type(s) is str and s for s in entries):
            raise ValueError
        return len(entries)

    if reply["ok"] is not True:
        raise ValueError
    return {
        "connections": size("connectedPeers"),
        "bootstrap_peers": size("bootstrapPeers"),
        "listen_addresses": size("listenMultiaddrs"),
        "protocol_epoch": count(reply["protocolEpoch"]),
    }


def sample(config, host):
    try:
        token = Path(config["tokenFile"]).read_text(encoding="ascii").strip()
    except (OSError, ValueError):
        token = ""

    gauges = {}
    started = time.monotonic()
    # Keep the three failure domains separate. Never log the replies or errors.
    for name, read in (
        ("summary", lambda: summary(request(
            config["socket"], token, "registry/summary",
            protocol="arbor-manager/runtime-adapter", version=1, data={"nodeId": host},
        ), host)),
        ("worker", lambda: worker(request(config["socket"], token, "status"))),
        ("transport", lambda: transport(request(config["transportSocket"], token, "status", transport=True))),
    ):
        try:
            gauges.update(read())
            gauges[name + "_success"] = 1
        except (OSError, KeyError, ValueError, TypeError, RecursionError):
            gauges[name + "_success"] = 0
    # Discard a collection spanning the entire freshness window. Never
    # re-date early readings as fresh after a stalled request recovers.
    if time.monotonic() - started >= 180:
        return None
    gauges["sample_seconds"] = int(time.time())
    if (gauges.get("sync_state") == 1
            and gauges["sample_seconds"] - gauges["sync_attempt_seconds"] >= 180):
        gauges["sync_state"] = -1
    return gauges


if __name__ == "__main__":
    config = json.loads(Path(sys.argv[1]).read_text())
    gauges = sample(config, sys.argv[2])
    if gauges is None:
        sys.exit("Registry sampling exceeded the freshness window")
    directory = Path(os.environ["RUNTIME_DIRECTORY"])
    with tempfile.NamedTemporaryFile(mode="w", dir=directory, delete=False) as output:
        for key, value in gauges.items():
            output.write(f"arbor_registry_{key} {value}\n")
        os.fchmod(output.fileno(), 0o644)
    os.replace(output.name, directory / "registry.prom")
