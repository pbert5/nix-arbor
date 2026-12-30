let
  collector = "100.64.0.1";
  peer = "100.64.0.2";
  other = "100.64.0.3";
  overlay = address: {
    virtualisation.vlans = [ ];
    virtualisation.interfaces.tailscale0 = {
      vlan = 1;
      assignIP = false;
    };
    networking.interfaces.tailscale0.ipv4.addresses = [
      {
        inherit address;
        prefixLength = 24;
      }
    ];
  };
  scrapeTargets = [
    {
      url = "http://${peer}:8080/ready";
      route = "direct";
      service = "fixture";
    }
    {
      url = "http://app.arbor.test:8081/ready";
      route = "proxy";
      service = "fixture";
    }
    {
      url = "http://${peer}:8080/redirect";
      route = "direct";
      service = "redirect-ok";
      allowRedirect = true;
    }
    {
      url = "http://${peer}:8080/redirect";
      route = "direct";
      service = "redirect-fail";
    }
  ];
in
{
  name = "arbor-observability";
  defaults =
    { pkgs, ... }:
    {
      environment.systemPackages = with pkgs; [
        curl
        jq
        nftables
        openssl
      ];
    };

  nodes = {
    central =
      { lib, pkgs, ... }:
      {
        imports = [
          ../node.nix
          ../central.nix
          (overlay collector)
        ];
        virtualisation.memorySize = 2048;
        arbor.observability = {
          node.enable = true;
          central = {
            enable = true;
            nodeTargets = {
              central = "127.0.0.1:9100";
              monitored = "${peer}:9100";
            };
            expectedSecurityChecks.monitored = [
              "healthy"
              "failed"
              "waiting"
              "unknown"
              "missing"
            ];
            probes = map (probe: { host = "monitored"; } // probe) scrapeTargets;
            probeNameservers = [ "127.0.0.1" ];
          };
        };
        services.coredns = {
          enable = true;
          config = ''
            arbor.test:53 {
              bind 127.0.0.1
              hosts {
                ${peer} app.arbor.test
              }
            }
          '';
        };
        services.prometheus = {
          globalConfig = {
            scrape_interval = lib.mkForce "1s";
            evaluation_interval = lib.mkForce "1s";
            scrape_timeout = "1s";
          };
          ruleFiles = [
            (pkgs.writeText "arbor-test-rules.yml" (
              builtins.toJSON {
                groups = [
                  {
                    name = "vm";
                    rules = [
                      {
                        alert = "VMProbeFailure";
                        expr = ''probe_success{service="redirect-fail"} == 0'';
                      }
                    ];
                  }
                ];
              }
            ))
          ];
        };
        systemd.services.grafana.serviceConfig.Restart = lib.mkForce "no";
      };

    monitored = { pkgs, ... }: {
      imports = [
        ../node.nix
        (overlay peer)
      ];
      arbor.observability.node = {
        enable = true;
        securityChecks = {
          healthy = pkgs.writeShellScript "healthy" "exit 0";
          failed = pkgs.writeShellScript "failed" "exit 1";
          waiting = pkgs.writeShellScript "waiting" "exit 3";
          unknown = pkgs.writeShellScript "unknown" "exit 2";
        };
        remote = {
          address = peer;
          collectorAddress = collector;
        };
      };
      networking.firewall.interfaces.tailscale0.allowedTCPPorts = [
        8080
        8081
      ];
      services.nginx = {
        enable = true;
        virtualHosts = {
          fixture = {
            listen = [
              {
                addr = peer;
                port = 8080;
              }
              {
                addr = "127.0.0.1";
                port = 8080;
              }
            ];
            locations = {
              "/ready".return = 200;
              "/redirect".return = "302 /failure";
            };
          };
          "app.arbor.test" = {
            listen = [
              {
                addr = peer;
                port = 8081;
              }
            ];
            locations."/".proxyPass = "http://127.0.0.1:8080";
          };
        };
      };
    };
  };

  testScript = ''
    from shlex import quote

    start_all()
    for unit in (
        "prometheus.service",
        "prometheus-blackbox-exporter.service",
        "prometheus-node-exporter.service",
        "alertmanager.service",
        "coredns.service",
    ):
        central.wait_for_unit(unit)
    monitored.wait_for_unit("prometheus-node-exporter.service")
    monitored.wait_for_unit("nginx.service")

    with subtest("Node Exporter is reachable only from the collector"):
        metrics = "http://${peer}:9100/metrics"
        central.wait_until_succeeds(f"curl -fsS --connect-timeout 2 {metrics} | grep '^node_cpu_seconds_total' >/dev/null", timeout=30)
        central.succeed("ip addr add ${other}/32 dev tailscale0")
        central.fail(f"curl -fsS --connect-timeout 2 --interface ${other} {metrics}")
        monitored.fail("curl -fsS --connect-timeout 2 http://127.0.0.1:9100/metrics")
        monitored.succeed(
            "ip link add lan0 type veth peer name client0",
            "ip netns add lan-client",
            "ip link set client0 netns lan-client",
            "ip addr add 192.0.2.1/24 dev lan0",
            "ip link set lan0 up",
            "ip -n lan-client addr add 192.0.2.2/24 dev client0",
            "ip -n lan-client addr add ${collector}/32 dev client0",
            "ip -n lan-client link set client0 up",
            "ip -n lan-client route add ${peer}/32 via 192.0.2.1 src ${collector}",
        )
        # The drop counter proves this packet reached the guard before reverse-path filtering.
        drop_count = (
            "nft -j list chain inet arbor_node_exporter ingress | "
            "jq '.nftables[].rule?.expr[]? | select(has(\"counter\")) | .counter.packets'"
        )
        before = int(monitored.succeed(drop_count))
        monitored.fail(f"ip netns exec lan-client curl -fsS --connect-timeout 2 {metrics}")
        assert int(monitored.succeed(drop_count)) > before
        monitored.succeed("systemctl restart arbor-node-exporter-firewall.service")
        monitored.wait_for_unit("prometheus-node-exporter.service")
        central.wait_until_succeeds(f"curl -fsS {metrics} >/dev/null")
        central.fail(f"curl -fsS --connect-timeout 2 --interface ${other} {metrics}")

    with subtest("Prometheus collects both nodes and HTTP routes and delivers alerts"):
        def value(query, expected):
            central.wait_until_succeeds(
                "curl -fsS -G http://127.0.0.1:9090/api/v1/query "
                f"--data-urlencode {quote('query=' + query)} | "
                f"jq -e '.data.result[0].value[1] == \"{expected}\"'"
            )

        for host in ("central", "monitored"):
            value(f'up{{job="node",instance="{host}"}}', "1")
        for route in ("direct", "proxy"):
            value(f'probe_success{{service="fixture",route="{route}"}}', "1")
        value('probe_success{service="redirect-ok"}', "1")
        value('probe_success{service="redirect-fail"}', "0")
        central.wait_until_succeeds(
            "curl -fsS http://127.0.0.1:9093/api/v2/alerts | "
            "jq -e 'any(.[]; .labels.alertname == \"VMProbeFailure\")'"
        )
        central.succeed(
            "curl -fsS http://127.0.0.1:9090/api/v1/rules | "
            "jq -e 'any(.data.groups[].rules[]; .name == \"ServiceProbeFailed\")'"
        )

    with subtest("Grafana requires runtime credentials and provisions dashboards"):
        central.wait_until_succeeds("systemctl is-failed grafana.service")
        central.fail("curl -fsS --connect-timeout 2 http://127.0.0.1:3200/api/health")
        central.succeed(
            "install -d -m 0700 /var/lib/arbor-observability",
            "umask 077; printf admin > /var/lib/arbor-observability/grafana-admin-password",
            "umask 077; openssl rand -hex 32 > /var/lib/arbor-observability/grafana-secret-key",
        )
        central.fail("systemctl start grafana.service")
        central.succeed("printf '\\302\\240admin\\302\\240' > /var/lib/arbor-observability/grafana-admin-password")
        central.fail("systemctl start grafana.service")
        central.succeed(
            "umask 077; openssl rand -hex 32 > /var/lib/arbor-observability/grafana-admin-password",
            "umask 077; printf 'machine 127.0.0.1 login admin password %s\n' "
            '"$(cat /var/lib/arbor-observability/grafana-admin-password)" > /run/grafana.netrc',
            "systemctl start grafana.service",
        )
        central.wait_until_succeeds("curl -fsS http://127.0.0.1:3200/api/health")
        central.fail("curl -fsS http://127.0.0.1:3200/api/datasources")
        auth = "curl -fsS --netrc-file /run/grafana.netrc http://127.0.0.1:3200"
        central.succeed(
            f"{auth}/api/datasources/uid/arbor-prometheus | jq -e '.url == \"http://127.0.0.1:9090\"'",
        )
        for uid in ("arbor-hosts", "arbor-http"):
            central.succeed(f"{auth}/api/dashboards/uid/{uid} | jq -e '.dashboard.panels | length == 4'")
        central.succeed(f"{auth}/api/dashboards/uid/arbor-security | jq -e '.dashboard.panels | length == 3'")

    with subtest("Security checks distinguish failures from missing and stale telemetry"):
        timer = "arbor-security-observability.timer"
        sampler = "arbor-security-observability.service"
        samples = "/run/arbor-security-observability/security.prom"
        monitored.wait_for_unit(timer)
        monitored.succeed(f"systemctl stop {timer}", f"systemctl start {sampler}")
        for check, status in (("healthy", "1"), ("failed", "0"), ("waiting", "2"), ("missing", "-1"), ("unknown", "-1")):
            value(f'arbor_security_check_state{{instance="monitored",check="{check}"}}', status)
        monitored.succeed(f"sed -i '/^arbor_security_check_timestamp_seconds/s/ [0-9]*$/ 1/' {samples}")
        value('arbor_security_check_state{instance="monitored",check="healthy"}', "-1")
        monitored.succeed(f"systemctl start {sampler}")
        value('arbor_security_check_state{instance="monitored",check="healthy"}', "1")
        for name in ("SecurityControlFailed", "SecurityTelemetryMissing"):
            central.wait_until_succeeds(
                "curl -fsS http://127.0.0.1:9090/api/v1/alerts | "
                f"jq -e 'any(.data.alerts[]; .labels.alertname == \"{name}\" and .state == \"pending\")'",
                timeout=30,
            )
        central.succeed("curl -fsS http://127.0.0.1:9090/api/v1/alerts | jq -e 'all(.data.alerts[]; .labels.check != \"waiting\")'")

    with subtest("Monitoring backends have loopback listeners and Alertmanager has no cluster listener"):
        for port in (3200, 9090, 9093, 9100, 9115):
            central.succeed(f"test \"$(ss -Hln 'sport = :{port}' | awk '{{print $5}}' | sort -u)\" = '127.0.0.1:{port}'")
            monitored.fail(f"curl -sS -o /dev/null --connect-timeout 2 http://${collector}:{port}/")
        central.succeed("test -z \"$(ss -Hln 'sport = :9094')\"")
  '';
}
