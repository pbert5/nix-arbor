# Only nginx sees the outpost's groups. Homepage has one shared service list
# and caches widget responses, so it must never receive restricted widgets.
{
  lib,
  snapshot,
  dashboards,
  webSSO,
  central,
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
      ++ lib.mapAttrsToList (name: home: {
        inherit name;
        href = home.url;
      }) snapshot.homepages;
    };
  }
  // lib.optionalAttrs webSSO {
    Annex = {
      group = "arbor-annex";
      cards =
        map
          (host: {
            name = "Git-annex · ${host}";
            description = "Read-only repository index";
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
    Grafana = {
      group = "arbor-grafana";
      cards =
        app "grafana"
        ++ lib.optionals services.grafana.homepage.enable (
          [
            (dashboard "Registry" dashboards.registry.pages.registry)
            (dashboard "Coordination" dashboards.registry.pages.coordination)
          ]
          ++ map (d: dashboard d.title d.path) (
            with dashboards;
            [
              hosts
              dashboards.services
              security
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
    key: grant: ''
      map $arbor_groups $arbor_${key} {
        default 0;
        "~(^|[|])${grant.group}([|]|$)" 1;
      }
      map "$request_method:$uri:$arbor_${key}:$arbor_username" $arbor_cards_${key} {
        default "";
        ~^HEAD:/:1:.+ ${quote (builtins.toJSON grant.cards)};
      }
    ''
  );
in
{
  maps =
    grantMaps grants
    + concat (name: widget: ''
      map "$arbor_${widget.grant}:$arbor_username" $arbor_route_${name} {
        default @arbor_denied;
        ~^1:.+ @arbor_${name};
      }
    '') widgets;
  annexMaps = lib.optionalString webSSO (
    lib.optionalString (!central) (grantMaps {
      inherit (grants) Annex;
    })
    + ''
      map "$arbor_Annex:$arbor_username" $arbor_annex_route {
        default @arbor_denied;
        ~^1:.+ @arbor_annex;
      }
    ''
  );
  annexLocations = {
    "= /annex/".extraConfig = ''
      auth_request /outpost.goauthentik.io/auth/nginx;
      error_page 401 = @annex_login;
      ${claims}
      auth_request_set $arbor_cookie $upstream_http_set_cookie;
      root /dev/null;
      try_files /absent $arbor_annex_route;
    '';
    "@annex_login".extraConfig = ''
      internal;
      add_header Set-Cookie $arbor_cookie always;
      return 302 https://$host/outpost.goauthentik.io/start?rd=https://$host/annex/;
    '';
    "@arbor_annex".extraConfig = ''
      internal;
      proxy_pass_request_headers off;
      proxy_pass_request_body off;
      proxy_set_header Content-Length "";
      proxy_pass http://unix:/run/arbor-annex.sock;
      add_header Cache-Control "private, no-store" always;
      add_header Set-Cookie $arbor_cookie always;
      add_header Content-Security-Policy "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'" always;
      add_header Referrer-Policy no-referrer always;
    '';
  };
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
