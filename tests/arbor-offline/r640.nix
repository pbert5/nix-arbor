{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "arbor-r640-bao";
  defaults = import ./offline.nix;
  nodes.machine = { config, lib, ... }: {
    imports = [
      (
        { config, ... }:
        import ../../modules/profiles/r640-bao.nix {
          inherit
            config
            pkgs
            inputs
            lib
            ;
        }
      )
    ];
    networking.hostName = lib.mkForce "r640-0";
    system.stateVersion = "26.05";
    users.users.ash = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
    };
    cluster.registry.runtime.transportRealmId = "nix-arbor-live-v1";
    environment.systemPackages = [
      pkgs.jq
      (pkgs.writeShellScriptBin "test-unrouted" ''
        export PYTHONPATH=${config.cluster.registry.runtime.runtimePackage.src}
        exec ${pkgs.python3.withPackages (p: [ p.pynacl ])}/bin/python3 -B ${./unrouted.py} "$@"
      '')
    ];
    systemd.timers.arbor-clock.wantedBy = lib.mkForce [ ];
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_until_succeeds("arbor-bao-local health | grep absent")
    machine.succeed("id -nG ash | grep -w wheel && id -nG ash | grep -w arbor-operators")
    machine.succeed("command -v arbor-admin && command -v arbor-explorer")
    machine.fail("systemctl is-active arbor-bao-proof")
    machine.succeed("umask 077; for i in 1 2 3 4; do age-keygen -o /run/key$i 2>/dev/null; age-keygen -y /run/key$i >> /run/pub; done")
    machine.fail("arbor-bao-init-custody $(head -1 /run/pub) $(head -3 /run/pub)")
    machine.succeed("arbor-bao-local health | grep absent")
    custody = "/run/arbor-bao-custody"
    # Interrupt the actual second rename without racing the encryption pass.
    machine.fail('mv() { if [[ "$3" == share-2.age ]]; then mkdir share-2.age; fi; command mv "$@"; }; export -f mv; arbor-bao-init-custody $(cat /run/pub)')
    machine.succeed(f"test -s {custody}/pending && test -s {custody}/share-1.age && rmdir {custody}/share-2.age")
    machine.succeed("arbor-bao-init-custody --resume")
    machine.succeed(f"test ! -e {custody}/pending && test -s {custody}/bootstrap.age")
    machine.fail("arbor-bao-init-custody --resume")
    machine.fail("arbor-bao-init-custody $(cat /run/pub)")
    machine.fail("age -d -i /run/key3 /run/arbor-bao-custody/share-1.age >/dev/null")
    for i in (1, 2):
        machine.succeed(f"age -d -i /run/key{i} /run/arbor-bao-custody/share-{i}.age | arbor-bao-local unseal 3<&0 </dev/null")
    machine.wait_until_succeeds("arbor-bao-local health | grep initialized")
    machine.wait_until_succeeds("age -d -i /run/key4 /run/arbor-bao-custody/bootstrap.age | arbor-bao-local bootstrap 3<&0 </dev/null")
    machine.succeed("arbor-bao-local health | grep ready")
    import json
    import shlex
    import uuid

    def call(op, **data):
        packet = dict(protocol="arbor-manager/runtime-adapter", version=1, operation=op, data=data)
        response = json.loads(machine.succeed(f"echo {shlex.quote(json.dumps(packet))} | arbor-registry-manager-adapter"))
        assert response["status"] == "accepted", response
        return response

    def apply(action, alias="arbor-proof"):
        op = "credentials/" + action
        preview = call("credentials/inspect", action=op, credentialId=alias)
        call(op, credentialId=alias, requestId=uuid.uuid4().hex, expectedRevision=preview["revision"])
        return call("credentials/inspect", credentialId=alias)

    call("identity/init-self", nodeId="r640-0", domain="nix-arbor-live-v1")
    record = "/var/lib/arbor-bao-proof/verifier.json"
    assert not apply("generate", "external")["rotationPending"]
    assert apply("rotate", "external")["rotationPending"]
    machine.fail(f"test -e {record}")
    machine.succeed("test-unrouted && test-unrouted 2")
    assert len(call("credentials/list")["credentials"]) == 1
    assert not apply("generate")["rotationPending"]
    source = machine.succeed(f"jq -er .source {record}").strip()
    def read(version: int) -> str:
        return f"arbor-bao-local read {source} {version} 3>&1 >/dev/null"
    def deliver(version: int) -> str:
        return read(version) + f" | arbor-bao-local deliver arbor-bao-proof {version-1} send{version} $(( $(date +%s) + 300 )) 3<&0"
    machine.fail(deliver(1))
    machine.succeed("install -d -m 0755 /run/arbor-clock && touch /run/arbor-clock/trusted")
    machine.succeed(deliver(1))
    machine.succeed("systemctl is-active arbor-bao-proof")
    machine.succeed("test-unrouted 3")
    assert len(call("credentials/list")["credentials"]) == 2
    rotated = apply("rotate")
    assert rotated["sourceVersion"] == 2 and not rotated["rotationPending"]
    verifier = json.loads(machine.succeed("cat /etc/arbor-issuer-hooks.json"))["arbor-proof"]
    check = f" | {verifier} check"
    machine.fail(read(1) + check)
    machine.succeed(read(2) + check)
    machine.succeed(deliver(2))
    machine.succeed("systemctl is-active arbor-bao-proof")
    view = call("delivery/projection")
    assert view["deliveries"] == [] and view["relationships"] == []
    machine.fail("su -s /bin/sh ash -c 'test -r /run/credentials/arbor-bao-proof.service/arbor'")
    machine.succeed("systemctl start arbor-clock && test ! -e /run/arbor-clock/trusted")
    machine.wait_until_succeeds("! systemctl is-active arbor-bao-proof")
    machine.succeed("arbor-bao-local disable arbor-bao-proof 2 withdraw")
    machine.succeed("test ! -e /run/arbor-bao-local/live-arbor-bao-proof")
  '';
}
