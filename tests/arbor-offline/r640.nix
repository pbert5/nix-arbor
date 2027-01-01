{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "arbor-r640-bao";
  defaults = import ./offline.nix;
  nodes.machine = { lib, ... }: {
    imports = [
      ({ config, ... }: import ../../modules/profiles/r640-bao.nix { inherit config pkgs inputs; })
    ];
    networking.hostName = lib.mkForce "r640-0";
    system.stateVersion = "26.05";
    users.users.ash = {
      isNormalUser = true;
      extraGroups = [ "wheel" ];
    };
    environment.systemPackages = [ pkgs.jq ];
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
    machine.succeed("arbor-bao-init-custody $(cat /run/pub)")
    machine.fail("arbor-bao-init-custody $(cat /run/pub)")
    machine.fail("age -d -i /run/key3 /run/arbor-bao-custody/share-1.age >/dev/null")
    for i in (1, 2):
        machine.succeed(f"age -d -i /run/key{i} /run/arbor-bao-custody/share-{i}.age | arbor-bao-local unseal 3<&0 </dev/null")
    machine.wait_until_succeeds("arbor-bao-local health | grep initialized")
    machine.wait_until_succeeds("age -d -i /run/key4 /run/arbor-bao-custody/bootstrap.age | arbor-bao-local bootstrap 3<&0 </dev/null")
    machine.succeed("arbor-bao-local health | grep ready")
    machine.succeed("arbor-bao-local generate arbor-proof 0 create")
    def read(version: int) -> str:
        return f"arbor-bao-local read arbor-proof {version} 3>&1 >/dev/null"
    def deliver(version: int) -> str:
        return read(version) + f" | arbor-bao-local deliver arbor-bao-proof {version-1} send{version} $(( $(date +%s) + 300 )) 3<&0"
    machine.fail(deliver(1))
    machine.succeed("install -d -m 0755 /run/arbor-clock && touch /run/arbor-clock/trusted")
    for version in (1, 2):
        if version == 2:
            machine.succeed("arbor-bao-local generate arbor-proof 1 rotate")
        machine.succeed(read(version) + " | htpasswd -ciB /run/arbor-bao-proof/next proof && chgrp arbor-bao-proof /run/arbor-bao-proof/next && chmod 0640 /run/arbor-bao-proof/next && mv /run/arbor-bao-proof/{next,htpasswd}")
        if version == 2:
            machine.fail(read(1) + " | htpasswd -vi /run/arbor-bao-proof/htpasswd proof")
        machine.succeed(deliver(version))
        machine.succeed("systemctl is-active arbor-bao-proof")
    machine.fail("su -s /bin/sh ash -c 'test -r /run/credentials/arbor-bao-proof.service/arbor'")
    machine.succeed("systemctl start arbor-clock && test ! -e /run/arbor-clock/trusted")
    machine.wait_until_succeeds("! systemctl is-active arbor-bao-proof")
    machine.succeed("arbor-bao-local disable arbor-bao-proof 2 withdraw")
    machine.succeed("test ! -e /run/arbor-bao-local/live-arbor-bao-proof")
  '';
}
