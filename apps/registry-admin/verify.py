"""One fixed worker program. User input is data on stdin, never shell source."""
import json
from pathlib import Path
import subprocess
import sys

payload = sys.stdin.buffer.read(65537)
accepted = False
if len(payload) <= 65536:
    try:
        result = subprocess.run(
            [sys.argv[1], "exec", "-i", "arbor-authentik-worker", "ak", "shell", "-c",
             Path(sys.argv[2]).read_text()],
            input=payload, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=40,
        )
        records = [line for line in result.stdout.splitlines() if line.startswith(b"ARBOR_ADMIN=")]
        accepted = result.returncode == 0 and records == [b"ARBOR_ADMIN=yes"]
    except (OSError, subprocess.TimeoutExpired):
        pass
print(json.dumps({"ok": True, "result": accepted}))
