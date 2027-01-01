#!/usr/bin/env python3
"""Exercise the real locked Manager through each checkout-local launcher."""
import hashlib
import json
import os
import shlex
from pathlib import Path
import socketserver
import subprocess
import tempfile
import threading

TOOLS = Path(__file__).resolve().parent


def digest(value):
    data = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n"
    return hashlib.sha256(data.encode()).hexdigest()


def run(name, *args, ok=True):
    result = subprocess.run([str(TOOLS / name), *map(str, args)], cwd="/tmp", text=True, capture_output=True)
    assert (result.returncode == 0) == ok, (name, result.stdout, result.stderr)
    return result.stdout + result.stderr


class Handler(socketserver.StreamRequestHandler):
    def handle(self):
        request = json.loads(self.rfile.readline())
        self.wfile.write((json.dumps({"ok": True, "result": {"operation": request["operation"]}}) + "\n").encode())


assert "machine inventory" in run("tui", "--help")
assert "Registry adapter" in run("admin", "--help")
assert "packaged machine inventory" in run("tuis/explorer", "--help")
assert "fictional session" in run("tuis/admin-demo", "--help")
for option in ("--config=/tmp/untrusted", "--runtime-executable=/tmp/untrusted", "--demo"):
    assert "only --overrides" in run("tuis/admin-registry", option, ok=False)

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    snapshot = {"format": "arbor-manager/deployment-snapshot", "version": 1,
                "snapshot": {"roots": ["api"], "selector": "local", "selected": ["api"],
                             "excluded": [], "nodes": {"api": {"hostname": "api.example"}}},
                "plan": {"backend": "direct", "phases": []}, "acknowledgement": None}
    snapshot["snapshotDigest"] = digest(snapshot["snapshot"])
    snapshot["digest"] = digest(snapshot)
    file = path / "snapshot.json"
    file.write_text(json.dumps(snapshot))
    sock = path / "network.sock"
    with socketserver.UnixStreamServer(str(sock), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        assert "api" in run("nodes", "--snapshot", file, "--format", "names")
        assert "api.example" in run("inspect", "--snapshot", file, "--name", "api")
        assert "snapshotDigest" in run("snapshot", "--snapshot", file)
        assert "backend" in run("plan", "--snapshot", file)
        assert "backend=direct" in run("plan", "--snapshot", file, "--format", "text")
        assert "risks=[]" in run("plan", "--snapshot", file, "--format", "text")
        assert '"operation": "status"' in run("network/status", "--socket", sock)
        assert "snapshot: valid" in run("status", "--snapshot", file, "--socket", sock)
        server.shutdown()
        thread.join()
    assert "not supplied" in run("status", ok=False)
    assert "--snapshot is required" in run("nodes", ok=False)
    assert "inspect  --snapshot FILE --name NODE" in run("inspect", ok=False)
    assert "cannot connect" in run("network/status", "--socket", path / "missing", ok=False)
    snapshot["snapshot"]["selector"] = "tampered"
    file.write_text(json.dumps(snapshot))
    assert "snapshotDigest does not match" in run("snapshot", "--snapshot", file, ok=False)
    assert "Usage:" in run("plan", "--help")


# Use the real locked Manager with a fake sudo and Registry adapter. This
# verifies its cleared child environment, request stdin and --config forwarding.
def test_checkout_adapter(tmp):
    path = Path(tmp)
    bindir = path / "bin"
    bindir.mkdir()
    package = path / "registry"
    (package / "bin").mkdir(parents=True)
    log = path / "sudo.log"
    def executable(file, text):
        file.write_text(text)
        file.chmod(0o755)
    quote = shlex.quote
    real_nix = subprocess.check_output(["which", "nix"], text=True).strip()
    executable(bindir / "nix", f"#!/bin/sh\ncase \"$*\" in *arbor-registry.packages*) echo {quote(str(package))};; *) exec {quote(real_nix)} \"$@\";; esac\n")
    executable(bindir / "sudo", f"""#!/bin/sh
if [ "$1" = -v ] && [ "$2" = -u ] && [ "$3" = arbor-registry ]; then echo auth >> {quote(str(log))}; exit 0; fi
[ "$1" = -n ] && [ "$2" = -u ] && [ "$3" = arbor-registry ] && [ "$4" = -- ] || exit 1
shift 4
echo adapter >> {quote(str(log))}
exec "$@"
""")
    executable(package / "bin/arbor-registry-manager-adapter", """#!/bin/sh
[ "$1" = --config ] && [ "$2" = /etc/arbor-registry/config.json ] || exit 1
read -r request
case "$request" in *identity/inspect*) ;; *) exit 1;; esac
printf '%s\n' '{"format":"arbor-manager/runtime-response","version":1,"status":"accepted","operation":"identity/inspect","initialized":false}'
""")
    env = os.environ | {"PATH": str(bindir) + os.pathsep + os.environ["PATH"], "XDG_STATE_HOME": str(path / "state")}
    result = subprocess.run([str(TOOLS / "tuis/admin-registry")],
                            input="1\nq\n", text=True, capture_output=True, cwd="/tmp", env=env)
    assert result.returncode == 0 and "Registry reachable. No local genesis" in result.stdout, (result.stdout, result.stderr)
    assert log.read_text().splitlines() == ["auth", "adapter"]
    for option in ("--config=/tmp/untrusted", "--runtime=/tmp/untrusted"):
        rejected = subprocess.run([str(TOOLS / "tuis/admin-registry"), option],
                                  text=True, capture_output=True, cwd="/tmp", env=env)
        assert rejected.returncode != 0 and "only --overrides" in rejected.stderr
    assert log.read_text().splitlines() == ["auth", "adapter"]

if not Path("/run/current-system/sw/bin/arbor-admin-registry").exists():
    with tempfile.TemporaryDirectory() as tmp:
        test_checkout_adapter(tmp)

print("Arbor tools: all checks passed")
