{ pkgs, inputs }:
pkgs.testers.runNixOSTest {
  name = "arbor-registry-web";
  defaults = import ../arbor-offline/offline.nix;
  nodes.machine = { lib, ... }: {
    imports = [
      ({ config, ... }: import ../../modules/profiles/r640-bao.nix { inherit config pkgs inputs; })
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
      cluster.registry.runtime.transportRealmId = "arbor-test";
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
    machine.succeed("runuser -u nginx -- ${pkgs.python3}/bin/python3 ${./guest.py}")
  '';
}
