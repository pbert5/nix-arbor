{
  config,
  lib,
  pkgs,
  ...
}:
let
  unit = "arbor-appdata";
  directory = "arbor-appdata-metrics";
  inherit (config.arbor.services) homepage snapshot;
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
  ) snapshot.services;
  ports = pkgs.writeText "arbor-appdata-ports.json" (
    builtins.toJSON (
      (lib.mapAttrs (_: service: service.port) localServices)
      // lib.optionalAttrs config.services.crowdsec.enable {
        crowdsec = config.services.crowdsec.settings.config.prometheus.listen_port;
      }
      // lib.optionalAttrs (homepage.enable && config.services.crowdsec.enable) {
        crowdsec_widget = snapshot.infrastructure.homepageCrowdsecWidget;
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
        # DynamicUser with RuntimeDirectoryPreserve puts the samples behind
        # /run/private. Use a fresh path so upgrades avoid the old symlink.
        users.users.${unit} = {
          isSystemUser = true;
          group = unit;
        };
        users.groups.${unit} = { };
        services.prometheus.exporters.node.extraFlags = [
          "--collector.textfile.directory=/run/${directory}"
        ];
        systemd.services.${unit} = {
          description = "Sample local application statistics for Node Exporter";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pkgs.python3}/bin/python3 -I ${./grafana-appdata.py} ${ports}";
            TimeoutStartSec = "30s";
            User = unit;
            Group = config.services.prometheus.exporters.node.group;
            RuntimeDirectory = directory;
            RuntimeDirectoryMode = "0750";
            RuntimeDirectoryPreserve = "yes";
            PrivateDevices = true;
            RestrictSUIDSGID = true;
            RemoveIPC = true;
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
