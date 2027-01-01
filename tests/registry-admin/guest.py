"""Run inside a disposable VM against the deployed HTTP process and socket helpers."""
import base64
import http.client
import json
import socket
import sys
import time


access = {}

def request(route, data, actor="ash", expected=200, groups="authentik Admins", origin="https://arbor.home.arpa", body=None):
    token = base64.urlsafe_b64encode(json.dumps(dict(sub="1" * 64, sid="2" * 64)).encode()).decode()
    headers = {"Content-Type": "application/json", "Origin": origin, "X-Arbor-Request": "1",
               "X-Arbor-User": actor, "X-Arbor-Groups": groups, "X-Arbor-Token": "fixture." + token + ".fixture"}
    headers["X-Arbor-Window"] = access.get(actor, "")
    client = http.client.HTTPConnection("localhost")
    client.sock = socket.socket(socket.AF_UNIX)
    client.sock.settimeout(25)
    client.sock.connect("/run/arbor-registry-web.sock")
    if body:
        headers["X-Arbor-Approval"] = base64.b64encode(json.dumps(data).encode()).decode()
        headers["Content-Type"] = "application/octet-stream"
    client.request("POST", "/registry-admin/" + route, body or json.dumps(data), headers)
    response = client.getresponse()
    result = json.loads(response.read())
    client.close()
    assert response.status == expected, (route, response.status, result)
    return result


def change(operation, **data):
    approval = request("preview", dict(operation=operation, data=data))
    packet = dict(challenge=approval["challenge"], assertion={"fixture": True})
    result = request("apply", packet)
    request("apply", packet, expected=409)
    return result


def unlock(actor):
    entry = request("entry", {}, actor=actor)
    packet = dict(challenge=entry["challenge"], assertion={"fixture": True})
    access[actor] = request("unlock", packet, actor=actor)["window"]
    request("unlock", packet, actor=actor, expected=409)


for route in ("overview", "read", "activity", "preview", "apply"):
    request(route, dict(challenge="fixture", assertion={}), expected=403)
unlock("ash")
access["akadmin"] = access["ash"]
request("overview", {}, actor="akadmin", expected=403)
request("overview", {}, expected=403)
unlock("ash")
unlock("akadmin")

if len(sys.argv) > 1:
    alias = {"credentialId": "arbor-proof"}
    if sys.argv[1] == "credentials":
        assert request("overview", {})["bao"]["state"] == "ready"
        op = dict(operation="credentials/import", data=alias)
        def prepare():
            preview = request("preview", op, body=b"disposable-vm-input")
            return dict(challenge=preview["challenge"], assertion={"fixture": True})
        request("apply", prepare(), body=b"other", expected=409)
        request("apply", prepare(), actor="akadmin", body=b"disposable-vm-input", expected=409)
        request("apply", prepare(), body=b"disposable-vm-input")
        change("credentials/rotate", **alias)
    info = request("read", dict(operation="credentials/inspect", data=alias))
    assert info["sourceVersion"] == 2 and info["rotationPending"] is False, info
    assert "disposable-vm-input" not in json.dumps(request("activity", {}))
    sys.exit(0)

request("overview", {}, actor="other", expected=403)
request("overview", {}, groups="other authentik Admins", expected=403)
request("overview", {}, expected=403)
unlock("ash")
request("overview", {}, origin="https://outside.example", expected=403)
request("overview", {}, actor="akadmin")
request("read", dict(operation="registry/sync", data={}), expected=400)
for _ in range(10):
    first = request("overview", {})
    if first["bao"]["state"] == "absent" and "accepted" in first["registry"]:
        break
    time.sleep(1)
else:
    raise AssertionError(first)
change("identity/init-self", nodeId="r640-0", domain="nix-arbor-live-v1")
change("endpoints/set", issuer="r640-0", name="local", host="host.test", port=443,
       protocol="https", status="active")
change("services/set", issuer="r640-0", name="proof", endpoint="local", status="active")
resolved = request("read", dict(operation="services/resolve", data={"name": "proof"}))
assert "host.test" in json.dumps(resolved), resolved
assert len(request("activity", {})) == 6
print("PASS protected Registry HTTP, authenticated sockets, signed mutation, resolution and replay refusal")
