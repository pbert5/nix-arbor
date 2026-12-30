{
  lib,
  snapshot,
  dashboardHosts,
}:
let
  visible = lib.filterAttrs (_: s: s.homepage.enable) snapshot.services;
  groups = lib.groupBy (s: s.homepage.group) (builtins.attrValues visible);
  card =
    s:
    [
      {
        ${s.homepage.name} = {
          inherit (s.homepage) icon;
          href = s.url;
          description = "${s.homepage.description} · ${s.host}";
          siteMonitor = s.healthUrl;
        };
      }
    ]
    ++ lib.optional (s.direct && s.directUrl != s.url) {
      "${s.homepage.name} (direct)" = {
        href = s.directUrl;
        description = "${s.host} · ${s.directUrl}";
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
    statusStyle = "dot";
  };
  services =
    lib.mapAttrsToList (group: entries: { ${group} = lib.concatMap card entries; }) groups
    ++ [
      {
        Hosts = lib.mapAttrsToList (host: ip: {
          ${host} = {
            href = "http://${ip}";
            description = "${host}.${snapshot.zone} · ${ip}";
            icon = "mdi-server";
            siteMonitor = "http://${ip}";
          };
        }) snapshot.hosts;
      }
    ];
}
