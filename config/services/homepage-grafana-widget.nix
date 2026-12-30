{
  lib,
  pkgs,
  grafanaPort,
  listenPort,
  dashboards,
}:
let
  tokenFile = "/var/lib/arbor-observability/homepage-grafana-token";
  arguments =
    map toString [
      listenPort
      grafanaPort
    ]
    ++ map (dashboard: dashboard.uid) (builtins.attrValues dashboards);
in
{
  description = "Read-only Grafana counts for Arbor Homepage";
  wantedBy = [ "multi-user.target" ];
  after = [ "grafana.service" ];
  unitConfig.ConditionPathExists = tokenFile;
  serviceConfig = {
    ExecStart = "${pkgs.python3}/bin/python ${./homepage-grafana-widget.py} ${lib.escapeShellArgs arguments}";
    LoadCredential = "grafana-token:${tokenFile}";
    DynamicUser = true;
    IPAddressDeny = "any";
    IPAddressAllow = "localhost";
    RestrictAddressFamilies = [ "AF_INET" ];
    Restart = "on-failure";
  };
}
