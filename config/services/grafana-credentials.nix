{ pkgs, ... }:
{
  # LoadCredential is processed before Grafana's own ExecStartPre.
  systemd.services.grafana = {
    requires = [ "arbor-grafana-credentials.service" ];
    after = [ "arbor-grafana-credentials.service" ];
  };

  systemd.services.arbor-grafana-credentials = {
    description = "Initialize persistent Grafana credentials on first start";
    path = [ pkgs.coreutils ];
    serviceConfig.Type = "oneshot";
    script = builtins.readFile ./grafana-credentials.sh;
  };
}
