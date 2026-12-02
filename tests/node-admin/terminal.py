"""Drive the installed CLI in the guest. Keep private input and terminal captures in memory."""
from contextlib import contextmanager
import fcntl
import grp
import pwd
import re
import hashlib
import json
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import termios
import time

import pyte

PRIVATE = Path("/run/node-admin-test")
PROFILE = Path("/etc/arbor-manager/node-admin.json")


@contextmanager
def terminal():
    master, slave = pty.openpty()
    fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 42, 130, 0, 0))
    operator = pwd.getpwnam("node-operator")
    process = subprocess.Popen(["/run/current-system/sw/bin/arbor-manager", "tui"], stdin=slave,
                               stdout=slave, stderr=slave, user=operator.pw_uid, group=operator.pw_gid,
                               extra_groups=[grp.getgrnam("arbor-node-openbao").gr_gid],
                               env={"TERM": "xterm-256color", "HOME": operator.pw_dir})
    os.close(slave)
    screen = pyte.Screen(130, 42)
    stream = pyte.ByteStream(screen)
    output = bytearray()

    def show(*expected, keys=None):
        if keys is not None:
            os.write(master, keys.encode())
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline:
            if select.select([master], [], [], 0.1)[0]:
                chunk = os.read(master, 65536)
                stream.feed(chunk)
                output.extend(chunk)
            display = "\n".join(screen.display)
            if all(value in display for value in expected):
                return
        # Only public screen labels may be logged on failure.
        observed = re.findall(r"^(Status|Application applied version|Provider retrieved version|Provider materialized version|Committed version)\s+(ok|denied|unknown|stale|expired|unavailable|[0-9]+)\b", display, re.MULTILINE)
        raise AssertionError(f"missing screen markers: {expected!r}, public outcomes: {observed!r}")

    try:
        show("Arbor Manager | Overview", "Node node-admin-vm")
        yield show
        os.write(master, b"q")
        assert process.wait(timeout=8) == 0
    finally:
        if process.poll() is None:
            process.kill()
            process.wait()
        os.close(master)
        for name in ["first", "second", "operator", "reader"]:
            private = (PRIVATE / name).read_bytes()
            assert private not in output and hashlib.sha256(private).hexdigest().encode() not in output


def action(show, name, *labels):
    show("Action palette", name, keys=":" + name + "\n")
    show(*labels, keys="\n")


def login(show, principal):
    action(show, "bao.login", "Operator token", "[masked]")
    show("Review Start scoped token session", keys=(PRIVATE / principal).read_text() + "\n")
    show("Authenticated", "Status  ok", keys="\n")
    show("Action palette", keys="\n")


def evidence(show, provider_version, consumer_version):
    action(show, "bao.delivery.status", "Binding ID")
    show("Review Consumer delivery evidence", keys="demo\n")
    show("Status  ok", f"Provider retrieved version  {provider_version}",
         f"Application applied version  {consumer_version}", keys="\n")
    show("Action palette", keys="\n")


def rotated(version):
    check = os.environ["NODE_ADMIN_FIXTURE_CHECK"]
    deadline = time.monotonic() + 25
    while time.monotonic() < deadline:
        if subprocess.run([check, str(version)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
            return
        time.sleep(0.3)
    raise AssertionError(f"application transaction did not verify KV version {version}")


def exercise():
    with terminal() as show:
        login(show, "reader")
        action(show, "bao.kv.write", "Binding ID")
        show("Status  denied", keys="demo\n")
        rotated(1)
        show("Action palette", keys="\n")
    with terminal() as show:
        login(show, "operator")
        action(show, "bao.kv.write", "Binding ID")
        show("New value", "[masked]", keys="demo\n")
        show("Review Rotate bound credential", "Committed version  1", keys=(PRIVATE / "second").read_text() + "\n")
        show("Status  ok", "Committed version  2", keys="\n")
        rotated(2)
        show("Action palette", keys="\n")
        evidence(show, 2, 2)
        # Withhold only the application evidence. The provider remains independently visible.
        receipt = Path("/run/example-api/receipt.json")
        receipt.rename(receipt.with_suffix(".withheld"))
        try:
            evidence(show, 2, "unknown")
        finally:
            receipt.with_suffix(".withheld").rename(receipt)
        action(show, "bao.kv.restore", "Binding ID")
        show("Source version", keys="demo\n")
        show("Review Restore complete prior KV version", keys="1\n")
        show("Type target to confirm", keys="\n")
        show("Status  ok", "Committed version  3", keys="demo\n")
        rotated(3)
        show("Action palette", keys="\n")
        evidence(show, 3, 3)
        action(show, "bao.kv.write", "Binding ID")
        show("New value", keys="demo\n")
        show("Review Rotate bound credential", "Committed version  3", keys=(PRIVATE / "second").read_text() + "\n")
        subprocess.run([os.environ["NODE_ADMIN_DISCONNECTED_WRITER"]], check=True)
        rotated(4)
        show("Status  stale", keys="\n")
        rotated(4)
        show("Action palette", keys="\n")
        evidence(show, 4, 4)
        # Losing current custody evidence between review and submit invalidates the form.
        action(show, "bao.kv.write", "Binding ID")
        show("New value", keys="demo\n")
        show("Review Rotate bound credential", keys=(PRIVATE / "second").read_text() + "\n")
        custody = Path("/var/lib/arbor-node-custody/retirement.json")
        custody.rename(custody.with_suffix(".withheld"))
        try:
            subprocess.run(["systemctl", "start", "arbor-node-authority"], check=True)
            assert not Path("/run/arbor-node-admin/authority.json").exists()
            show("Status  stale", keys="\n")
        finally:
            custody.with_suffix(".withheld").rename(custody)
            subprocess.run(["systemctl", "start", "arbor-node-authority"], check=True)
        rotated(4)
        show("Action palette", keys="\n")
    saved = PROFILE.read_bytes()
    try:
        profile = json.loads(saved)
        profile["bindings"] = []
        PROFILE.write_text(json.dumps(profile))
        with terminal() as show:
            show("Unknown - no public mapping configured")
    finally:
        PROFILE.write_bytes(saved)


if __name__ == "__main__":
    exercise()
