"""R640 switch commissioning. Only encrypted custody leaves the root process."""
import fcntl
import json
import os
from pathlib import Path
import signal
import stat
import subprocess
import sys
import time

STORE = Path("/var/lib/arbor-bao-custody")
VAULT = STORE / "vault.cred"
STAGED = STORE / "pending.cred"
INTENT = STORE / "initializing"
SWITCH = Path("/run/arbor-bao-switch")
LOCAL = Path("/var/lib/arbor-bao-local")
NAME = "--name=arbor-bao-vault"


def require(ok):
    if not ok:
        raise RuntimeError()


def private(path, directory=False):
    info = path.lstat()
    require(info.st_uid == 0 and stat.S_IMODE(info.st_mode) == (0o700 if directory else 0o600))
    require(stat.S_ISDIR(info.st_mode) if directory else stat.S_ISREG(info.st_mode) and info.st_nlink == 1)


def run(*args, data=b""):
    return subprocess.run(args, input=data, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          check=True, timeout=85).stdout


def local(operation, value=b""):
    # Use the component's locked CLI and its private descriptor contract.
    if operation == "init":
        return run("bash", "-c", "exec arbor-bao-local init 3>&1 >/dev/null")
    return run("bash", "-c", 'exec arbor-bao-local "$1" 3<&0 </dev/null', "bao", operation, data=value)


def health():
    for _ in range(40):
        state = json.loads(run("arbor-bao-local", "health"))["state"]
        if state != "unreachable":
            return state
        time.sleep(1)
    raise RuntimeError()


def encrypt(data):
    return run("systemd-creds", "encrypt", "--with-key=host", NAME, "-", "-", data=data)


def decrypt(data):
    return run("systemd-creds", "decrypt", NAME, "--newline=no", "-", "-", data=data)


def validate(data):
    material = json.loads(data)
    shares = material["keys_base64"]
    require(isinstance(shares, list) and len(set(shares)) == len(shares) == 3)
    require(all(isinstance(s, str) and s for s in shares))
    if "root_token" in material:
        require(isinstance(material["root_token"], str) and material["root_token"])
    require(material.keys() <= {"keys_base64", "root_token"})
    return material


def persist(path, data):
    with path.open("xb") as f:
        f.write(data)
        f.flush()
        os.fsync(f.fileno())
    sync_dir()


def sync_dir():
    fd = os.open(STORE, os.O_DIRECTORY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def seal(data):
    validate(data)
    persist(STAGED, encrypt(data))
    require(decrypt(STAGED.read_bytes()) == data)
    STAGED.replace(VAULT)
    sync_dir()


def commission():
    private(STORE, True)
    private(LOCAL, True)
    require(len(Path("/proc/swaps").read_text().splitlines()) == 1)
    on_switch = SWITCH.exists()
    if on_switch:
        SWITCH.unlink()
    state = health()
    if STAGED.exists():
        private(STAGED)
        validate(decrypt(STAGED.read_bytes()))
        # A second envelope is written only after the initial token was revoked.
        if VAULT.exists():
            private(VAULT)
            require(validate(decrypt(VAULT.read_bytes()))["keys_base64"] ==
                    validate(decrypt(STAGED.read_bytes()))["keys_base64"])
        STAGED.replace(VAULT)
        sync_dir()
    if not VAULT.exists():
        require(not INTENT.exists())
        if state == "ready":
            # Keep the existing attended custody of a manually commissioned node.
            return
        if not on_switch and state == "absent":
            return
        require(on_switch and state == "absent" and not any(LOCAL.iterdir()))
        require(not any(STORE.iterdir()))
        # Prove this host can round-trip credentials BEFORE irreversible init.
        require(decrypt(encrypt(b"probe")) == b"probe")
        persist(INTENT, b"initializing\n")
        # Never repeat init after an uncertain response.
        with_signals = {signal.SIGTERM, signal.SIGINT, signal.SIGHUP}
        old = signal.pthread_sigmask(signal.SIG_BLOCK, with_signals)
        try:
            seal(local("init"))
        finally:
            signal.pthread_sigmask(signal.SIG_SETMASK, old)
        state = health()

    private(VAULT)
    material = validate(decrypt(VAULT.read_bytes()))
    require(state in ("sealed", "initialized", "ready"))
    if state == "sealed":
        for share in material["keys_base64"]:
            if health() != "sealed":
                break
            local("unseal", share.encode())
        state = health()
    if state == "initialized":
        # The Raft leader can lag behind unseal. Only retry the component's
        # resumable commissioning while it still reports initialized.
        for _ in range(20):
            try:
                local("bootstrap", material["root_token"].encode())
            except subprocess.CalledProcessError:
                time.sleep(1)
            state = health()
            if state != "initialized":
                break
    require(state == "ready")
    if "root_token" in material:
        seal(json.dumps({"keys_base64": material["keys_base64"]}).encode())
    INTENT.unlink(missing_ok=True)
    sync_dir()


if __name__ == "__main__":
    os.umask(0o077)
    try:
        with open("/run/arbor-bao-bootstrap.lock", "a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            commission()
    except Exception:
        sys.exit("OpenBao bootstrap stopped. Check vault health and host custody before retrying. Never reinitialize.")
