{
  lib,
  snapshot,
  dashboardHosts,
}:
let
  visible = builtins.filter (s: s.homepage.enable) (builtins.attrValues snapshot.services);
  groups = lib.groupBy (s: s.homepage.group) visible;
  fallbacks = builtins.filter (s: s.direct && s.directUrl != s.url) visible;
  card = s: {
    ${s.homepage.name} = {
      inherit (s.homepage) icon description;
      href = s.url;
      siteMonitor = s.healthUrl;
    };
  };
  directCard = s: {
    ${s.homepage.name} = {
      href = s.directUrl;
      description = "${s.host} · ${lib.removePrefix "http://" s.directUrl}";
      icon = "mdi-ip-network";
    };
  };
in
{
  enable = true;
  listenPort = snapshot.infrastructure.homepage;
  allowedHosts = lib.concatStringsSep "," dashboardHosts;
  settings = {
    title = "Arbor";
    theme = "dark";
    color = "slate";
    headerStyle = "clean";
    hideVersion = true;
    statusStyle = "dot";
    layout = {
      Gaming = {
        style = "row";
        columns = 4;
        icon = "mdi-controller-classic-outline-#6ee7b7";
      };
      Hosts = {
        style = "row";
        columns = 2;
        icon = "mdi-server-network-#6ee7b7";
      };
      "IP fallbacks" = {
        style = "row";
        columns = 3;
        initiallyCollapsed = true;
        icon = "mdi-lan-connect-#6ee7b7";
      };
    };
  };
  widgets = [
    {
      greeting = {
        text = "Arbor";
        text_size = "3xl";
      };
    }
  ];
  services =
    lib.mapAttrsToList (group: entries: { ${group} = map card entries; }) groups
    ++ [
      {
        Hosts = lib.mapAttrsToList (host: ip: {
          ${host} = {
            href = "http://${ip}";
            description = ip;
            icon = "mdi-server";
            siteMonitor = "http://${ip}";
          };
        }) snapshot.hosts;
      }
    ]
    ++ lib.optional (fallbacks != [ ]) { "IP fallbacks" = map directCard fallbacks; };
}
