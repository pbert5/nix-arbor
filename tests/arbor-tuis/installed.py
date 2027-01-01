"""PTY acceptance of installed binaries and checkout launcher resolution."""
import contextlib
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import pty
import select
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time

import pyte

BIN = "/run/current-system/sw/bin"
SENSITIVE = (
    b"simulated-hidden-input", b"simulated result marker", b"simulated backend stderr marker",
    b"arbor-test-password", b"sealed-test-inventory-value",
)


@contextlib.contextmanager
def terminal(directory, command, *args):
    pid, master = pty.fork()
    if pid == 0:
        try:
            os.chdir(directory)
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 80, 0, 0))
            env = {
                "TERM": "xterm-256color", "LANG": "C.UTF-8", "PATH": "/nothing",
                "HOME": directory, "XDG_STATE_HOME": f"{directory}/state",
                "ARBOR_REGISTRY_CONFIG": "/nonexistent", "SENTINEL_ENV": "untrusted",
            }
            # Checkout entry points have /usr/bin/env bash shebangs.
            if command.startswith("/nix/store/"):
                env["PATH"] = BIN
            os.execve(command, [command, *args], env)
        finally:
            os._exit(127)
    output = bytearray()
    cursor = 0
    explorer = "explorer" in Path(command).name
    screen = pyte.Screen(80, 30)
    stream = pyte.ByteStream(screen)

    def exchange(expected, keys=None, *, private=False):
        nonlocal cursor
        if keys is not None:
            if private:
                deadline = time.monotonic() + 3
                while termios.tcgetattr(master)[3] & termios.ECHO:
                    assert time.monotonic() < deadline, "Protected PTY input never disabled echo"
                    time.sleep(0.02)
            os.write(master, keys)
        if expected is None:
            return
        deadline = time.monotonic() + 10
        fragment = expected.encode()
        def seen():
            if explorer:
                return any(expected in line for line in screen.display)
            return output.find(fragment, cursor) >= 0

        while not seen():
            if time.monotonic() > deadline:
                # Do not dump raw terminal output into check logs.
                raise AssertionError(f"Missing expected terminal text: {expected!r}")
            if select.select([master], [], [], 0.1)[0]:
                try:
                    chunk = os.read(master, 65536)
                    output.extend(chunk)
                    if explorer:
                        stream.feed(chunk)
                except OSError as error:
                    if error.errno == errno.EIO:
                        raise AssertionError(f"TTY closed before expected text: {expected!r}") from None
                    raise
        if not explorer:
            cursor = output.index(fragment, cursor) + len(fragment)

    try:
        yield exchange
        deadline = time.monotonic() + 8
        while True:
            if select.select([master], [], [], 0.1)[0]:
                try:
                    output.extend(os.read(master, 65536))
                except OSError as error:
                    if error.errno != errno.EIO:
                        raise
            result, status = os.waitpid(pid, os.WNOHANG)
            if result:
                assert os.waitstatus_to_exitcode(status) == 0
                pid = None
                break
            assert time.monotonic() < deadline, "PTY process did not exit"
        assert all(value not in output for value in SENSITIVE), "Sensitive marker in PTY output"
    finally:
        if pid is not None:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
        os.close(master)


def check_policy(helper):
    sudo = "/run/wrappers/bin/sudo"
    identity_request = json.dumps({
        "protocol": "arbor-manager/runtime-adapter", "version": 1,
        "operation": "identity/inspect", "data": {},
    }).encode() + b"\n"
    subprocess.run([sudo, "-k"], check=True)
    base = [sudo, "-u", "arbor-registry"]
    result = subprocess.run([*base, "--", helper], input=identity_request, capture_output=True, check=True)
    assert json.loads(result.stdout)["operation"] == "identity/inspect"
    print("Authorized fixed command succeeded.", flush=True)
    for args, denial in (
        (["--", helper, "--config", "/tmp/fake"], b"not allowed"),
        (["SENTINEL_ENV=injected", "--", helper], b"environment variables"),
    ):
        result = subprocess.run([*base, "-n", *args], input=identity_request, capture_output=True, check=False)
        assert result.returncode and denial in result.stderr
    result = subprocess.run([*base, "-n", "--", helper], input=identity_request, capture_output=True, check=True)
    assert json.loads(result.stdout)["operation"] == "identity/inspect"
    print("Authenticated argument and environment overrides refused.", flush=True)


