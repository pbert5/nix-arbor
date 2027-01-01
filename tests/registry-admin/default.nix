{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "arbor-registry-web";
  defaults = import ../arbor-offline/offline.nix;
  nodes.machine = { lib, ... }: {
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
      ({ config, ... }: import ../../apps/registry-admin { inherit config lib pkgs; })
    ];
    options.arbor.services.identity = lib.mkOption {
      type = lib.types.attrs;
      default = {
        enable = true;
        webSSO = true;
        homepageOnly = false;
      };
    };
    config = {
      networking.hostName = lib.mkForce "r640-0";
      system.switch.enable = true;
      boot.loader.grub.enable = false;
      system.stateVersion = "26.05";
      users.users.ash = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
      };
      users.users.nginx = {
        isSystemUser = true;
        group = "nginx";
      };
      users.groups.nginx = { };
      environment.systemPackages = [ pkgs.jq ];
      cluster.registry.runtime = {
        stateDirectory = "arbor-registry-canary-v1";
        transportStateDirectory = "arbor-registry-transport-canary-v1";
        bootstrapAuthoritiesFile = "/var/lib/arbor-registry-canary-v1/bootstrap-authorities.json";
        transportRealmId = "nix-arbor-live-v1";
        transportProtocolEpoch = 1;
        transportListen = [ ];
        transportBootstrapPeers = [ ];
      };
      systemd.services.arbor-runtime-status.enable = false;
      systemd.timers.arbor-runtime-status.enable = false;
      systemd.timers.arbor-clock.wantedBy = lib.mkForce [ ];
      # Real outpost and passkey verification are covered by authentik-mfa.sh.
      systemd.services."arbor-registry-verify@".serviceConfig.ExecStart = lib.mkForce (
        pkgs.writeShellScript "fixture-auth" ''
          read -r packet
          printf '%s\n' '{"ok":true,"result":true}'
        ''
      );
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("arbor-registry-web.socket")
    machine.wait_for_unit("arbor-registry.service")
    machine.wait_for_file("/run/arbor-registry/registry.sock")
    machine.fail("runuser -u ash -- test -w /run/arbor-registry-web.sock")
    machine.fail("runuser -u nginx -- test -w /run/arbor-registry-broker.sock")
    machine.fail("runuser -u arbor-registry-web -- test -r /run/arbor-registry/socket-token")
    web = "runuser -u nginx -- ${pkgs.python3}/bin/python3 ${./guest.py}"
    machine.succeed(web)
    for action in ("status", "inspect", "summary"):
        machine.succeed(f"bash ${../../tools/arbor/registry/_host.sh} {action} r640-0 local")

    custody = "/var/lib/arbor-bao-custody"
    vault = f"{custody}/vault.cred"
    switch = "/run/current-system/bin/switch-to-configuration switch"
    cluster_id = "jq -er . /var/lib/arbor-bao-local/cluster"
    ready = "arbor-bao-local health | jq -e '.state == \"ready\"'"
    machine.succeed(f"test ! -e {vault}")
    machine.succeed(switch)
    machine.wait_for_unit("arbor-bao-bootstrap.service")
    machine.succeed(ready)
    cluster = machine.succeed(cluster_id)
    machine.succeed(f"test $(stat -c %u:%a {custody}) = 0:700")
    machine.succeed(f"test $(stat -c %u:%a {vault}) = 0:600")
    machine.fail(f"runuser -u ash -- test -r {vault}")
    # Keep the decrypted shares inside the guest and out of the test log.
    machine.succeed(
        f"systemd-creds decrypt --name=arbor-bao-vault {vault} - | "
        "jq -e 'keys == [\"keys_base64\"] and (.keys_base64 | "
        "type == \"array\" and length == 3 and all(.[]; type == \"string\" and length > 0))' >/dev/null"
    )
    machine.succeed(web + " credentials")
    machine.succeed("systemctl restart arbor-registry.service")
    machine.wait_for_file("/run/arbor-registry/registry.sock")
    machine.succeed(web + " readback")

    def check_recovery() -> None:
        machine.wait_for_unit("arbor-bao-bootstrap.service")
        machine.succeed(ready)
        assert machine.succeed(cluster_id) == cluster
        machine.wait_for_unit("arbor-registry-web.socket")
        machine.wait_for_file("/run/arbor-registry/registry.sock")
        machine.succeed(web + " readback")

    machine.succeed(switch)
    check_recovery()
    machine.succeed("systemctl restart arbor-bao.service")
    check_recovery()
    machine.shutdown()
    machine.start()
    machine.wait_for_unit("multi-user.target")
    check_recovery()

    # Neither missing nor corrupt custody may cause a replacement cluster.
    machine.succeed(f"mv {vault} /root/saved.cred")
    for corrupt in (False, True):
        if corrupt:
            machine.succeed(f"umask 077; echo corrupt > {vault}")
        machine.succeed("systemctl restart arbor-bao.service")
        machine.wait_until_succeeds("systemctl is-failed arbor-bao-bootstrap.service")
        machine.succeed("arbor-bao-local health | jq -e '.state == \"sealed\"'")
        assert machine.succeed(cluster_id) == cluster
        machine.succeed(f"grep -qx corrupt {vault}" if corrupt else f"test ! -e {vault}")
    machine.succeed(f"mv /root/saved.cred {vault}")
    machine.succeed("systemctl restart arbor-bao-bootstrap.service")
    check_recovery()
  '';
}
