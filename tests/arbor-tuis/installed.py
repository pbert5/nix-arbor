"""PTY acceptance of installed binaries and checkout launcher resolution."""
import contextlib
import errno
import fcntl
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
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 118, 0, 0))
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
    screen = pyte.Screen(118, 30)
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


def main(mode, launchers):
    with tempfile.TemporaryDirectory() as directory:
        if mode == "viewer":
            with terminal(directory, f"{BIN}/arbor-explorer", "--tab", "nodes") as exchange:
                exchange("Inventory build: fixture-revision")
                exchange("isolated")
                exchange("REGISTRY PROJECTION", b"3")
                exchange("relationship-1")
                exchange("DELIVERY PROJECTION", b"6")
                exchange("activated")
                exchange("Pending rotation", b"\n")
                exchange(None, b"q")
            with terminal(directory, f"{BIN}/arbor-admin") as exchange:
                exchange("Choose 1-9")
                exchange("password", b"1\n")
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
                exchange("password", b"1\n")
                exchange("No local genesis", b"arbor-test-password\n", private=True)
                exchange("Cancelled.", b"8\nstatus\n:cancel\n")
                for action in ("status", "offer", "accept", "confirm"):
                    keys = f"8\n{action}\nissuer\nrecipient\n"
                    if action in ("offer", "accept"):
                        keys += "APPLY\n"
                    expected = "Pairing is active" if action in ("accept", "confirm") else "Pairing remains pending"
                    exchange(expected, keys.encode())
                exchange("pending rotation yes", b"9\nlist\n")
                exchange("Receipt stage: activated", b"9\ninspect\nsynthetic-key\n")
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
