"""Local proof issuer. Never install another service's credentials here."""
import fcntl
import grp
import json
import os
import re
import struct
import sys
import tempfile
from pathlib import Path

from nacl import pwhash
from nacl.exceptions import InvalidkeyError

STATE = Path("/var/lib/arbor-bao-proof")
RECORD = STATE / "verifier.json"


def accepts(value):
    encoded = json.loads(RECORD.read_bytes())["verifier"].encode("ascii")
    try:
        return pwhash.argon2id.verify(encoded, value)
    except InvalidkeyError:
        return False


def install(source, version, old, new):
    with (STATE / "issuer.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        current = json.loads(RECORD.read_bytes()) if RECORD.exists() else None
        if current and current["source"] != source:
            raise ValueError()
        previous = current["version"] if current else 0
        if previous != version:
            if version != previous + 1 or (previous and not accepts(old)):
                raise ValueError()
            record = dict(source=source, version=version, verifier=pwhash.argon2id.str(new).decode("ascii"))
            with tempfile.NamedTemporaryFile(dir=STATE, delete_on_close=False) as tmp:
                os.fchown(tmp.fileno(), 0, grp.getgrnam("arbor-bao-proof").gr_gid)
                os.fchmod(tmp.fileno(), 0o640)
                tmp.write(json.dumps(record).encode())
                tmp.flush()
                os.fsync(tmp.fileno())
                os.replace(tmp.name, RECORD)
            directory = os.open(STATE, os.O_RDONLY | os.O_DIRECTORY)
            try:
                os.fsync(directory)
            finally:
                os.close(directory)
        if not accepts(new) or (old and accepts(old)):
            raise ValueError()
        print("verified")


def main():
    if sys.argv[1:] == ["check"]:
        return 0 if accepts(sys.stdin.buffer.read(65537)) else 1
    source, raw_version = sys.argv[1:]
    if os.geteuid() != 0 or not re.fullmatch("[0-9a-f]{64}", source):
        return 1
    version = int(raw_version)
    stream = sys.stdin.buffer
    size, = struct.unpack("!I", stream.read(4))
    if size > 65536 or bool(size) != (version > 1):
        return 1
    old, new = stream.read(size), stream.read(65537)
    if len(old) != size or not 1 <= len(new) <= 65536 or new == old:
        return 1
    install(source, version, old, new)
    return 0


try:
    sys.exit(main())
except Exception:
    sys.exit(1)
