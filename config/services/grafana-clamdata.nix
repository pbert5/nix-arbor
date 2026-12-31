{
  config,
  lib,
  pkgs,
  ...
}:
let
  updater = config.services.clamav.updater;
  unit = "arbor-clamav-metrics";
  collector = pkgs.writeShellScript unit (builtins.readFile ./grafana-clamdata.sh);
in
{
  config = lib.mkIf (config.arbor.observability.node.enable && updater.enable) {
    services.prometheus.exporters.node.extraFlags = [
      "--collector.textfile.directory=/run/${unit}"
    ];

    systemd.services.${unit} = {
      description = "Sample ClamAV service results and daily database metadata for Node Exporter";
      path = [
        pkgs.coreutils
        pkgs.systemd
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${collector} ${updater.settings.DatabaseDirectory}";
        DynamicUser = true;
        RuntimeDirectory = unit;
        RuntimeDirectoryPreserve = "yes";
        ProtectHome = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [ "AF_UNIX" ];
        TimeoutStartSec = "30s";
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
  };
}
