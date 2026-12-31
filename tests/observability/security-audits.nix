{ pkgs }:
pkgs.testers.runNixOSTest {
  name = "arbor-security-audits";
  globalTimeout = 600;
  nodes.machine = { config, lib, ... }: {
    imports = [
      ../../components/arbor-observability/node.nix
      ../../config/services/grafana-securitydata.nix
    ];
    options.arbor.machine.profiles = lib.mkOption { default = [ "server" ]; };
    config = lib.mkMerge [
      {
        services.openssh.enable = true;
        arbor.observability.node.enable = true;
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
              match)
                echo '[
                  {"affected_by":["CVE-fixture","B","C","D","E"],
                   "cvssv3_basescore":{"CVE-fixture":9,"B":7,"C":4,"D":3.9,"masked":10}},
                  {"affected_by":["CVE-fixture"],"cvssv3_basescore":{"CVE-fixture":6}}
                ]'
                exit 2 ;;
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
    machine.wait_for_unit("prometheus-node-exporter.service")
    machine.wait_for_unit("sshd.service")
    machine.succeed("systemctl start arbor-security-metrics.service")
    machine.succeed("curl -fsS http://127.0.0.1:9100/metrics > /run/exported-metrics")
    for metric in ("arbor_ssh_policy_pass", "arbor_audit_backlog", "arbor_audit_lost_total", "arbor_firewall_jump_present"):
        machine.succeed(f"grep -q '^{metric}[{{ ]' /run/exported-metrics")
    machine.succeed("grep -Fx 'node_textfile_scrape_error 0' /run/exported-metrics")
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
    collect = "RUNTIME_DIRECTORY=/run audit-counts"
    def samples():
        return set(machine.succeed(collect + " && cat /run/audits.prom").splitlines())

    assert 'arbor_vulnix_cves{check="vulnix"} 0' in samples()
    machine.succeed("echo match >/run/result && " + scan + " && grep CVE-fixture " + report)
    machine.succeed("check-vulnix")
    metrics = samples()
    assert len(metrics) == 13, metrics
    assert 'arbor_audit_findings{check="vulnix"} 2' in metrics
    assert 'arbor_vulnix_cves{check="vulnix"} 5' in metrics
    for band in ["critical", "high", "medium", "low", "unknown"]:
        assert f'arbor_vulnix_cves_by_severity{{check="vulnix",severity="{band}"}} 1' in metrics
    for scanner in ["lynis", "vulnix"]:
        mtime = machine.succeed(f"stat -c %Y /var/lib/arbor-{scanner}/report").strip()
        assert f'arbor_audit_report_timestamp_seconds{{check="{scanner}"}} {mtime}' in metrics
    lynis = machine.succeed("cat /var/lib/arbor-lynis/report").splitlines()
    for metric, field in [("tests", "lynis_tests_done"), ("hardening_index", "hardening_index")]:
        value = next(line.split("=")[1] for line in lynis if line.startswith(field + "="))
        assert f'arbor_lynis_{metric}{{check="lynis"}} {int(value)}' in metrics
    suggestions = sum(line.startswith("suggestion[]=") for line in lynis)
    assert f'arbor_lynis_suggestions{{check="lynis"}} {suggestions}' in metrics
    machine.fail("grep -E 'CVE|masked|/nix/store' /run/audits.prom")
    for file in ["report", "count"]:
        path = "/var/lib/arbor-vulnix/" + file
        machine.succeed(f"mv {path} {path}.saved && ln -s {path}.saved {path}")
        assert not any("vulnix" in metric for metric in samples())
        machine.succeed(f"mv -Tf {path}.saved {path}")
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
