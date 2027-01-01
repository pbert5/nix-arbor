# Only nginx sees the outpost's groups. Homepage has one shared service list
# and caches widget responses, so it must never receive restricted widgets.
{
  lib,
  snapshot,
  dashboards,
  webSSO,
  media ? { },
  central,
  registryAdmin ? false,
  pkgs,
  host,
}:
let
  inherit (snapshot) services infrastructure;
  app =
    name:
    let
      s = services.${name};
    in
    lib.optional s.homepage.enable {
      inherit (s.homepage) name description;
      href = s.url;
    };
  dashboard = name: path: {
    inherit name;
    href = services.grafana.url + path;
  };
  sections = import ../media/cards.nix;
  mediaGrants = lib.mapAttrs (
    _: entries:
    let
      group = lib.unique (map (id: media.${id}) (builtins.attrNames entries));
    in
    assert builtins.length group == 1;
    {
      group = "arbor-${builtins.head group}";
      cards = lib.mapAttrsToList (id: name: {
        inherit name;
        href = "https://${id}.${snapshot.zone}/";
      }) entries;
    }
  ) sections;
  grants = {
    Admin = {
      group = "authentik Admins";
      cards = [
        {
          name = "Authentik administration";
          href = services.auth.url + "/if/admin/";
        }
        {
          name = "Manage users";
          href = services.auth.url + "/if/admin/identity/users";
        }
      ]
      ++ lib.optional registryAdmin {
        name = "Manage Registry";
        href = "https://${snapshot.zone}/registry-admin/";
        description = "Nodes, credentials and access";
      }
      ++ lib.mapAttrsToList (name: home: {
        inherit name;
        href = home.url;
      }) snapshot.homepages;
    };
  }
  // lib.optionalAttrs (webSSO && media != { }) mediaGrants
  // lib.optionalAttrs webSSO {
    Desktop = {
      group = "arbor-homepage";
      cards = [
        {
          name = "Desktop";
          description = "Xpra, Selkies and Apache Guacamole";
          href = "https://${snapshot.zone}/desktop/";
        }
      ];
    };
    Hydrus = {
      cards = [
        {
          name = "Hydrui";
          description = "Browse and manage the shared image library";
          href = "https://r640-0.${snapshot.zone}/hydrui/";
        }
        {
          name = "Hydrus Network";
          description = "Open the shared library desktop";
          href = "https://r640-0.${snapshot.zone}/hydrus/";
        }
      ];
    };
    Annex = {
      group = "arbor-annex";
      cards =
        map
          (host: {
            name = "Git-annex · ${host}";
            description = "Open the Git-annex webapp";
            href = "https://${host}.${snapshot.zone}/annex/";
          })
          [
            "r640-0"
            "t320-0"
          ];
    };
    Games = {
      group = "arbor-warhammer";
      cards = lib.concatMap app [
        "launcher"
        "depot"
        "munda"
      ];
    };
    RomM = {
      group = "arbor-romm";
      cards = app "romm";
    };
    Homelable = {
      group = "arbor-homelable";
      cards = lib.optionals (webSSO && services ? homelable) (app "homelable");
    };
    Grafana = {
      group = "arbor-grafana";
      cards =
        app "grafana"
        ++ lib.optionals services.grafana.homepage.enable (
          [
            (dashboard "Disks & storage" "/d/arbor-disks")
            (dashboard "Prometheus" "/d/arbor-monitor-prometheus")
            (dashboard "Alertmanager" "/d/arbor-monitor-alertmanager")
            (dashboard "Blackbox exporter" "/d/arbor-monitor-blackbox")
            (dashboard "Registry" dashboards.registry.pages.registry)
            (dashboard "Coordination" dashboards.registry.pages.coordination)
          ]
          ++ map (d: dashboard d.title d.path) (
            with dashboards;
            [
              hosts
              dashboards.services
              security
              identity
              registry
            ]
          )
        );
    };
  };
  crowdsec = "http://127.0.0.1:${toString infrastructure.homepageCrowdsecWidget}/v1/alerts?";
  widgets = {
    alerts = {
      grant = "Admin";
      url = crowdsec + "limit=500&since=24h&with_decisions=false&include_capi=false";
    };
    bans = {
      grant = "Admin";
      url = crowdsec + "decision_type=ban&include_capi=false&has_active_decision=1&with_decisions=false";
    };
  }
  // lib.optionalAttrs webSSO {
    stats = {
      grant = "Grafana";
      url = "http://127.0.0.1:${toString infrastructure.homepageGrafanaWidget}/api/admin/stats";
    };
  };
  concat = f: attrs: lib.concatStrings (lib.mapAttrsToList f attrs);
  quote =
    value:
    assert !(lib.hasInfix "$" value);
    "'${lib.escape [ "\\" "'" ] value}'";
  claims = ''
    auth_request_set $arbor_username $upstream_http_x_authentik_username;
    auth_request_set $arbor_groups $upstream_http_x_authentik_groups;
  '';
  grantMaps = concat (
    key: grant:
    lib.optionalString (grant ? group) ''
      map $arbor_groups $arbor_${key} {
        default 0;
        "~(^|[|])${grant.group}([|]|$)" 1;
      }
    ''
    + ''
      map "$request_method:$uri:$arbor_${key}:$arbor_username" $arbor_cards_${key} {
        default "";
        ~^HEAD:/:1:.+ ${quote (builtins.toJSON grant.cards)};
      }
    ''
  );
  hydrus = import ./hydrus.nix {
    inherit claims;
    inherit (snapshot) zone;
  };
  annex = import ./annex.nix {
    inherit
      lib
      pkgs
      host
      central
      claims
      grantMaps
      grants
      ;
  };
in
{
  maps =
    grantMaps grants
    + lib.optionalString webSSO hydrus.maps
    + concat (name: widget: ''
      map "$arbor_${widget.grant}:$arbor_username" $arbor_route_${name} {
        default @arbor_denied;
        ~^1:.+ @arbor_${name};
      }
    '') widgets;
  hydrusLocations = hydrus.locations;
  annexMaps = lib.optionalString webSSO annex.maps;
  annexLocations = annex.locations;
  headers =
    claims
    + ''
      proxy_hide_header X-Arbor-User;
      add_header X-Arbor-User $arbor_username;
    ''
    + concat (key: _: ''
      proxy_hide_header X-Arbor-${key};
      add_header X-Arbor-${key} $arbor_cards_${key};
    '') grants;
  locations = {
    "@arbor_denied".return = 403;
  }
  // lib.foldl' lib.mergeAttrs { } (
    lib.mapAttrsToList (name: widget: {
      "= /api/arbor/${name}".extraConfig = ''
        auth_request /outpost.goauthentik.io/auth/nginx;
        ${claims}
        auth_request_set $arbor_cookie $upstream_http_set_cookie;
        # try_files runs after auth_request. A rewrite-phase if would
        # inspect the claims too early. Never serve a local file here.
        root /dev/null;
        try_files /absent $arbor_route_${name};
      '';
      "@arbor_${name}".extraConfig = ''
        internal;
        proxy_pass_request_headers off;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_method GET;
        set $arbor_target "${widget.url}";
        proxy_pass $arbor_target;
        add_header Cache-Control "private, no-store" always;
        add_header Set-Cookie $arbor_cookie always;
      '';
    }) widgets
  );
}
