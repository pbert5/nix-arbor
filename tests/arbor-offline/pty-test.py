"""Run inside a disposable integration guest as the Arbor operator."""
import contextlib
import errno
import fcntl
import json
import os
from pathlib import Path
import pty
import re
import secrets
import select
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import termios
import time

import pyte

BIN = "/run/current-system/sw/bin"
PASSWORD = Path("/run/test-operator").read_bytes().strip() if os.getenv("USER") == "operator" else os.urandom(32)
IMPORTED = "synthetic-import"
CREDENTIAL = "synthetic"
ALPHA = "192.168.1.1"
BETA = "192.168.1.2"
BRIDGE_PORT = 4011
DOMAIN = b"test"
HEX = rb"[0-9a-f]{64}"
CODE = rb"[0-9]{1,16}(?:-[a-zA-Z]{1,32}){4}"
PASSWORD_PROMPT = rb"(?:\[arbor-test\] Password:|(?:\[sudo\] )?password for operator:)"
MENU = b"Choose 1-9, or q to quit"


class StepError(Exception):
    pass


def require(condition, step):
    if not condition:
        raise StepError(step)


class Terminal:
    def __init__(self, master, explorer):
        self.master = master
        self.output = bytearray()
        self.cursor = 0
        self.private_values = [PASSWORD]
        self.screen = pyte.Screen(96, 30) if explorer else None
        self.stream = pyte.ByteStream(self.screen) if explorer else None

    def read(self, interval):
        if select.select([self.master], [], [], interval)[0]:
            try:
                data = os.read(self.master, 65536)
            except OSError as error:
                if error.errno == errno.EIO:
                    return False
                raise
            if not data:
                return False
            self.output.extend(data)
            require(len(self.output) <= 131072, "terminal output limit")
            if self.stream:
                self.stream.feed(data)
        return True

    def expect(self, pattern, step, timeout=35):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            found = re.search(pattern, self.output[self.cursor:])
            if found:
                self.cursor += found.end()
                return found
            require(self.read(0.1), step)
        if step == "pair offer code" and b"Pairing code:" not in self.output:
            raise StepError("offer prompt absent")
        raise StepError(step)

    def text(self, text, step):
        return self.expect(re.escape(text), step)

    def screen_has(self, *fragments, timeout=15):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            screen = "\n".join(self.screen.display)
            if all(fragment in screen for fragment in fragments):
                return
            require(self.read(0.1), "Explorer screen")
        raise StepError("Explorer screen " + str(len(fragments)) + " missing " + str([i for i, f in enumerate(fragments) if f not in screen]))

    def send(self, data, *, private=False):
        if private:
            deadline = time.monotonic() + 4
            while termios.tcgetattr(self.master)[3] & termios.ECHO:
                require(time.monotonic() < deadline, "private input did not disable echo")
                time.sleep(0.02)
            self.private_values.append(data.rstrip(b"\n"))
        os.write(self.master, data)

    def auth(self):
        self.expect(PASSWORD_PROMPT, "sudo password prompt")
        self.send(PASSWORD + b"\n", private=True)


