{
  config,
  lib,
  pkgs,
  ...
}:
let
  fail2ban = config.services.fail2ban;
  unit = "arbor-fail2ban-metrics";
  directory = "/run/${unit}";
  collector = pkgs.writeShellScript unit (builtins.readFile ./grafana-fail2ban.sh);
in
{
  config =
    lib.mkIf (config.arbor.observability.node.enable && fail2ban.enable && fail2ban.jails.sshd.enabled)
      {
        services.prometheus.exporters.node.extraFlags = [
          "--collector.textfile.directory=${directory}"
        ];
        systemd.tmpfiles.rules = [ "d ${directory} 0755 root root - -" ];

        systemd.services.${unit} = {
          description = "Sample Fail2ban SSH jail counts for Node Exporter";
          after = [ "fail2ban.service" ];
          path = [ pkgs.coreutils ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${collector} ${lib.getExe' fail2ban.package "fail2ban-client"} ${directory}";
            NoNewPrivileges = true;
            PrivateTmp = true;
            ProtectHome = true;
            ProtectSystem = "strict";
            ReadWritePaths = [ directory ];
            RestrictAddressFamilies = [ "AF_UNIX" ];
          };
        };

        systemd.timers.${unit} = {
          description = "Refresh Fail2ban SSH jail metrics every minute";
          wantedBy = [ "timers.target" ];
          timerConfig = {
            OnActiveSec = "15s";
            OnUnitActiveSec = "1min";
            AccuracySec = "5s";
          };
        };
      };
}
