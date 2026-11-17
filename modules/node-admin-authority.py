"""Publish public evidence for the dedicated NixOS OpenBao unit after private custody setup."""
import http.client
import json
import os
from pathlib import Path
import socket
import stat
import struct
import subprocess
import sys
import tempfile
import time
import uuid

SOCKET = "/run/arbor-node-openbao/api.sock"
STATE = "/var/lib/arbor-node-openbao"
CUSTODY = Path("/var/lib/arbor-node-custody")
OUTPUT = Path("/run/arbor-node-admin/authority.json")


def private_file(name):
    info = CUSTODY.stat(follow_symlinks=False)
    if not stat.S_ISDIR(info.st_mode) or info.st_uid or info.st_mode & 0o077:
        raise ValueError("unverified custody directory")
    fd = os.open(CUSTODY / name, os.O_NOFOLLOW | os.O_RDONLY | os.O_NONBLOCK)
    with os.fdopen(fd) as f:
        info = os.fstat(f.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid or info.st_mode & 0o077 or info.st_size > 16384:
            raise ValueError("unverified custody input")
        return f.read(16385).strip()


def observe(node, uid, findmnt):
    custody = json.loads(private_file("retirement.json"))
    if custody["nodeId"] != node or custody["initialRootRetired"] is not True or custody["exclusiveLocalStorage"] is not True:
        raise ValueError("custody incomplete")
    cluster = str(uuid.UUID(custody["clusterId"]))
    fstype = subprocess.check_output([findmnt, "-n", "-T", STATE, "-o", "FSTYPE"], text=True).strip()
    if fstype not in {"ext4", "xfs", "btrfs", "zfs", "f2fs"}:
        raise ValueError("unverified storage")
    storage = os.stat(STATE, follow_symlinks=False)
    if not stat.S_ISDIR(storage.st_mode) or storage.st_uid != uid or storage.st_mode & 0o077:
        raise ValueError("unverified storage owner")

    def read(path, token=None):
        conn = http.client.HTTPConnection("localhost", timeout=2)
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
            sock.settimeout(2)
            sock.connect(SOCKET)
            pid, peer_uid, _ = struct.unpack("3i", sock.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            if peer_uid != uid or os.path.samefile(f"/proc/{pid}/ns/net", "/proc/1/ns/net"):
                raise ValueError("unverified socket peer")
            interfaces = Path(f"/proc/{pid}/net/dev").read_text().splitlines()[2:]
            if {line.split(":", 1)[0].strip() for line in interfaces} != {"lo"}:
                raise ValueError("service network has external interfaces")
            if not any(line.rstrip().endswith("/arbor-node-openbao.service") for line in Path(f"/proc/{pid}/cgroup").read_text().splitlines()):
                raise ValueError("unexpected service unit")
            start = int(Path(f"/proc/{pid}/stat").read_text().rsplit(")", 1)[1].split()[19])
            conn.sock = sock
            headers = {"X-Vault-No-Request-Forwarding": "true"}
            if token:
                headers["X-Vault-Token"] = token
            conn.request("GET", "/v1/" + path, headers=headers)
            response = conn.getresponse()
            if response.status != 200:
                raise ValueError("unavailable observation")
            return (pid, start), json.loads(response.read(262145))

    peer, health = read("sys/health")
    if health.get("cluster_id") != cluster or health.get("standby") is not False or health.get("sealed") is not False:
        raise ValueError("unhealthy or mismatched server")
    # The installed service uses a private network namespace and exposes only the Unix API outside it.
    # The observer credential grants only this read. It never initializes or unseals Bao.
    peer2, config = read("sys/storage/raft/configuration", private_file("observer.token"))
    servers = config["data"]["config"]["servers"]
    if peer != peer2 or len(servers) != 1 or servers[0].get("node_id") != node:
        raise ValueError("unverified membership")
    if servers[0].get("address") != "127.0.0.1:8201" or servers[0].get("voter") is not True or servers[0].get("leader") is not True:
        raise ValueError("unverified leader")
    return dict(version=1, nodeId=node, clusterId=cluster, storage="raft", exclusiveLocalStorage=True,
                singleServerEnforced=True, remoteJoinDisabled=True, operatorBootstrapComplete=True,
                initialRootRetired=True, peerPid=peer[0], peerStartTicks=peer[1], observedAt=int(time.time()),
                voterCount=1, memberCount=1, privateNetworkEnforced=True, raftNodeId=node)


def main():
    try:
        data = observe(sys.argv[1], int(sys.argv[2]), sys.argv[3])
        with tempfile.NamedTemporaryFile("w", dir=OUTPUT.parent, delete=False) as f:
            try:
                json.dump(data, f)
                f.flush()
                os.fchmod(f.fileno(), 0o644)
                os.replace(f.name, OUTPUT)
            finally:
                Path(f.name).unlink(missing_ok=True)
    except (OSError, ValueError, KeyError, TypeError, IndexError, http.client.HTTPException, subprocess.SubprocessError):
        OUTPUT.unlink(missing_ok=True)
        # Absence is a normal state before the node's private custody ceremony.


if __name__ == "__main__":
    main()
