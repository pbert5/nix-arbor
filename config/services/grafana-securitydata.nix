{
  config,
  lib,
  pkgs,
  ...
}:
let
  node = config.arbor.observability.node;
  unit = "arbor-security-metrics";
  args =
    lib.optional config.networking.enableIPv6 "--ipv6" ++ lib.optional (node.remote != null) "--remote";
in
{
  config = lib.mkIf node.enable {
    services.prometheus.exporters.node.extraFlags = [
      "--collector.textfile.directory=/run/${unit}"
    ];
    systemd.services.${unit} = {
      description = "Sample SSH policy, firewall counters and audit queue for Node Exporter";
      path = [
        config.services.openssh.package
        config.networking.firewall.package
        pkgs.nftables
        pkgs.audit
      ];
      environment.LC_ALL = "C";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.python3}/bin/python3 -I ${./grafana-securitydata.py} ${lib.escapeShellArgs args}";
        RuntimeDirectory = unit;
        RuntimeDirectoryMode = "0755";
        RuntimeDirectoryPreserve = "yes";
        TimeoutStartSec = "45s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_NETLINK"
          "AF_INET"
          "AF_INET6"
        ];
      };
    };
    systemd.timers.${unit} = {
      description = "Refresh Arbor security metrics every minute";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnActiveSec = "15s";
        OnUnitActiveSec = "1min";
        AccuracySec = "5s";
      };
    };
  };
}
