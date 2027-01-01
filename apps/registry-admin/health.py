"""Only expose the commissioning state, never any OpenBao credentials."""
import json
import subprocess
import sys

try:
    response = subprocess.run([sys.argv[1], "health"], stdout=subprocess.PIPE,
                              stdin=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
    state = json.loads(response.stdout)["state"]
    if state not in ("ready", "sealed", "absent", "ambiguous", "initialized", "failed", "unreachable"):
        state = "unknown"
except (subprocess.TimeoutExpired, OSError, KeyError, ValueError):
    state = "unavailable"
print(json.dumps({"ok": True, "result": {"state": state}}))
