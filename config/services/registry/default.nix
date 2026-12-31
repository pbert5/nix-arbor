{
  config,
  inputs,
  pkgs,
  ...
}:
let
  unit = "arbor-registry-metrics";
  runtime = config.cluster.registry.runtime;
  # Each of two Registry replies can wait on a sync (30 s per provider
  # page). Leave time for validation, socket setup and the transport read.
  syncBudget = runtime.syncMaxPages * 30 + 60;
  host = config.networking.hostName;
  grafana = config.arbor.services.snapshot.services.grafana;
in
{
  assertions = [
    {
      assertion = runtime.enable && config.arbor.observability.node.enable;
      message = "The Arbor Registry dashboard needs the local participant and Node Exporter.";
    }
  ];

  services.prometheus.exporters.node.extraFlags = [
    "--collector.textfile.directory=/run/${unit}"
  ];
  systemd.services.${unit} = {
    description = "Sample local Arbor Registry and coordination gauges";
    after = [
      runtime.registryService
      runtime.transportService
    ];
    serviceConfig = {
      Type = "oneshot";
      User = "arbor-registry";
      ExecStart = "${pkgs.python3}/bin/python3 -I ${./collect.py} /etc/arbor-registry/config.json ${host}";
      TimeoutStartSec = "${toString (2 * syncBudget + 60)}s";
      RuntimeDirectory = unit;
      RuntimeDirectoryMode = "0755";
      RuntimeDirectoryPreserve = "yes";
      PrivateTmp = true;
      ProtectHome = true;
      ProtectSystem = "strict";
      NoNewPrivileges = true;
      RestrictAddressFamilies = [ "AF_UNIX" ];
      IPAddressDeny = "any";
      InaccessiblePaths = [
        "-/var/lib/${runtime.stateDirectory}"
        "-/var/lib/${runtime.transportStateDirectory}"
      ];
    };
  };
  systemd.timers.${unit} = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnActiveSec = "15s";
      OnUnitActiveSec = "1min";
      AccuracySec = "5s";
    };
  };

  arbor.observability.central.grafana.registry.enable = true;
  services.nginx.virtualHosts.${grafana.proxyHost}.locations = import ./pages.nix {
    inherit pkgs grafana host;
    webSSO = with config.arbor.services.identity; enable && !homepageOnly && webSSO;
    inherit (inputs.arbor-observability.lib.dashboards) registry;
  };
}
