"""Publish public evidence for the dedicated NixOS OpenBao unit after private custody setup."""
from contextlib import contextmanager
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
PREREQUISITE = OUTPUT.with_name("custody-authority.json")
ERRORS = (OSError, ValueError, KeyError, TypeError, IndexError, http.client.HTTPException, subprocess.SubprocessError)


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


class Node:
    def __init__(self, node, uid, findmnt, binary, config, systemctl):
        self.node, self.uid = node, int(uid)
        self.binary, self.config, self.systemctl = binary, config, systemctl
        storage = os.stat(STATE, follow_symlinks=False)
        self.storage_id = f"{storage.st_dev}:{storage.st_ino}"
        declaration = json.loads(private_file("storage.json"))
        if (declaration.get("nodeId") != node or declaration.get("storageId") != self.storage_id
                or declaration.get("exclusiveLocalStorage") is not True):
            raise ValueError("exclusive storage has not been commissioned")
        fstype = subprocess.check_output([findmnt, "-n", "-T", STATE, "-o", "FSTYPE"], text=True).strip()
        if fstype not in {"ext4", "xfs", "btrfs", "zfs", "f2fs"}:
            raise ValueError("unverified storage")
        if not stat.S_ISDIR(storage.st_mode) or storage.st_uid != self.uid or storage.st_mode & 0o077:
            raise ValueError("unverified storage owner")

    @contextmanager
    def connect(self, expected=None):
        with socket.socket(socket.AF_UNIX) as sock:
            sock.settimeout(2)
            sock.connect(SOCKET)
            pid, uid, _ = struct.unpack("3i", sock.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, 12))
            proc = Path(f"/proc/{pid}")
            ticks = int((proc / "stat").read_text().rsplit(")", 1)[1].split()[19])
            peer = (pid, ticks)
            if uid != self.uid or (expected is not None and expected != peer):
                raise ValueError("unexpected server process")
            main_pid = subprocess.check_output([self.systemctl, "show", "-p", "MainPID", "--value",
                                                "arbor-node-openbao.service"], text=True)
            if pid != int(main_pid) or not os.path.samefile(proc / "exe", self.binary):
                raise ValueError("unexpected service executable")
            cmdline = (proc / "cmdline").read_bytes().split(b"\0")
            if cmdline != [os.fsencode(self.binary), b"server", b"-config", os.fsencode(self.config), b""]:
                raise ValueError("unexpected server configuration")
            if not os.path.samefile(proc / "root" / STATE.lstrip("/"), STATE):
                raise ValueError("server sees different storage")
            if os.path.samefile(proc / "ns/net", "/proc/1/ns/net"):
                raise ValueError("unverified service network")
            interfaces = (proc / "net/dev").read_text().splitlines()[2:]
            if {line.split(":", 1)[0].strip() for line in interfaces} != {"lo"}:
                raise ValueError("service network has external interfaces")
            yield sock, peer

    def read(self, path, peer, token=None):
        with self.connect(peer) as (sock, _):
            conn = http.client.HTTPConnection("localhost")
            conn.auto_open = False
            conn.sock = sock
            headers = {"X-Vault-No-Request-Forwarding": "true"}
            if token:
                headers["X-Vault-Token"] = token
            conn.request("GET", "/v1/" + path, headers=headers)
            response = conn.getresponse()
            if response.status != 200:
                raise ValueError("unavailable observation")
            contents = response.read(262145)
            if len(contents) > 262144:
                raise ValueError("oversized observation")
            return json.loads(contents)

    def readiness(self, peer):
        receipt = json.loads(private_file("retirement.json"))
        if (receipt.get("nodeId") != self.node or receipt.get("storageId") != self.storage_id
                or receipt.get("initialRootRetired") is not True or receipt.get("operatorBootstrapComplete") is not True):
            raise ValueError("custody incomplete")
        cluster = str(uuid.UUID(receipt["clusterId"]))
        health = self.read("sys/health", peer)
        if health.get("cluster_id") != cluster or health.get("standby") is not False or health.get("sealed") is not False:
            raise ValueError("unhealthy or mismatched server")
        config = self.read("sys/storage/raft/configuration", peer, private_file("observer.token"))
        servers = config["data"]["config"]["servers"]
        if len(servers) != 1 or servers[0].get("node_id") != self.node:
            raise ValueError("unverified membership")
        leader = servers[0]
        if leader.get("address") != "127.0.0.1:8201" or leader.get("voter") is not True or leader.get("leader") is not True:
            raise ValueError("unverified leader")
        return dict(clusterId=cluster, storage="raft", operatorBootstrapComplete=True, initialRootRetired=True,
                    voterCount=1, memberCount=1, raftNodeId=self.node)


def publish(path, data):
    with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as f:
        try:
            json.dump(data, f)
            f.flush()
            os.fchmod(f.fileno(), 0o644)
            os.replace(f.name, path)
        finally:
            Path(f.name).unlink(missing_ok=True)


def main():
    try:
        node = Node(*sys.argv[1:])
        with node.connect() as (_, peer):
            evidence = dict(version=1, nodeId=node.node, storageId=node.storage_id, exclusiveLocalStorage=True,
                            singleServerEnforced=True, remoteJoinDisabled=True, privateNetworkEnforced=True,
                            peerPid=peer[0], peerStartTicks=peer[1], observedAt=int(time.time()))
        publish(PREREQUISITE, evidence)
    except ERRORS:
        PREREQUISITE.unlink(missing_ok=True)
        OUTPUT.unlink(missing_ok=True)
        return
    try:
        publish(OUTPUT, {**evidence, **node.readiness(peer)})
    except ERRORS:
        OUTPUT.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
