{ pkgs, manager }:
let
  python = "${pkgs.python3}/bin/python3";
  terminalPython = "${
    manager.inputs.nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.python3.withPackages (ps: [
      ps.pyte
    ])
  }/bin/python3";
  fixture = "${manager}/tests/fixtures/installed-runtime-v1.json";
  simulatedAdapter = pkgs.writeShellScriptBin "arbor-registry-manager-adapter" ''
    exec ${python} ${./adapter.py} ${fixture} "$@"
  '';
  launchers = ../../tools/arbor/tuis;
in
pkgs.testers.runNixOSTest {
  name = "arbor-installed-tuis-simulated";
  nodes.machine =
    { lib, ... }:
    {
      imports = [
        (import ../../modules/arbor-installed-tools.nix { inherit manager; })
      ];
      options.cluster.registry.runtime = {
        enable = lib.mkEnableOption "simulate the Registry adapter";
        runtimePackage = lib.mkOption { type = lib.types.package; };
      };
      config = {
        nix.enable = false;
        virtualisation.vlans = [ ];
        virtualisation.restrictNetwork = true;
        arbor.installedTools = {
          enable = true;
          revision = "fixture-revision";
          inventory = {
            issuer = {
              system = "x86_64-linux";
              children = [ "recipient" ];
              secret = "sealed-test-inventory-value";
            };
            recipient.system = "aarch64-linux";
            isolated.system = "x86_64-linux";
            fourth-node.system = "aarch64-linux";
          };
        };
        cluster.registry.runtime = {
          enable = true;
          runtimePackage = simulatedAdapter;
        };
        systemd.tmpfiles.rules = [ "d /run/arbor-tui-fixture 0750 arbor-registry arbor-registry -" ];
        security.sudo.extraConfig = ''
          Defaults passprompt="[arbor-test] Password: "
        '';
        users.groups.arbor-registry = { };
        users.users = {
          arbor-registry = {
            isSystemUser = true;
            group = "arbor-registry";
          };
          viewer = {
            isNormalUser = true;
            initialPassword = "arbor-test-password";
          };
          operator = {
            isNormalUser = true;
            initialPassword = "arbor-test-password";
            extraGroups = [ "arbor-operators" ];
          };
        };
      };
    };
  testScript = ''
    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.fail("command -v nix")
    machine.fail("grep -q sealed-test-inventory-value /etc/arbor/tui/inventory.json")
    runner = "${pkgs.util-linux}/bin/runuser -u"
    terminal = "${terminalPython} ${./installed.py}"
    machine.succeed(f"{runner} viewer -- {terminal} viewer ${launchers}")
    machine.succeed("touch /tmp/arbor-tui-unavailable")
    machine.succeed(f"{runner} viewer -- {terminal} offline ${launchers}")
    machine.succeed("rm /tmp/arbor-tui-unavailable")
    machine.succeed("touch /tmp/arbor-tui-incompatible")
    machine.succeed(f"{runner} operator -- {terminal} incompatible ${launchers}")
    machine.succeed("rm /tmp/arbor-tui-incompatible")
    machine.succeed(f"{runner} operator -- {terminal} operator ${launchers}")
    machine.succeed("grep -qx 'credentials/rotate synthetic-key' /run/arbor-tui-fixture/mutations")
    machine.fail("grep -q 'stale' /run/arbor-tui-fixture/mutations")
    machine.succeed("test $(grep -c '^credentials/list$' /run/arbor-tui-fixture/calls) = 1")
    machine.succeed("test $(grep -c '^credentials/generate ' /run/arbor-tui-fixture/mutations) = 1")
    machine.succeed(f"printf '1\\nq\\n' | timeout 15 ${pkgs.util-linux}/bin/setsid --wait {runner} operator -- arbor-admin | grep 'Authentication denied or expired'")
    rules = machine.succeed("grep arbor-tui-authorized-adapter /etc/sudoers")
    helper = rules.split()[-2]
    machine.succeed(f"{runner} operator -- {terminal} policy {helper}")
  '';
}