def main(mode, launchers):
    if mode == "policy-child":
        check_policy(launchers)
        return
    with tempfile.TemporaryDirectory() as directory:
        if mode == "policy":
            with terminal(directory, sys.executable, __file__, "policy-child", launchers) as exchange:
                exchange("[arbor-test] Password:")
                exchange("Authorized fixed command succeeded.", b"arbor-test-password\n", private=True)
                exchange("Authenticated argument and environment overrides refused.")
        elif mode == "viewer":
            with terminal(directory, f"{BIN}/arbor-explorer", "--tab", "nodes") as exchange:
                exchange("Inventory build: fixture-revision")
                for node in ("fourth-node", "isolated", "issuer", "recipient"):
                    exchange(node)
                exchange("configured / unknown")
                exchange("configured / unreachable")
                exchange("configured / observed")
                exchange("configured / stale")
                exchange("a" * 64, b"jj\n")
                exchange("REGISTRY PROJECTION", b"3")
                exchange("relationship-1")
                exchange("c" * 64, b"\n")
                exchange("6 grant deliveries", b"1")
                exchange("DELIVERY PROJECTION", b"6")
                for evidence in ("issuer / aaaaaaaaa…", "unknown / aaaaaaaaa…", "withdrawal unconfirmed / stale",
                                 "activated / stale", "imported / observed", "failed / observed",
                                 "withdrawn / observed", "unknown / observed"):
                    exchange(evidence)
                exchange("Last receipt", b"\n")
                exchange("activated")
                exchange("Withdrawal")
                exchange("Grant ID")
                exchange("a" * 64)
                exchange("Pending rotation")
                exchange("DELIVERY PROJECTION", b"\x1b")
                exchange("Receipt stage", b"jjjjj\n")
                exchange("a" * 64)
                confirmed = Path("/tmp/arbor-tui-confirm-withdrawal")
                confirmed.touch()
                try:
                    exchange("withdrawn / stale", b"r")
                finally:
                    confirmed.unlink()
                exchange(None, b"q")
            with terminal(directory, f"{BIN}/arbor-admin") as exchange:
                exchange("Choose 1-9")
                exchange("[arbor-test] Password:", b"1\n")
                exchange("Authentication denied", b"arbor-test-password\n", private=True)
                exchange(None, b"q\n")
        elif mode == "offline":
            with terminal(directory, f"{BIN}/arbor-explorer", "--tab", "registry") as exchange:
                exchange("Public Registry data unavailable")
                exchange("isolated", b"2")
                exchange(None, b"q")
        elif mode == "incompatible":
            with terminal(directory, f"{BIN}/arbor-admin") as exchange:
                exchange("Choose 1-9")
                exchange("Check adapter and daemon versions", b"9\nlist\n")
                exchange(None, b"q\n")
        elif mode == "operator":
            with terminal(directory, f"{launchers}/admin-registry") as exchange:
                exchange("Choose 1-9")
                exchange("Use an arbor-operators account", b"1\n")
                exchange("[arbor-test] Password:")
                exchange("Simulated protected identity adapter reached", b"arbor-test-password\n", private=True)
                exchange("No local genesis")
                exchange("Initialized identity: issuer", b"2\nissuer\nsynthetic\nAPPLY\n")
                public_request = Path(directory) / "request.json"
                public_approval = Path(directory) / "approval.json"
                exchange("Transfer the public request", f"3\njoining\nx86_64-linux\nissuer\n{public_request}\nAPPLY\n".encode())
                artifact = json.loads(public_request.read_text())
                fingerprint = hashlib.sha256(json.dumps(artifact, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
                exchange("Transfer the public approval",
                         f"4\n{public_request}\nissuer\n{fingerprint}\n{public_approval}\nAPPLY\n".encode())
                exchange("Registry accepted enrollment for joining", f"5\n{public_approval}\nAPPLY\n".encode())
                Path("/tmp/arbor-tui-empty-capabilities").touch()
                exchange("Installed runtime does not support", b"9\nlist\n")
                exchange("Cancelled.", b"8\nstatus\n:cancel\n")
                for action in ("status", "offer", "accept", "confirm"):
                    keys = f"8\n{action}\nissuer\nrecipient\n"
                    if action in ("offer", "accept"):
                        keys += "APPLY\n"
                    expected = "Pairing is active" if action != "status" else "Pairing remains pending"
                    exchange(expected, keys.encode())
                exchange("pending rotation yes", b"9\nlist\n")
                exchange("Withdrawal: unconfirmed", b"9\ninspect\nsynthetic-key\n")
                exchange("Last receipt: activated")
                exchange("Cancelled.", b"9\ngenerate\nsynthetic-key\nno\n")
                for action, fields in (
                    ("generate", ""), ("grant", "recipient\ndemo\n2099-01-01T00:00:00Z\n"),
                    ("revoke", "g-1\n"), ("rotate", ""), ("retry", "g-1\n"),
                ):
                    keys = f"9\n{action}\nsynthetic-key\n{fields}"
                    exchange("Type APPLY", keys.encode())
                    exchange(f"Registry accepted {action}", b"APPLY\n")
                exchange("Preview changed", b"9\nrotate\nstale\nAPPLY\n")
                exchange("Simulated protected value", b"9\nimport\nsynthetic-key\nAPPLY\n")
                exchange("Registry accepted import", b"simulated-hidden-input\n", private=True)
                exchange("Verified session override", b"6\nissuer\nstandby\nissuer\nAPPLY\n")
                exchange(None, b"q\n")
            contents = (Path(directory) / "state/arbor/session-overrides.json").read_bytes()
            assert b'"state": "standby"' in contents and all(value not in contents for value in SENSITIVE)
            with terminal(directory, f"{launchers}/explorer", "--tab", "nodes") as exchange:
                exchange("fourth-node")
                exchange(None, b"q")
            with terminal(directory, f"{BIN}/arbor-explorer-demo") as exchange:
                exchange("FICTIONAL DATA")
                exchange(None, b"q")
            with terminal(directory, f"{BIN}/arbor-admin-demo") as exchange:
                exchange("ISOLATED DEMO")
                exchange(None, b"q\n")
            for flag in ("--runtime-executable", "--config", "--demo"):
                result = subprocess.run([f"{BIN}/arbor-admin", flag, "/untrusted"],
                                        cwd=directory, capture_output=True, check=False)
                assert result.returncode != 0
            assert "state" in os.listdir(directory)


if __name__ == "__main__":
    main(*sys.argv[1:])
