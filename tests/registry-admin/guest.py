"""Run inside a disposable VM against the deployed HTTP process and socket helpers."""
import base64
import http.client
import json
import socket
import time


def request(route, data, actor="ash", expected=200, groups="authentik Admins", origin="https://arbor.home.arpa"):
    token = base64.urlsafe_b64encode(json.dumps(dict(sub="1" * 64, sid="2" * 64)).encode()).decode()
    headers = {"Content-Type": "application/json", "Origin": origin, "X-Arbor-Request": "1",
               "X-Arbor-User": actor, "X-Arbor-Groups": groups, "X-Arbor-Token": "fixture." + token + ".fixture"}
    client = http.client.HTTPConnection("localhost")
    client.sock = socket.socket(socket.AF_UNIX)
    client.sock.settimeout(25)
    client.sock.connect("/run/arbor-registry-web.sock")
    client.request("POST", "/registry-admin/" + route, json.dumps(data), headers)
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


request("overview", {}, actor="other", expected=403)
request("overview", {}, groups="other authentik Admins", expected=403)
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
change("identity/init-self", nodeId="r640-0", domain="arbor-test")
change("endpoints/set", issuer="r640-0", name="local", host="host.test", port=443,
       protocol="https", status="active")
change("services/set", issuer="r640-0", name="proof", endpoint="local", status="active")
resolved = request("read", dict(operation="services/resolve", data={"name": "proof"}))
assert "host.test" in json.dumps(resolved), resolved
assert len(request("activity", {})) == 6
print("PASS protected Registry HTTP, authenticated sockets, signed mutation, resolution and replay refusal")
