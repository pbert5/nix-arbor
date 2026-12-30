{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "arbor-security-audits";
  globalTimeout = 600;
  nodes.machine = { config, lib, ... }: {
    options.arbor.machine.profiles = lib.mkOption { default = [ "server" ]; };
    config = lib.mkMerge [
      {
        services.openssh.enable = true;
        virtualisation.memorySize = 2048;
        environment.systemPackages =
          let
            checks = import ../../config/services/observability-security.nix {
              inherit lib;
              address = "127.0.0.1";
              remote = false;
            };
          in
          map (name: pkgs.writeShellScriptBin "check-${name}" (checks.${name} { inherit pkgs; })) [
            "auditd"
            "vulnix"
            "lynis"
          ]
          ++ [
            (pkgs.writeShellScriptBin "audit-counts" (builtins.readFile ../../config/services/audit-counts.sh))
          ];
      }
      (import ../../config/modules/security-audits.nix {
        inherit config lib;
        pkgs = pkgs // {
          vulnix = pkgs.writeShellScriptBin "vulnix" ''
            test "$1 $2" = "--system --json" || exit 3
            case "$(cat /run/result)" in
              empty) echo '[]' ;;
              match) echo '[{"affected_by":["CVE-fixture"]}]'; exit 2 ;;
              *) echo 'invalid'; exit 2 ;;
            esac
          '';
        };
      })
    ];
  };
  testScript = ''
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("auditd.service")
    machine.succeed("check-auditd")
    machine.succeed("systemctl is-active audit-rules-nixos.service && auditctl -l | grep arbor-privilege")
    for syscall in ["setuid32", "setreuid32", "setresuid32"]:
        machine.succeed(f"auditctl -l | grep arbor-privilege | grep {syscall}")
    machine.succeed("touch /etc/ssh/audit-test")
    machine.wait_until_succeeds("ausearch -k arbor-ssh | grep audit-test")
    machine.succeed("systemctl start arbor-lynis && grep '^report_datetime_end=' /var/lib/arbor-lynis/report")
    machine.succeed("check-lynis")
    scan = "systemctl start arbor-vulnix"
    report = "/var/lib/arbor-vulnix/report"
    machine.succeed("echo empty >/run/result && " + scan + " && grep -Fx '[]' " + report)
    machine.succeed("echo match >/run/result && " + scan + " && grep CVE-fixture " + report)
    machine.succeed("check-vulnix && RUNTIME_DIRECTORY=/run audit-counts")
    machine.succeed("""grep -Fx 'arbor_audit_findings{check="vulnix"} 1' /run/audits.prom""")
    machine.succeed("test $(wc -l </run/audits.prom) -eq 2")
    machine.fail("grep CVE /run/audits.prom")
    machine.succeed("touch -d '9 days ago' " + report)
    machine.fail("check-vulnix")
    machine.succeed("touch " + report)
    machine.fail("echo broken >/run/result && " + scan)
    machine.fail("check-vulnix")
    machine.succeed("grep CVE-fixture " + report)
    machine.succeed("systemctl reset-failed arbor-vulnix")
    machine.fail("check-vulnix")
    machine.succeed("RUNTIME_DIRECTORY=/run audit-counts")
    machine.fail("grep vulnix /run/audits.prom")
    machine.succeed("echo empty >/run/result && " + scan + " && check-vulnix")
    machine.fail("su -s /bin/sh nobody -c 'cat /var/lib/arbor-lynis/report'")
    machine.fail("su -s /bin/sh nobody -c 'cat /var/lib/arbor-vulnix/report'")
  '';
}
