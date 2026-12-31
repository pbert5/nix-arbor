{ pkgs }:
let
  credentials = "/var/lib/crowdsec/data/arbor-console.yaml";
  # Keep Central API and Hub calls inside the VM. Exercise the packaged
  # operator command, NixOS setup, service identities and real Node Exporter.
  fixture = pkgs.writeShellScriptBin "cscli" ''
    set -eu
    test "$(id -un)" = crowdsec
    case "$*" in
      "hub update"|"collections install crowdsecurity/linux"|"machines add "*) exit 0 ;;
      "capi register --file ${credentials}.pending")
        grep -Fxq '{}' "$4"
        printf 'fixture' > "$4"
        exit 0 ;;
    esac
    if test "$1" = -c; then
      grep -Fq 'credentials_path: ${credentials}.pending' "$2.local"
      grep -Fxq fixture ${credentials}.pending
      shift 2
    else
      grep -Fxq fixture ${credentials}
    fi
    case "$*" in
      "console enroll --quick --name machine --disable all") echo "Browser link" ;;
      "console status -o json")
        if test -e /run/approved; then approved=true; else approved=false; fi
        echo "{\"console\":{\"authenticated\":true,\"enrolled\":$approved}}" ;;
      *) exit 1 ;;
    esac
  '';
  metrics = pkgs.writeTextDir "metrics" ''
    cs_alerts{reason="private"} 2
    cs_parser_hits_ok_total 43
  '';
in
pkgs.testers.runNixOSTest {
  name = "arbor-crowdsec";
  globalTimeout = 300;
  nodes.machine = { lib, ... }: {
    imports = [
      ../../config/modules/crowdsec.nix
      ../../config/services/grafana-appdata.nix
      ../../components/arbor-observability/node.nix
    ];
    options.arbor.services = lib.mkOption { type = lib.types.attrs; };
    config = {
      arbor.services = {
        snapshot.services = { };
        homepage.enable = false;
      };
      arbor.observability.node.enable = true;
      services.openssh.enable = true;
      services.crowdsec.package = pkgs.symlinkJoin {
        name = "crowdsec-fixture";
        paths = [
          fixture
          pkgs.crowdsec
        ];
      };
      systemd.services.crowdsec.serviceConfig = {
        ExecStartPre = lib.mkForce (
          pkgs.writeShellScript "check-online-start" ''
            test ! -e /run/reject-online || grep -Fxq '{}' ${credentials}
          ''
        );
        Type = lib.mkForce "simple";
        ExecStart = lib.mkForce "${pkgs.python3}/bin/python -m http.server 6060 --bind 127.0.0.1 --directory ${metrics}";
      };
    };
  };
  testScript = ''
    machine.start()
    machine.wait_for_unit("crowdsec.service")
    machine.wait_for_open_port(6060)
    machine.succeed("systemctl start crowdsec-setup arbor-appdata")
    machine.wait_for_unit("prometheus-node-exporter.service")
    machine.succeed("curl -fsS localhost:9100/metrics > /tmp/sample")
    machine.succeed("grep -Fx 'arbor_cs_alerts 2' /tmp/sample")
    machine.succeed("grep -Fx 'arbor_cs_parser_hits_ok_total 43' /tmp/sample")
    machine.succeed("grep -Fx 'node_textfile_scrape_error 0' /tmp/sample")
    machine.succeed("runuser -u crowdsec -- ${pkgs.crowdsec}/bin/cscli console status -o json | ${pkgs.jq}/bin/jq -e '.console.registered == false'")
    machine.succeed("arbor-crowdsec status | grep 'local only'")
    machine.fail("arbor-crowdsec finish")
    for _ in range(2):
        machine.succeed("arbor-crowdsec enroll | grep 'Browser link'")
    machine.fail("arbor-crowdsec finish")
    machine.succeed("grep -Fx '{}' ${credentials}")
    machine.succeed("touch /run/approved /run/reject-online")
    machine.fail("arbor-crowdsec finish")
    machine.succeed("systemctl is-active crowdsec && grep -Fx '{}' ${credentials}")
    machine.succeed("unlink /run/reject-online && arbor-crowdsec finish")
    machine.succeed("systemd-tmpfiles --create --prefix=${credentials}")
    machine.succeed("grep -Fx fixture ${credentials}")
    machine.succeed("stat -c '%U %a' ${credentials} | grep -Fx 'crowdsec 600'")
    machine.succeed("grep -Fx '{}' ${credentials}.pending")
    machine.succeed("systemctl stop crowdsec && systemctl reset-failed crowdsec crowdsec-setup")
    machine.succeed("arbor-crowdsec finish && systemctl is-active crowdsec")
    machine.succeed("unlink /run/approved && arbor-crowdsec pause")
    machine.succeed("systemctl stop crowdsec && arbor-crowdsec pause && systemctl is-active crowdsec")
    machine.succeed("grep -Fx fixture ${credentials}.pending")
    machine.succeed("grep -Fx '{}' ${credentials}")
  '';
}