@contextlib.contextmanager
def terminal(directory, program, *args):
    pid, master = pty.fork()
    if pid == 0:
        try:
            os.chdir(directory)
            fcntl.ioctl(0, termios.TIOCSWINSZ, struct.pack("HHHH", 30, 96, 0, 0))
            command = f"{BIN}/{program}"
            os.execve(command, [command, *args], {
                "TERM": "xterm-256color", "LANG": "C.UTF-8", "PATH": "/unavailable",
                "HOME": directory, "XDG_STATE_HOME": directory + "/state",
            })
        finally:
            os._exit(127)
    tty = Terminal(master, program == "arbor-explorer")
    try:
        yield tty
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            tty.read(0.1)
            done, status = os.waitpid(pid, os.WNOHANG)
            if done:
                pid = None
                # The child may close after emitting diagnostics. Scan the tail too.
                while select.select([master], [], [], 0)[0] and tty.read(0):
                    pass
                require(os.waitstatus_to_exitcode(status) == 0, "terminal exited unsuccessfully")
                break
        require(pid is None, "terminal did not close")
        for value in tty.private_values:
            require(value and value not in tty.output, "private terminal input appeared in output")
            for file in Path(directory).rglob("*"):
                if file.is_file():
                    require(value not in file.read_bytes(), "private input appeared in UI state")
    finally:
        if pid is not None:
            try:
                os.killpg(pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            os.waitpid(pid, 0)
        os.close(master)


def admin(tty):
    tty.text(MENU, "installed Admin ready")


def inspected_identity(tty, node):
    tty.send(b"1\n")
    tty.auth()
    tty.text(f"Initialized identity: {node}".encode(), "local identity")
    return tty.expect(rb"Public key SHA-256: (" + HEX + rb")", "local fingerprint").group(1).decode()


def send_code(code):
    require(re.fullmatch(CODE, code), "pairing code format")
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        try:
            with socket.create_connection((BETA, BRIDGE_PORT), timeout=1, source_address=(ALPHA, 0)) as channel:
                channel.sendall(code)
            return
        except OSError:
            time.sleep(0.1)
    raise StepError("disposable pairing bridge unavailable")


def receive_code():
    with socket.socket() as listener:
        listener.bind((BETA, BRIDGE_PORT))
        listener.listen(1)
        listener.settimeout(45)
        channel, address = listener.accept()
        with channel:
            require(address[0] == ALPHA, "disposable pairing bridge peer")
            channel.settimeout(3)
            with channel.makefile("rb") as stream:
                code = stream.read(160)
    require(re.fullmatch(CODE, code), "pairing code format")
    return code


def pair(tty, action, fingerprints, code=None):
    tty.send(b"8\n" + action.encode() + b"\nalpha\nbeta\n")
    if action == "confirm":
        tty.auth()
    else:
        # Identity inspection in the same TTY already established the sudo timestamp.
        tty.text(b"Type APPLY", "pairing preview")
        tty.send(b"APPLY\n")
    if action == "offer":
        phrase = tty.expect(rb"Pairing code: (" + CODE + rb")\r*\n", "pair offer code", timeout=50).group(1)
        send_code(phrase)
        # This one helper deliberately presents the single-use code. Retain no copy in the transcript.
        tty.output[:] = tty.output.replace(phrase, b"[redacted]")
        tty.cursor = 0
        tty.private_values.append(phrase)
    elif action == "accept":
        tty.text(b"Pairing code: ", "pair accept private prompt")
        tty.send(code + b"\n", private=True)
    if action != "confirm":
        tty.text(b"Registry domain: " + DOMAIN, "pairing Registry domain")
        for role, node, fingerprint in zip(("Parent", "Child"), ("alpha", "beta"), fingerprints):
            tty.text(f"{role} {node} public-key fingerprint: {fingerprint}".encode(), "peer fingerprint")
        tty.text(b"Approve parent alpha and child beta? Type yes: ", "pairing peer approval")
        # Independent guest RTCs may straddle the upper bound of the
        # child request lifetime. Allow the issuer clock to catch up.
        if action == "offer":
            time.sleep(3)
        tty.send(b"yes\n")
    return tty.expect(rb"Pairing is active\. Relationship digest: (" + HEX + rb")", "active relationship digest", timeout=65).group(1).decode()


def readback(tty, name, marker):
    tty.text(MENU, "Admin ready for readback")
    tty.send(b"9\ninspect\n" + name.encode() + b"\n")
    tty.text(f"Credential: {name}".encode(), "credential inspect identity")
    if marker:
        tty.text(marker, "credential inspect state")
    tty.text(MENU, "Admin readback complete")


def mutate(tty, action, name, fields, expiry=None):
    synthetic = secrets.token_hex(24).encode() if action == "import" else None
    for attempt in range(3):
        tty.send(b"9\n" + action.encode() + b"\n" + name.encode() + b"\n"
                 + b"".join(value.encode() + b"\n" for value in fields))
        tty.text(b"Issuer: alpha", "credential preview issuer")
        tty.expect(rb"Issuer fingerprint: " + HEX, "credential preview issuer fingerprint")
        if action == "grant":
            tty.text(b"Recipient: beta", "grant preview recipient")
            tty.expect(rb"Target fingerprint: " + HEX, "grant preview recipient fingerprint")
            tty.text(b"Slot: demo", "grant preview slot")
            tty.text(b"Expiry: " + expiry.encode(), "grant preview expiry")
            tty.text(b"Scope: service-slot", "grant preview scope")
        tty.expect(rb"Revision " + HEX, "credential preview revision")
        tty.text(b"Type APPLY", "credential preview confirmation")
        if action == "grant" and attempt == 0:
            tty.send(b"cancel\n")
            tty.text(b"Cancelled.", "grant cancellation")
            tty.text(MENU, "return after cancellation")
            continue
        tty.send(b"APPLY\n")
        if action == "import":
            tty.text(b"Import credential: ", "credential import private prompt")
            tty.send(synthetic + b"\n", private=True)
        response = tty.expect(
            rb"(Registry accepted " + action.encode() + rb"|Preview changed\. Request a fresh preview)",
            "credential apply response", timeout=65,
        ).group(1)
        if response.startswith(b"Registry accepted"):
            return
        require(attempt < 2, "credential preview repeatedly changed")
        tty.text(MENU, "Admin ready after explicit stale-preview refusal")


def project():
    request = dict(protocol="arbor-manager/runtime-adapter", version=1, operation="delivery/projection", data={})
    try:
        result = subprocess.run(["/etc/arbor/tui/public-adapter"], input=json.dumps(request).encode() + b"\n",
                                capture_output=True, timeout=10, check=False)
    except subprocess.TimeoutExpired:
        return None
    require(PASSWORD not in result.stdout + result.stderr,
            "private value in public adapter response")
    if result.returncode or len(result.stdout) > 65536:
        return None
    reply = json.loads(result.stdout)
    require(reply.get("format") == "arbor-manager/runtime-response" and reply.get("version") == 1
            and reply.get("operation") == "delivery/projection", "projection envelope")
    return reply.get("deliveries") if reply.get("status") == "accepted" else None


def explorer(directory, grant, expected):
    deadline = time.monotonic() + 35
    while time.monotonic() < deadline:
        rows = project() or []
        for row in rows:
            if row.get("grantId") == grant and row.get("issuerId") == "alpha" and row.get("recipientId") == "beta":
                pending = row.get("withdrawalStatus") == "unconfirmed"
                if expected == "unconfirmed":
                    ready = pending and row.get("receiptStage") == "activated" and row.get("observation") == "stale"
                else:
                    ready = not pending and row.get("receiptStage") == expected
                if ready:
                    break
        else:
            time.sleep(0.5)
            continue
        break
    else:
        raise StepError("grant projection did not reach expected stage")
    order = sorted(f"{item['issuerId']} / {item['grantId']}" for item in rows)
    index = order.index(f"alpha / {grant}")
    with terminal(directory, "arbor-explorer", "--tab", "nodes") as tty:
        tty.screen_has("alpha", "beta", "gamma", "configured", "observed", "x86_64-linux",
                       "Inventory build: " + Path("/etc/arbor/tui/revision").read_text().strip())
        tty.send(b"q")
    with terminal(directory, "arbor-explorer", "--tab", "delivery") as tty:
        tty.screen_has("DELIVERY PROJECTION")
        tty.send(b"j" * index + b"\n")
        label = "Last receipt" if expected == "unconfirmed" else "Receipt stage"
        stage = "activated" if expected == "unconfirmed" else expected
        tty.screen_has("DELIVERY METADATA", "Grant ID", grant, "Issuer", "alpha", label, stage)
        tty.screen_has("Scope", "service-slot", "Slot", "demo", "Source version", str(row["sourceVersion"]))
        if expected == "unconfirmed":
            tty.screen_has("Withdrawal", "unconfirmed", "stale")
        tty.send(b"q")


def main(phase, *args):
    require(os.geteuid() != 0, "guest PTY must run as an unprivileged operator")
    with tempfile.TemporaryDirectory(prefix="arbor-real-pty-") as directory:
        if phase.startswith("explorer-"):
            (grant,) = args
            require(re.fullmatch(HEX, grant.encode()), "grant identifier")
            explorer(directory, grant, phase.removeprefix("explorer-"))
            return None
        code = receive_code() if phase == "pair-accept" else None
        with terminal(directory, "arbor-admin") as tty:
            admin(tty)
            if phase == "identity":
                data = inspected_identity(tty, args[0])
            elif phase == "pair-confirm":
                data = pair(tty, "confirm", ())
            elif phase in ("pair-offer", "pair-accept"):
                expected = tuple(args)
                require(len(expected) == 2 and all(re.fullmatch(HEX, v.encode()) for v in expected), "pair identity inputs")
                node_index = int(phase == "pair-accept")
                require(inspected_identity(tty, ("alpha", "beta")[node_index]) == expected[node_index], "own fingerprint changed")
                tty.text(MENU, "Admin ready for pairing")
                data = pair(tty, phase.removeprefix("pair-"), expected, code)
            else:
                inspected_identity(tty, "alpha")
                tty.text(MENU, "Admin ready for credentials")
                data = None
                name = IMPORTED if phase == "import" else CREDENTIAL
                if phase == "inspect-unconfirmed":
                    tty.send(b"9\ninspect\nsynthetic\n")
                    tty.text(b"Withdrawal: unconfirmed", "Admin withdrawal state")
                    tty.text(b"Last receipt: activated", "Admin historical receipt")
                elif phase == "grant":
                    (expiry,) = args
                    mutate(tty, phase, name, ("beta", "demo", expiry), expiry)
                    tty.text(MENU, "Admin ready for grant readback")
                    tty.send(b"9\ninspect\nsynthetic\n")
                    data = tty.expect(rb"Grant: (" + HEX + rb")", "installed grant readback").group(1).decode()
                else:
                    require(phase in ("generate", "import", "revoke", "rotate", "retry"), "unsupported fixture phase")
                    fields = args if phase in ("revoke", "retry") else ()
                    mutate(tty, phase, name, fields)
                    if phase in ("generate", "import"):
                        readback(tty, name, b"Source version: 1")
            tty.send(b"q\n")
    return data


if __name__ == "__main__":
    try:
        result = main(*sys.argv[1:])
    except StepError as error:
        print(f"Installed PTY failed at {error}", file=sys.stderr)
        sys.exit(1)
    except Exception:
        # Arbitrary terminal and socket content must never reach the test log.
        print("Installed PTY failed handling local test I/O", file=sys.stderr)
        sys.exit(2)
    if result is not None:
        print(result)
