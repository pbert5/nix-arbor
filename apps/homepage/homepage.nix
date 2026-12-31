{
  lib,
  snapshot,
  dashboardHosts,
  dashboards,
  widgetUrl,
  crowdsecHost,
  secure ? false,
}:
let
  grafana = snapshot.services.grafana or null;
  showGrafana = grafana != null && grafana.homepage.enable;
  visible = builtins.filter (s: s.homepage.enable) (builtins.attrValues snapshot.services);
  groups = lib.groupBy (s: s.homepage.group) visible;
  fallbacks = builtins.filter (s: s.direct && s.directUrl != s.url) visible;
  card = s: {
    ${s.homepage.name} = {
      inherit (s.homepage) icon description;
      href = s.url + lib.optionalString (s.name == "auth") "/if/user/library";
    }
    // lib.optionalAttrs (!secure) {
      siteMonitor = s.healthUrl;
    }
    // lib.optionalAttrs (!secure && s.name == "romm") {
      widget = {
        type = "romm";
        url = if s.direct then s.directUrl else s.url;
        fields = [
          "platforms"
          "totalRoms"
          "saves"
          "states"
        ];
      };
    }
    // lib.optionalAttrs (s.name == "grafana" && widgetUrl != null) {
      widget = {
        type = "grafana";
        version = 2;
        # Homepage 2.8 always fetches a second endpoint in v2. Reuse its existing
        # stats request so no alerts endpoint or alert count is exposed.
        alerts = "stats";
        hideErrors = true;
        url = widgetUrl;
        fields = [
          "dashboards"
          "datasources"
        ];
      };
    };
  };
  cards =
    s:
    [ (card s) ]
    ++ lib.optionals (s.name == "auth") [
      {
        "My Account" = {
          icon = "mdi-account-circle";
          description = "Passwords, passkeys and recovery codes";
          href = s.url + "/if/user/settings";
        };
      }
      {
        "Arbor Certificate Trust Guide" = {
          icon = "mdi-certificate-outline";
          description = "Install the Arbor CA on your device";
          href = s.url + "/trust/";
        };
      }
    ];
  directCard = s: {
    ${s.homepage.name} = {
      href = s.directUrl;
      description = "${s.host} · ${lib.removePrefix "http://" s.directUrl}";
      icon = "mdi-ip-network";
    };
  };
  dashboardCard = icon: entry: {
    ${entry.title} = {
      inherit icon;
      href = grafana.url + entry.path;
    };
  };
in
{
  enable = true;
  customJS = lib.optionalString secure (
    builtins.replaceStrings [ "@authUrl@" ] [ snapshot.services.auth.url ] (
      builtins.readFile ./account.js
    )
  );
  customCSS = builtins.readFile ./homepage.css;
  listenPort = snapshot.infrastructure.homepage;
  allowedHosts = lib.concatStringsSep "," dashboardHosts;
  settings = {
    title = "Arbor";
    theme = "dark";
    color = "slate";
    headerStyle = "clean";
    hideVersion = true;
    statusStyle = "dot";
    layout =
      if secure then
        { Services.icon = "mdi-apps-#67e8f9"; }
      else
        {
          Gaming = {
            style = "row";
            columns = 4;
            icon = "mdi-controller-classic-outline-#c4b5fd";
          };
          Services.icon = "mdi-apps-#67e8f9";
          Security.icon = "mdi-shield-lock-#fda4af";
          Hosts = {
            style = "row";
            columns = 2;
            icon = "mdi-server-network-#7dd3fc";
          };
          "IP fallbacks" = {
            style = "row";
            columns = 3;
            initiallyCollapsed = true;
            icon = "mdi-lan-connect-#fcd34d";
          };
        }
        // lib.optionalAttrs showGrafana {
          "Nix Arbor" = {
            icon = "mdi-database-outline-#6ee7b7";
            style = "row";
            columns = 2;
          };
          Observability = {
            icon = "mdi-chart-line-#fdba74";
            style = "row";
            columns = 4;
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
    if secure then
      [ { Services = cards snapshot.services.auth; } ]
    else
      lib.mapAttrsToList (group: entries: { ${group} = lib.concatMap cards entries; }) groups
      ++ lib.optional (crowdsecHost != null) {
        Security = [
          {
            CrowdSec = {
              icon = "mdi-shield-lock";
              description = crowdsecHost;
              widget = {
                type = "crowdsec";
                url = "http://127.0.0.1:${toString snapshot.infrastructure.homepageCrowdsecWidget}";
                fields = [
                  "alerts"
                  "bans"
                ];
                hideErrors = true;
              };
            };
          }
        ];
      }
      ++ lib.optional showGrafana {
        "Nix Arbor" = [
          {
            Registry = {
              icon = "mdi-database-outline";
              description = "Identity, records and quarantine";
              href = grafana.url + dashboards.registry.pages.registry;
            };
          }
          {
            Coordination = {
              icon = "mdi-lan";
              description = "Relationships, transport and sync";
              href = grafana.url + dashboards.registry.pages.coordination;
            };
          }
        ];
      }
      ++ lib.optional showGrafana {
        Observability = with dashboards; [
          (dashboardCard "mdi-chart-line" hosts)
          (dashboardCard "mdi-heart-pulse" services)
          (dashboardCard "mdi-shield-check-outline" security)
          (dashboardCard "mdi-chart-timeline-variant" registry)
        ];
      }
      ++ [
        {
          Hosts = lib.mapAttrsToList (host: ip: {
            ${host} = {
              href = if secure then snapshot.homepages.${host}.url else "http://${ip}";
              description = ip;
              icon = "mdi-server";
            }
            // lib.optionalAttrs (!secure) {
              siteMonitor = "http://${ip}";
            };
          }) (lib.intersectAttrs snapshot.homepages snapshot.hosts);
        }
      ]
      ++ lib.optional (fallbacks != [ ]) { "IP fallbacks" = map directCard fallbacks; };
}
