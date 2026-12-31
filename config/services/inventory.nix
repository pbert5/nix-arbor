{
  zone = "arbor.home.arpa";
  homepageHost = "r640-0";
  ttl = 60;
  hosts = {
    r640-0.tailscale = "100.110.27.100";
    t320-0.tailscale = "100.97.17.20";
  };
  infrastructure = {
    dns = 53;
    http = 80;
    https = 443;
    homepage = 3080; # loopback only
    homepageCrowdsecWidget = 3082; # loopback only
    homepageGrafanaWidget = 3081; # loopback only
    nodeExporter = 9100;
    prometheus = 9090; # loopback only
    alertmanager = 9093; # loopback only
    blackbox = 9115; # loopback only
  };
  services = {
    grafana = {
      enable = true;
      host = "r640-0";
      port = 3200;
      healthPath = "/api/health";
      networks = [ "tailscale" ];
      dns.enable = true;
      proxy.enable = true;
      proxy.websockets = true;
      homepage = {
        enable = true;
        name = "Grafana";
        group = "Services";
        icon = "mdi-chart-line";
        description = "Host metrics and service health";
      };
    };
    romm = {
      enable = true;
      host = "t320-0";
      port = 8095;
      healthPath = "/api/heartbeat";
      networks = [ "tailscale" ];
      direct = true;
      dns.enable = true;
      proxy.enable = true;
      proxy.websockets = true;
      proxy.uploadMiB = 32768;
      homepage = {
        enable = true;
        name = "RomM";
        group = "Gaming";
        icon = "mdi-gamepad-variant";
        description = "Game library";
      };
    };
    launcher = {
      enable = true;
      project = "warhammer";
      host = "r640-0";
      port = 19095;
      networks = [ "tailscale" ];
      direct = true;
      homepage = {
        enable = true;
        name = "Warhammer launcher";
        group = "Gaming";
        icon = "mdi-rocket-launch";
        description = "Launch Warhammer tools";
      };
    };
    depot = {
      enable = true;
      project = "warhammer";
      host = "r640-0";
      port = 19096;
      networks = [ "tailscale" ];
      direct = true;
      dns.enable = true;
      proxy.enable = true;
      proxy.websockets = true;
      homepage = {
        enable = true;
        name = "Warhammer Depot";
        group = "Gaming";
        icon = "mdi-dice-d20";
        description = "Collections and armies";
      };
    };
    munda = {
      enable = true;
      project = "warhammer";
      host = "r640-0";
      port = 19097;
      networks = [ "tailscale" ];
      direct = true;
      dns.enable = true;
      proxy.enable = true;
      proxy.websockets = true;
      homepage = {
        enable = true;
        name = "Munda Manager";
        group = "Gaming";
        icon = "mdi-account-group";
        description = "Necromunda gangs";
      };
    };
  };
}
