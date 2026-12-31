"""Serve synthetic Registry sockets. Exercise the complete textfile writer."""

import json
import os
from pathlib import Path
from socketserver import StreamRequestHandler, UnixStreamServer
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import time


token = "fixture-secret-" * 4
requests = []
delay = 0
summary = {
    "format": "arbor-manager/runtime-response", "version": 1, "status": "accepted",
    "operation": "registry/summary", "nodeId": "fixture", "publicFingerprint": "sensitive",
    "generation": 3, "initialized": True, "localGenesis": True, "selfRooted": False,
    "peers": 4, "parents": 1, "projection": {"total": 9},
    "records": {"accepted": 12, "quarantined": 1, "total": 13},
}
worker = {
    "ok": True, "status": "ok",
    "syncWorker": {"state": "error", "lastSyncAt": time.time(), "lastError": token},
}
transport = {
    "ok": True, "peerId": token, "listenMultiaddrs": ["sensitive"],
    "connectedPeers": ["private1", "private2"], "bootstrapPeers": [], "protocolEpoch": 1,
}


class Fixture(StreamRequestHandler):
    def handle(self):
        request = json.loads(self.rfile.readline())
        assert request.pop("token") == token
        requests.append(request)
        if self.server is peer:
            response = transport
        else:
            response = summary if request["operation"] == "registry/summary" else worker
            if response is summary:
                time.sleep(delay)
        self.wfile.write(json.dumps(response).encode() + b"\n")


def sample():
    requests.clear()
    run = subprocess.run(
        [sys.executable, "-I", sys.argv[1], "config", "fixture"],
        cwd=directory, capture_output=True, check=True, timeout=25,
        env=dict(os.environ, RUNTIME_DIRECTORY=directory),
    )
    assert not run.stdout and not run.stderr
    output = Path(directory, "registry.prom").read_text()
    assert token not in output and "sensitive" not in output and "private" not in output
    gauges = {k.removeprefix("arbor_registry_"): int(v) for k, v in
              (line.split() for line in output.splitlines())}
    assert abs(gauges.pop("sample_seconds") - time.time()) < 10
    return gauges


with TemporaryDirectory() as directory, UnixStreamServer(
    directory + "/registry", Fixture
) as registry, UnixStreamServer(directory + "/peer", Fixture) as peer:
    for server in registry, peer:
        Thread(target=server.serve_forever, daemon=True).start()
    Path(directory, "config").write_text(json.dumps({
        "socket": "registry", "transportSocket": "peer", "tokenFile": "token",
    }))
    Path(directory, "token").write_text(token)
    assert sample() == {
        "summary_success": 1, "worker_success": 1, "transport_success": 1,
        "generation": 3, "initialized": 1, "local_genesis": 1, "self_rooted": 0,
        "accepted": 12, "quarantined": 1, "records": 13, "projected": 9,
        "peers": 4, "parents": 1, "connections": 2, "bootstrap_peers": 0,
        "listen_addresses": 1, "protocol_epoch": 1, "sync_state": 0,
        "sync_attempt_seconds": int(worker["syncWorker"]["lastSyncAt"]),
    }
    assert requests == [
        {"operation": "registry/summary", "protocol": "arbor-manager/runtime-adapter",
         "version": 1, "data": {"nodeId": "fixture"}},
        {"operation": "status"}, {"operation": "status"},
    ]
    summary.update(initialized=False, generation=None)
    worker["syncWorker"] = {"state": "idle"}
    transport["connectedPeers"] = []
    data = sample()
    assert data["initialized"] == data["connections"] == 0 and "generation" not in data
    assert data["sync_state"] == 2 and "sync_attempt_seconds" not in data

    # A legitimate sync may hold the daemon lock longer than ten seconds.
    delay = 11
    before = int(time.time())
    worker["syncWorker"] = {"state": "ok", "lastSyncAt": before - 300}
    data = sample()
    assert data["summary_success"] == data["worker_success"] == 1
    assert data["sync_state"] == -1 and data["sync_attempt_seconds"] == before - 300
    delay = 0
    worker["syncWorker"]["lastSyncAt"] = time.time()
    assert sample()["sync_state"] == 1

    for bad in (False, -1, "sensitive", 2**53):
        summary["peers"] = bad
        data = sample()
        assert data["summary_success"] == 0 and "accepted" not in data
        assert data["worker_success"] == data["transport_success"] == 1

    failed = {"summary_success": 0, "worker_success": 0, "transport_success": 0}
    summary.update(peers=0, nodeId="another")
    worker["syncWorker"] = {"state": "ok", "lastSyncAt": float("nan")}
    transport["connectedPeers"] = "invalid"
    assert sample() == failed
    Path(directory, "token").unlink()
    assert sample() == failed and requests == []
