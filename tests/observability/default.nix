{
  config,
  lib,
  pkgs,
}:
let
  machines = config.flake.nixosConfigurations;
  central = machines.r640-0.config;
  monitored = machines.t320-0.config;
  flushingFirewall =
    (machines.t320-0.extendModules {
      modules = [
        {
          networking.nftables.enable = true;
          networking.nftables.flushRuleset = true;
        }
      ];
    }).config;
  snapshot = config.flake.lib.serviceInventory;
  grafana = snapshot.services.grafana;
  inherit (snapshot) hosts infrastructure;
  observability = central.arbor.observability.central;
  securityChecks = [
    "arbor-ingress-guard"
    "auditd"
    "clamav-staging-scan"
    "clamav-update"
    "crowdsec"
    "fail2ban-sshd"
    "host-firewall"
    "lynis"
    "ssh-key-only"
    "tailscale"
    "vulnix"
  ];
  monitoring = central.services.prometheus;
  probeEntries = lib.findFirst (job: job.job_name == "http-probe") null monitoring.scrapeConfigs;
  expected =
    (lib.count (s: s.direct) (builtins.attrValues snapshot.services))
    + (lib.count (s: s.dns.enable && s.proxy.enable) (builtins.attrValues snapshot.services))
    + (lib.length (builtins.attrNames snapshot.homepages));
  probe =
    service: route: url: allowRedirect:
    lib.any (
      target:
      target.service == service
      && target.route == route
      && target.url == url
      && target.allowRedirect == allowRedirect
    ) observability.probes;
  centralPorts = [
    grafana.port
    infrastructure.prometheus
    infrastructure.alertmanager
    infrastructure.blackbox
    infrastructure.nodeExporter
    infrastructure.homepageGrafanaWidget
  ];
  unexposed =
    host: ports:
    lib.all (
      port:
      !(lib.elem port host.networking.firewall.allowedTCPPorts)
      && !(lib.elem port host.networking.firewall.interfaces.tailscale0.allowedTCPPorts)
    ) ports;
in
assert lib.elem "observabilityCentral" central.arbor.machine.profiles;
assert lib.elem "observabilityNode" monitored.arbor.machine.profiles;
assert lib.all (
  cfg: !cfg.config.services.grafana.enable && !cfg.config.services.prometheus.enable
) (builtins.attrValues (removeAttrs machines [ "r640-0" ]));
assert
  observability.nodeTargets == {
    r640-0 = "127.0.0.1:${toString infrastructure.nodeExporter}";
    t320-0 = "${hosts.t320-0}:${toString infrastructure.nodeExporter}";
  };
assert
  observability.probeNameservers == [
    hosts.r640-0
    hosts.t320-0
  ];
assert
  observability.expectedSecurityChecks == {
    r640-0 = securityChecks;
    t320-0 = lib.sort builtins.lessThan (securityChecks ++ [ "node-exporter-ingress-guard" ]);
  };
assert lib.all
  (
    host:
    let
      c = machines.${host}.config;
    in
    builtins.attrNames c.arbor.observability.node.securityChecks
    == observability.expectedSecurityChecks.${host}
    && c.systemd.timers.arbor-security-observability.wantedBy == [ "timers.target" ]
    && c.services.crowdsec.enable
    && c.services.crowdsec.settings.config.prometheus.listen_addr == "127.0.0.1"
    && c.services.fail2ban.jails.sshd.enabled
    && c.services.clamav.updater.enable
  )
  [
    "r640-0"
    "t320-0"
  ];
