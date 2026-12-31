{
  config,
  lib,
  pkgs,
  ...
}:
let
  unit = "arbor-appdata";
  localServices = lib.filterAttrs (
    name: service:
    builtins.elem name [
      "romm"
      "munda"
      "depot"
      "launcher"
    ]
    && service.host == config.networking.hostName
    && service.protocol == "http"
    && service.upstream == "127.0.0.1"
  ) config.arbor.services.snapshot.services;
  ports = pkgs.writeText "arbor-appdata-ports.json" (
    builtins.toJSON (
      (lib.mapAttrs (_: service: service.port) localServices)
      // lib.optionalAttrs config.services.crowdsec.enable {
        crowdsec = config.services.crowdsec.settings.config.prometheus.listen_port;
      }
    )
  );
in
{
  config =
    lib.mkIf
      (
        config.arbor.observability.node.enable && (localServices != { } || config.services.crowdsec.enable)
      )
      {
        services.prometheus.exporters.node.extraFlags = [
          "--collector.textfile.directory=/run/${unit}"
        ];
        systemd.services.${unit} = {
          description = "Sample local application statistics for Node Exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 -I ${./grafana-appdata.py} ${ports}";
            TimeoutStartSec = "20s";
            DynamicUser = true;
            RuntimeDirectory = unit;
            RuntimeDirectoryMode = "0755";
            RuntimeDirectoryPreserve = "yes";
            PrivateTmp = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            NoNewPrivileges = true;
            RestrictAddressFamilies = [ "AF_INET" ];
            IPAddressDeny = "any";
            IPAddressAllow = "127.0.0.1/32";
          };
        };
        systemd.timers.${unit} = {
          description = "Refresh local application statistics every minute";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnActiveSec = "15s";
            OnUnitActiveSec = "1min";
            AccuracySec = "5s";
          };
        };
      };
}
