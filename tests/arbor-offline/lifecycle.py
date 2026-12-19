import json
import uuid


def rpc(node, op, **data):
    return json.loads(node.succeed(f"python /etc/rpc.py {op} {shlex.quote(json.dumps(data))}"))


def command(op, **data):
    packet = dict(protocol="arbor-manager/runtime-adapter", version=1, operation=op, data=data)
    return f"echo {shlex.quote(json.dumps(packet))} | arbor-registry-manager-adapter"


def call(node, op, **data):
    result = json.loads(node.succeed(command(op, **data)))
    assert result["status"] == "accepted", result
    return result


def apply(action, issuer=alpha, **data):
    op = "credentials/" + action
    intent = dict(credentialId="synthetic", **data)
    # Receipts can advance the revision between two separate adapter calls.
    # Reconfirm the same public intent only on an explicit stale refusal.
    for _ in range(3):
        preview = call(issuer, "credentials/inspect", action=op, **intent)
        assert all(preview.get(k) == v for k,v in intent.items())
        packet = command(op, **intent, requestId=uuid.uuid4().hex, expectedRevision=preview["revision"])
        result = json.loads(issuer.succeed(packet))
        if result["status"] == "accepted":
            return result
        assert result["status"] == "rejected" and result["reason"] == "stale-preview", result
    raise AssertionError("no stable operator preview")


hosts = (alpha, beta)
identities = {}
for node in (alpha, beta, gamma):
    node.wait_for_unit("arbor-registry.service")
    node.wait_until_succeeds("arbor-bao-local health | grep absent")
    node.succeed("touch /run/trusted-time; umask 077; arbor-bao-local init 3>/run/custody")
    for i in (0, 1):
        node.succeed(f"jq -r '.keys_base64[{i}]' /run/custody | arbor-bao-local unseal 3<&0 </dev/null")
    node.wait_until_succeeds("arbor-bao-local health | grep initialized")
    node.wait_until_succeeds("jq -r .root_token /run/custody | arbor-bao-local bootstrap 3<&0")
    call(node, "identity/init-self", nodeId=node.name, domain="test")
    identities[node.name] = rpc(node, "identity")
    call(node, "runtime/capabilities")

assert len({i["publicKey"] for i in identities.values()}) == 3
gamma.wait_for_unit("mailbox.service")


def terminal(node, phase, *args):
    return run_installed_pty(node, "python", phase, *args, user="viewer" if phase.startswith("explorer-") else "operator")


digest = pair_installed(alpha, beta, "python")
gamma.succeed("systemctl stop mailbox")
for node, other in ((alpha, beta), (beta, alpha)):
    address = node.succeed("getent ahostsv4 " + other.name + " | head -1 | cut -d' ' -f1").strip()
    local = other.succeed("getent ahostsv4 " + node.name + " | head -1 | cut -d' ' -f1").strip()
    peer = identities[other.name]["peerId"]
    node.succeed(f"""umask 077; cat >/var/lib/test-route <<EOF
ARBOR_REGISTRY_PAIRED_ROUTE=1
ARBOR_REGISTRY_LISTEN=/ip4/{local}/tcp/4600
ARBOR_REGISTRY_BOOTSTRAP_PEERS=/ip4/{address}/tcp/4600/p2p/{peer}
EOF
systemctl daemon-reload; systemctl restart arbor-registry-transport arbor-registry""")

projection = command("delivery/projection")
for node in hosts:
    node.wait_until_succeeds(projection + " | grep connected", timeout=90)
views = [call(node, "delivery/projection") for node in hosts]
assert views[0]["relationships"] == views[1]["relationships"]
assert len(views[0]["relationships"]) == 1
assert views[0]["relationships"][0]["digest"] == digest
for node, view in zip(hosts, views):
    assert view["deliveries"] == [] and rpc(node, "identity") == identities[node.name]
    assert all(n["generation"] == 1 for n in view["nodes"])
    node.fail("systemctl is-active demo")


