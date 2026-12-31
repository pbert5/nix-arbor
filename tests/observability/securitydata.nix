{ pkgs }:
let
  guard = import ../../config/services/guard.nix {
    inherit (pkgs) lib;
    tcp = [ 80 ];
    udp = [ 53 ];
  };
  fixture = pkgs.writeShellScript "security-fixture" ''
    echo 'SENSITIVE' >&2
    case "$*" in
      "-T -f /etc/ssh/sshd_config")
        echo "hostkey SENSITIVE"
        echo "PubkeyAuthentication yes"
        echo "passwordauthentication yes"
        echo "kbdinteractiveauthentication no"
        echo "PermitRootLogin without-password"
        ;;
      "-S INPUT")
        echo "-P INPUT ACCEPT"
        echo "-A INPUT -s 192.0.2.1 -j nixos-fw"
        if [[ $0 == */iptables ]]; then echo "-A INPUT -j nixos-fw"; fi
        ;;
      "-nvxL nixos-fw-refuse")
        echo "99 80 LOG all --"
        echo "3 40 REJECT tcp --"
        echo "7 80 DROP all --"
        ;;
      "-j list chain inet arbor_services ingress")
        echo '{"nftables":[{"rule":{"expr":[{"counter":{"packets":1}},{"return":null}]}},{"rule":{"expr":[{"counter":{"packets":3}},{"drop":null}]}},{"rule":{"expr":[{"counter":{"packets":6}},{"drop":null}]}}]}'
        ;;
      "-j list chain inet arbor_node_exporter ingress")
        echo '{"nftables":[{"rule":{"expr":[{"counter":{"packets":4}},{"drop":null}]}}]}'
        ;;
      "-s")
        echo "backlog_limit 8192"
        echo "backlog 0"
        echo "lost 2"
        echo "pid 123456"
        ;;
      *) exit 1 ;;
    esac
  '';
in
assert pkgs.lib.count (pkgs.lib.hasInfix "counter drop") (pkgs.lib.splitString "\n" guard) == 4;
pkgs.runCommand "grafana-securitydata" { } ''
  export RUNTIME_DIRECTORY="$PWD"
  mkdir bin
  for tool in sshd iptables ip6tables nft auditctl; do ln -s ${fixture} bin/$tool; done
  collect() {
    PATH="$PWD/bin" ${pkgs.python3}/bin/python3 -I ${../../config/services/grafana-securitydata.py} "$@" 2>errors
    test ! -s errors
    test "$(stat -c %a controls.prom)" = 644
    if grep -E 'SENSITIVE|192\.0\.2\.1| 123456$' controls.prom; then exit 1; fi
    ${pkgs.prometheus.cli}/bin/promtool check metrics <controls.prom
  }
  collect --ipv6 --remote
  grep '^arbor_' controls.prom | grep -v timestamp >actual
  diff -u - actual <<'EXPECTED'
  arbor_ssh_policy_pass{rule="pubkey"} 1
  arbor_ssh_policy_pass{rule="password"} 0
  arbor_ssh_policy_pass{rule="keyboard_interactive"} 1
  arbor_ssh_policy_pass{rule="root_password"} 1
  arbor_firewall_jump_present{family="ipv4"} 1
  arbor_firewall_jump_present{family="ipv6"} 0
  arbor_firewall_refused_packets_total{family="ipv4"} 10
  arbor_firewall_refused_packets_total{family="ipv6"} 10
  arbor_ingress_dropped_packets_total{guard="services"} 9
  arbor_ingress_dropped_packets_total{guard="node_exporter"} 4
  arbor_audit_backlog 0
  arbor_audit_backlog_limit 8192
  arbor_audit_lost_total 2
  EXPECTED
  rm bin/sshd bin/nft
  collect
  if grep -E '^arbor_(ssh|ingress)|ipv6' controls.prom; then exit 1; fi
  grep '^arbor_audit_backlog 0$' controls.prom
  grep -E '^arbor_security_metrics_sample_timestamp_seconds [0-9]+$' controls.prom
  touch "$out"
''
