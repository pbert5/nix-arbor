"""R640 switch commissioning. Only encrypted custody persists across reboots."""
import fcntl
import hashlib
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
MANAGED = LOCAL / "host-custody"
RESPONSE = Path("/run/arbor-bao-local/initial-response")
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
    sync_dir(path.parent)


def sync_dir(directory=STORE):
    fd = os.open(directory, os.O_DIRECTORY)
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


def switching():
    if not SWITCH.exists():
        return False
    pid, start = SWITCH.read_text().split()
    SWITCH.unlink()
    require(pid.isdigit() and start.isdigit())
    try:
        return (Path("/proc") / pid / "stat").read_text().split()[21] == start
    except FileNotFoundError:
        return False


def initialize():
    private(RESPONSE.parent, True)
    require(run("findmnt", "-no", "FSTYPE", "-T", str(RESPONSE.parent)).strip() == b"tmpfs")
    require(decrypt(encrypt(b"probe")) == b"probe")
    persist(INTENT, b"initializing\n")
    # Write directly to verified tmpfs. On encryption or disk failure the
    # original response remains recoverable until reboot. Never retry init.
    old = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGTERM, signal.SIGINT, signal.SIGHUP})
    try:
        with RESPONSE.open("xb") as f:
            subprocess.run(["bash", "-c", "exec arbor-bao-local init 3>&1 >/dev/null"],
                           stdout=f, stderr=subprocess.DEVNULL, check=True, timeout=85)
            os.fsync(f.fileno())
    finally:
        signal.pthread_sigmask(signal.SIG_SETMASK, old)


def recover_envelope():
    if RESPONSE.exists():
        private(RESPONSE)
        require(INTENT.exists() and not MANAGED.exists())
        raw = RESPONSE.read_bytes()
        validate(raw)
        if VAULT.exists():
            private(VAULT)
            require(decrypt(VAULT.read_bytes()) == raw)
        else:
            if STAGED.exists():
                private(STAGED)
                STAGED.unlink()  # Retry interrupted encryption from the same response.
            seal(raw)
        RESPONSE.unlink()
    if STAGED.exists():
        # Only the final token removal can be pending without a tmpfs
        # response. Preserve the previous complete envelope until verified.
        private(STAGED)
        if not VAULT.exists():
            validate(decrypt(STAGED.read_bytes()))
            STAGED.replace(VAULT)
        else:
            private(VAULT)
            require(INTENT.exists() and "root_token" in validate(decrypt(VAULT.read_bytes())))
            STAGED.unlink()
        sync_dir()


def commission():
    on_switch = switching()
    private(STORE, True)
    private(LOCAL, True)
    require(len(Path("/proc/swaps").read_text().splitlines()) == 1)
    recover_envelope()
    state = health()
    if not VAULT.exists():
        require(not INTENT.exists() and not MANAGED.exists())
        if state == "ready":
            # Preserve attended custody on a manually commissioned node.
            return
        if not on_switch and state == "absent":
            return
        require(on_switch and state == "absent" and not any(LOCAL.iterdir()))
        require(not any(STORE.iterdir()))
        initialize()
        recover_envelope()
        state = health()

    private(VAULT)
    if MANAGED.exists():
        private(MANAGED)
        require(MANAGED.read_bytes() == hashlib.sha256(VAULT.read_bytes()).hexdigest().encode())
    else:
        require(INTENT.exists())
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
    if not MANAGED.exists():
        persist(MANAGED, hashlib.sha256(VAULT.read_bytes()).hexdigest().encode())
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