def stage(node, gid, expected, timeout=80):
    node.wait_until_succeeds(projection + f""" | jq -e '.deliveries[] | select(.grantId=="{gid}") | .receiptStage=="{expected}"' >/dev/null""", timeout=timeout)


def future(node, seconds):
    return node.succeed(f"date -u -d '+{seconds} seconds' +%FT%TZ").strip()


def grant_id(node):
    return call(node, "credentials/inspect", credentialId="synthetic")["grantId"]


with subtest("Protected import, independent generation and installed grant"):
    previous = call(alpha, "credentials/inspect", credentialId="synthetic", action="credentials/generate")
    terminal(alpha, "import")
    stale = command("credentials/generate", credentialId="synthetic", expectedRevision=previous["revision"],
                    requestId=uuid.uuid4().hex)
    alpha.succeed(stale + """ | jq -e '.status=="rejected" and .reason=="stale-preview"'""")
    terminal(alpha, "generate")
    expiry = future(alpha, 600)
    invalid = command("credentials/inspect", action="credentials/grant", credentialId="synthetic",
                      recipientId="gamma", slot="demo", expiry=expiry)
    alpha.succeed(invalid + " | jq -e '.status==\"rejected\"'")
    beta.succeed("systemctl stop arbor-registry")
    terminal(alpha, "grant", expiry)
    gid = grant_id(alpha)
    stage(alpha, gid, "unknown")
    beta.succeed("systemctl start arbor-registry")
    beta.wait_until_succeeds("systemctl is-active demo", timeout=80)
    stage(alpha, gid, "activated")
    terminal(alpha, "explorer-activated", gid)
    gamma.fail("systemctl is-active demo")
    beta.succeed("systemd-run --no-block --unit=wrong -p Type=exec -p TimeoutStartSec=6s -p TimeoutStopSec=2s -p LoadCredential=arbor:/run/systemd-vaultd/sock /bin/sh -c 'test ! -s $CREDENTIALS_DIRECTORY/arbor || touch /run/wrong-received'")
    beta.wait_until_succeeds("journalctl -b | grep -q 'Block start until wrong.service.json appears'", timeout=10)
    beta.succeed("sleep 2; test ! -e /run/wrong-received; systemctl stop --no-block wrong")
    beta.fail("systemd-run --wait --collect -p DynamicUser=yes /run/current-system/sw/bin/test -r /run/arbor-bao-local/value-demo")
    beta.succeed("test -e /run/arbor-bao-local/live-demo && systemctl is-active demo")
    beta.succeed("python /etc/audit.py scan")
    beta.succeed("python /etc/audit.py recipient")
    gamma.succeed("umask 077; age-keygen -o /var/lib/arbor-delivery-private/delivery.age 2>/dev/null")
    gamma.succeed("python /etc/audit.py outsider")
    gamma.succeed("python /etc/audit.py scan")
    alpha.succeed("python /etc/audit.py closure")
    gamma.succeed("test ! -e /run/arbor-bao-local/live-demo")


with subtest("Restart failure, old issuer credential rejected and recovery"):
    beta.succeed("touch /run/fail")
    terminal(alpha, "rotate")
    alpha.wait_until_succeeds("test -f /run/rejected-old")
    stage(alpha, gid, "failed")
    beta.succeed("rm /run/fail")
    terminal(alpha, "retry", gid)
    beta.wait_until_succeeds("systemctl is-active demo", timeout=60)
    stage(alpha, gid, "activated")
    assert call(alpha, "credentials/inspect", credentialId="synthetic")["sourceVersion"] == 2
    for node in hosts:
        node.succeed("python /etc/audit.py scan")
    apply("revoke", grantId=gid)
    stage(alpha, gid, "withdrawn")
    beta.fail("systemctl is-active demo")


