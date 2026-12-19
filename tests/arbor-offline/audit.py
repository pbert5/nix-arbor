"""In-guest evidence only. Never return bytes or comparison material."""
from pathlib import Path
import sqlite3
import subprocess
import sys

identity = "/var/lib/arbor-delivery-private/delivery.age"
artifact = Path("/tmp/shared/test-artifact.age")


def opens(blob):
    return subprocess.run(
        ["age", "-d", "-i", identity], input=blob,
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0


def check(blob):
    assert not any(value in blob for value in private)


def scan(path):
    with path.open("rb") as stream:
        carry = b""
        while chunk := stream.read(1024 * 1024):
            check(carry + chunk)
            carry = chunk[-256:]


if sys.argv[1] == "recipient":
    db = sqlite3.connect("file:/var/lib/arbor-registry/registry.sqlite3?mode=ro", uri=True)
    blob, = db.execute("select bytes from delivery_spool limit 1").fetchone()
    assert blob.startswith(b"age-encryption.org/v1") and opens(blob)
    assert not opens(blob[:-1] + bytes([blob[-1] ^ 1]))
    artifact.write_bytes(blob)
elif sys.argv[1] == "outsider":
    assert Path(identity).is_file()
    assert not opens(artifact.read_bytes())
    artifact.unlink()
else:
    private = []
    for source in Path("/run/auth-sources").iterdir():
        assert source.stat().st_mode & 0o077 == 0 and source.stat().st_uid == 0
        private.append(source.read_bytes())
    assert private and all(len(v) >= 32 for v in private)
    check(subprocess.check_output(["journalctl", "-b", "--no-pager", "-q"]))
    for arg in Path("/proc").glob("[0-9]*/cmdline"):
        try:
            check(arg.read_bytes())
        except ProcessLookupError:
            pass
        except FileNotFoundError:
            pass
    for root in ("/var/lib/arbor-registry-transport", "/var/lib/arbor-registry",
                 "/etc/systemd/system", "/etc/arbor/tui", "/tmp/shared"):
        for file in Path(root).rglob("*"):
            if file.is_file():
                scan(file)
    for executable in ("arbor-admin", "arbor-explorer", "arbor-registry-manager-adapter",
                       "arbor-registryd", "arbor-bao-local", "arbor-bao-delivery"):
        scan(Path("/run/current-system/sw/bin") / executable)