assert builtins.elem "arbor-grafana-credentials.service" central.systemd.services.grafana.requires;
assert builtins.elem "arbor-grafana-credentials.service" central.systemd.services.grafana.after;
assert central.systemd.services.arbor-grafana-credentials.serviceConfig.Type == "oneshot";
assert !(monitored.systemd.services ? arbor-grafana-credentials);
assert lib.all
  (
    node:
    let
      appdata = node.systemd.services.arbor-appdata.serviceConfig;
    in
    node.systemd.timers ? arbor-fail2ban-metrics
    && node.systemd.timers ? arbor-security-metrics
    && node.systemd.timers ? arbor-appdata
    && !(appdata.DynamicUser or false)
    && node.users.users.${appdata.User}.isSystemUser
    && appdata.Group == node.systemd.services.prometheus-node-exporter.serviceConfig.Group
    && appdata.RuntimeDirectoryMode == "0750"
    && appdata.RuntimeDirectoryPreserve == "yes"
    && node.systemd.timers ? arbor-clamav-metrics
    &&
      lib.all
        (
          dir:
          lib.elem (
            "--collector.textfile.directory=/run/" + dir
          ) node.services.prometheus.exporters.node.extraFlags
        )
        [
          "arbor-security-observability"
          "arbor-fail2ban-metrics"
          "arbor-clamav-metrics"
          appdata.RuntimeDirectory
          "arbor-security-metrics"
        ]
  )
  [
    central
    monitored
  ];
assert observability.grafana.rootUrl == grafana.url;
assert observability.grafana.registry.enable;
assert central.systemd.timers.arbor-registry-metrics.wantedBy == [ "timers.target" ];
assert central.systemd.services.arbor-registry-metrics.serviceConfig.User == "arbor-registry";
assert central.systemd.services.arbor-registry-metrics.serviceConfig.TimeoutStartSec == "420s";
assert
  central.systemd.services.arbor-registry-metrics.serviceConfig.RestrictAddressFamilies
  == [ "AF_UNIX" ];
assert !central.systemd.timers.arbor-runtime-status.enable;
assert !central.systemd.services.arbor-runtime-status.enable;
assert lib.elem "--collector.textfile.directory=/run/arbor-registry-metrics"
  monitoring.exporters.node.extraFlags;
assert !(monitored.systemd.services ? arbor-registry-metrics);
assert !(machines.eVolver.config.systemd.services ? arbor-registry-metrics);
assert central.services.grafana.settings.server.root_url == grafana.url;
assert central.services.grafana.settings.server.http_addr == "127.0.0.1";
assert central.services.grafana.settings."auth.anonymous".enabled == false;
assert
  central.systemd.services.grafana.serviceConfig.LoadCredential == [
    "admin-password:/var/lib/arbor-observability/grafana-admin-password"
    "secret-key:/var/lib/arbor-observability/grafana-secret-key"
    "oidc-secret:/var/lib/arbor-observability/grafana-oidc-secret"
  ];
assert
  central.services.nginx.virtualHosts.${grafana.fqdn}.locations."/".proxyPass == grafana.upstreamUrl;
assert snapshot.records.${grafana.fqdn} == [ hosts.r640-0 ];
assert !grafana.direct && grafana.homepage.enable;
assert unexposed central centralPorts;
assert lib.all (service: service.enable && service.listenAddress == "127.0.0.1") [
  monitoring
  monitoring.alertmanager
  monitoring.exporters.blackbox
  monitoring.exporters.node
];
assert monitored.services.prometheus.exporters.node.enable;
assert monitored.services.prometheus.exporters.node.listenAddress == hosts.t320-0;
assert monitored.arbor.observability.node.remote.collectorAddress == hosts.r640-0;
assert lib.any (
  entry:
  lib.hasInfix "metrics require networking.nftables.flushRuleset" entry.message && !entry.assertion
) flushingFirewall.assertions;
assert lib.elem infrastructure.nodeExporter
  monitored.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
assert !(lib.elem infrastructure.nodeExporter monitored.networking.firewall.allowedTCPPorts);
assert lib.length observability.probes == expected;
assert lib.length probeEntries.static_configs == expected;
assert probe "grafana" "proxy" (grafana.url + "/") true;
assert probe "romm" "proxy" (snapshot.services.romm.url + "/") true;
assert probe "launcher" "proxy" (snapshot.services.launcher.url + "/") true;
assert lib.all (
  target: target.route == "proxy" && target.service != "homepage-t320-0"
) observability.probes;
assert lib.all (
  host:
  probe "homepage-${host}" "proxy" (
    snapshot.homepages.${host}.url + "/"
  ) central.arbor.services.identity.enable
) (builtins.attrNames snapshot.homepages);
import ./clamav.nix { inherit lib pkgs; }