with subtest("Distinct grant in reverse direction"):
    apply("generate", issuer=beta)
    apply("grant", issuer=beta, recipientId="alpha", slot="demo", expiry=future(beta, 1200))
    reverse = grant_id(beta)
    assert reverse != gid
    alpha.wait_until_succeeds("systemctl is-active demo", timeout=80)
    stage(beta, reverse, "activated")
    for node in hosts:
        node.succeed("python /etc/audit.py scan")
    apply("revoke", issuer=beta, grantId=reverse)
    stage(beta, reverse, "withdrawn")
    alpha.fail("systemctl is-active demo")


gamma.shutdown()
omega.wait_for_unit("multi-user.target")
omega.succeed("test $(ls /sys/class/net | wc -l) = 1; test -d /sys/class/net/lo")
recovery_checkpoint()
for node in hosts:
    node.wait_until_succeeds(projection + " | grep connected", timeout=90)
with subtest("Partition, stale observation, bounded expiry and signed withdrawal"):
    expires = future(alpha, 110)
    apply("grant", recipientId="beta", slot="demo", expiry=expires)
    gid = grant_id(alpha)
    beta.wait_until_succeeds("systemctl is-active demo", timeout=35)
    stage(alpha, gid, "activated", timeout=20)
    beta.succeed("ip link set eth1 down")
    beta.succeed("systemctl is-active demo && test -e /run/arbor-bao-local/live-demo")
    for node in hosts:
        node.succeed("python /etc/audit.py scan")
    alpha.wait_until_succeeds(projection + f""" | jq -e '.deliveries[] | select(.grantId=="{gid}") | .observation=="stale" and .receiptStage=="activated" and (has("withdrawalStatus")|not)' >/dev/null""", timeout=35)
    terminal(alpha, "revoke", gid)
    terminal(alpha, "inspect-unconfirmed")
    terminal(alpha, "explorer-unconfirmed", gid)
    beta.succeed(f"""test $(date +%s) -lt $(($(date -d {expires} +%s)-30)) && systemctl is-active demo""")
    beta.wait_until_succeeds("! systemctl is-active demo && test ! -e /run/arbor-bao-local/live-demo", timeout=85)
    beta.succeed(f"test $(date +%s) -ge $(($(date -d {expires} +%s)-31))")
    beta.succeed("ip link set eth1 up")
    stage(alpha, gid, "withdrawn")
    terminal(alpha, "explorer-withdrawn", gid)
    before_rotate = call(alpha, "credentials/inspect", credentialId="synthetic")["sourceVersion"]
    apply("rotate")
    alpha.succeed("sleep 6")
    for node in hosts:
        row, = [row for row in call(node, "delivery/projection")["deliveries"] if row["grantId"] == gid]
        assert row["sourceVersion"] == before_rotate and row["receiptStage"] == "withdrawn"
        assert "withdrawalStatus" not in row
    beta.fail("systemctl is-active demo")
    alpha.succeed(command("credentials/inspect", credentialId="synthetic", action="credentials/retry", grantId=gid) + " | jq -e '.status==\"rejected\"'")


recovery_beta()
recovery_restore()
alpha.succeed("replay-after-restore")
for node in hosts:
    node.wait_until_succeeds(projection + " | grep connected", timeout=100)
    assert rpc(node, "identity") == identities[node.name]
    node.fail("systemctl is-active demo")
stage(alpha, gid, "withdrawn")
terminal(alpha, "explorer-withdrawn", gid)

# The disposable issuer lives in /run. Repopulate it after recovery.
before = call(alpha, "credentials/inspect", credentialId="synthetic")["sourceVersion"]
terminal(alpha, "rotate")
alpha.wait_until_succeeds("test -f /run/rejected-old")
assert call(alpha, "credentials/inspect", credentialId="synthetic")["sourceVersion"] == before + 1
beta.fail("systemctl is-active demo")
alpha.succeed("python /etc/audit.py scan")
