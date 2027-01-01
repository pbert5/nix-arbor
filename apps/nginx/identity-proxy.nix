{
  lib,
  pkgs,
  snapshot,
  host,
  dashboards,
  homepageOnly ? false,
  webSSO ? false,
  registryAdmin ? false,
  media ? { },
}:
let
  inherit (snapshot)
    hosts
    services
    zone
    infrastructure
    ;
  central = host == services.auth.host;
  registry = import ./registry-admin.nix;
  portal = import ./portal.nix {
    inherit
      lib
      snapshot
      dashboards
      registryAdmin
      media
      webSSO
      central
      pkgs
      host
      ;
  };
  addr = hosts.${host};
  root = "/var/lib/arbor-identity";
  tls = {
    extraConfig = "allow 100.64.0.0/10; deny all;";
    onlySSL = true;
    listen = [
      {
        inherit addr;
        port = infrastructure.https;
        ssl = true;
      }
    ];
    sslCertificate = "${root}/fullchain.pem";
    sslCertificateKey = "${root}/key.pem";
  };
  headersFor = authority: port: ''
    proxy_set_header Host ${authority};
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Host ${authority};
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Port ${toString port};
    proxy_set_header Forwarded "";
    proxy_set_header X-Authentik-Username "";
    proxy_set_header X-Authentik-Groups "";
    proxy_set_header X-Arbor-User "";
    proxy_set_header X-MCP-Service-Key "";
  '';
  headers = headersFor "$host" 443;
  # The T320 proxy reaches the embedded outpost through the
  # primary's HTTPS listener, using the original app hostname and SNI.
  outpostFor = forwardHeaders: originalURL: {
    "/outpost.goauthentik.io/" = {
      proxyPass = if central then services.auth.upstreamUrl else "https://${hosts.${services.auth.host}}";
      recommendedProxySettings = false;
      extraConfig = ''
        ${forwardHeaders}
        proxy_set_header X-Original-URL ${originalURL};
        proxy_set_header X-Arbor-Approval "";
        proxy_set_header X-Arbor-Window "";
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_buffer_size 32k;
        proxy_buffers 8 32k;
        ${lib.optionalString (!central) ''
          proxy_ssl_server_name on;
          proxy_ssl_name t320-0.${zone};
          proxy_ssl_verify on;
          proxy_ssl_trusted_certificate ${root}/ca.pem;
        ''}
      '';
    };
  };
  # Match both sides of slash redirects. The recovery UI passes flow_token
  # to the executor as an encoded query. Nginx errors include the request line.
  outpost = outpostFor headers "$arbor_original";
  recovery = "~ ^/(recovery/use-token|if/flow/arbor-recovery|api/v3/flows/executor/arbor-recovery)(/|$)";
  privateRecovery = ''
    error_log /dev/null;
    add_header Cache-Control "no-store" always;
    add_header Referrer-Policy "no-referrer" always;
  '';
  guide = {
    "/trust/".extraConfig = ''
      alias ${root}/public/;
      types {
        text/html html;
        application/x-x509-ca-cert cer;
        application/x-pem-file crt;
      }
      default_type text/html;
      add_header Cache-Control "no-store";
      add_header X-Content-Type-Options nosniff;
    '';
    "= /trust".return = "302 /trust/";
  };
  loginFor = origin: {
    "@arbor_login".extraConfig = ''
      internal;
      add_header Set-Cookie $arbor_cookie always;
      if ($request_uri ~ ^/api/) { return 401; }
      return 302 ${origin}/outpost.goauthentik.io/start?rd=${origin}/;
    '';
  };
  protected = loginFor "https://$host" // outpost;
  site =
    name: upstream: proxy:
    let
      homelable = name == "homelable";
      authority = "${services.homelable.proxyHost}:${toString proxy.port}";
      appHeaders = if homelable then headersFor authority proxy.port else headers;
      authLocations =
        if homelable then
          loginFor services.homelable.url // outpostFor appHeaders "${services.homelable.url}$request_uri"
        else
          protected;
      gated =
        name != "auth"
        && (
          webSSO
          || !(builtins.elem name [
            "romm"
            "grafana"
          ])
        );
    in
    tls
    // lib.optionalAttrs homelable {
      # The R640 gateway certificate already covers the selected hostname.
      serverName = services.homelable.proxyHost;
      listen = map (entry: entry // { inherit (proxy) port; }) tls.listen;
      extraConfig = tls.extraConfig + ''
        if ($host != ${services.homelable.proxyHost}) { return 421; }
      '';
    }
    // {
      locations = {
        "/" = {
          proxyPass = if homelable then "http://$homelable_target" else upstream;
          proxyWebsockets = proxy.websockets or false;
          recommendedProxySettings = false;
          extraConfig = ''
            ${appHeaders}
            client_max_body_size ${toString (proxy.uploadMiB or 1)}m;
            proxy_read_timeout ${toString (proxy.timeoutSeconds or 60)}s;
            proxy_send_timeout ${toString (proxy.timeoutSeconds or 60)}s;
            proxy_buffering off;
            proxy_request_buffering off;
            ${lib.optionalString homelable ''
              # Homelable skips cookie CSRF validation on bearer requests.
              proxy_set_header Authorization "";
              error_log /dev/null;
              proxy_set_header Accept-Encoding "";
              sub_filter '</head>' '<style>@media(max-width:1200px){[data-new-user] header{flex-wrap:wrap;gap:3px;padding:6px 14px}[data-new-user] header button{padding-inline:5px}}@media(max-width:640px){[data-new-user]>aside{position:absolute;inset:0 auto 0 0;z-index:20}[data-new-user]>aside+div{margin-left:48px}}</style></head>';
            ''}
            ${lib.optionalString (name == "romm") "proxy_cookie_flags ~ secure;"}
            ${lib.optionalString gated ''
              auth_request /outpost.goauthentik.io/auth/nginx;
              error_page 401 = @arbor_login;
              auth_request_set $arbor_cookie $upstream_http_set_cookie;
              add_header Set-Cookie $arbor_cookie always;
              add_header Cache-Control "private, no-store" always;
              proxy_hide_header Cache-Control;
            ''}
            ${lib.optionalString (name == "home") ''
              ${portal.headers}
            ''}
            ${lib.optionalString (name == "launcher" && webSSO) ''
              # The current launcher builds HTTP links using retired direct ports.
              proxy_set_header Accept-Encoding "";
              sub_filter "link.port = link.id === 'munda' ? '19097' : '19096';" "link.hostname = link.id === 'munda' ? 'munda.${zone}' : 'depot.${zone}';";
            ''}
            ${lib.optionalString (name == "depot" && webSSO) ''
              proxy_set_header X-Arbor-Subject "";
              proxy_set_header X-Arbor-Proxy-Key "";
            ''}
            ${lib.optionalString (name == "depot" && !webSSO) ''
              auth_request_set $arbor_uid $upstream_http_x_authentik_uid;
              proxy_set_header X-Arbor-Subject $arbor_uid;
              include /run/arbor-identity/depot.conf;
            ''}
          '';
        };
      }
      // lib.optionalAttrs (registryAdmin && name == "auth") registry.auth
      // lib.optionalAttrs gated authLocations
      // lib.optionalAttrs (name == "home") portal.locations
      // lib.optionalAttrs (name == "auth") (
        guide
        // {
          "/if/flow/initial-setup".return = 404;
          ${recovery} = {
            proxyPass = upstream;
            recommendedProxySettings = false;
            extraConfig = ''
              ${headers}
              ${privateRecovery}
              proxy_hide_header Cache-Control;
              proxy_hide_header Referrer-Policy;
              proxy_buffering off;
              proxy_request_buffering off;
            '';
          };
        }
      )
      // lib.optionalAttrs (name == "depot") { "/api/depot-lan-access".return = 404; };
    };
  mediaNames = map (name: "${name}.${zone}") (builtins.attrNames media);
  mediaSite =
    name: _:
    let
      library = builtins.elem name [
        "audiobookshelf"
        "jellyfin"
        "kavita"
        "tdarr"
      ];
      cookie = builtins.elem name [
        "tautulli"
        "seerr"
        "recyclarr"
      ];
      authorize = ''
        auth_request /outpost.goauthentik.io/auth/nginx;
        error_page 401 = @arbor_login;
        auth_request_set $arbor_cookie $upstream_http_set_cookie;
        auth_request_set $arbor_groups $upstream_http_x_authentik_groups;
        auth_request_set $media_uid $upstream_http_x_authentik_uid;
        auth_request_set $media_username $upstream_http_x_authentik_username;
      '';
      sessionProxy = mode: {
        proxyPass = "http://unix:/run/arbor-media-identity.sock";
        recommendedProxySettings = false;
        extraConfig = ''
          internal;
          proxy_method GET;
          proxy_pass_request_headers off;
          proxy_pass_request_body off;
          proxy_set_header Content-Length "";
          proxy_set_header X-Arbor-App ${name};
          proxy_set_header X-Arbor-Original-URI $request_uri;
          proxy_set_header X-Arbor-Uid $media_uid;
          proxy_set_header X-Arbor-Username $media_username;
          proxy_set_header X-Arbor-Groups $arbor_groups;
          proxy_set_header X-Arbor-Session ${mode};
          ${lib.optionalString (mode == "check" || mode == "refresh") ''
            proxy_set_header X-Arbor-Method $request_method;
            proxy_set_header X-Arbor-Refresh-Header $http_x_refresh_token;
            proxy_set_header X-Arbor-Authorization $http_authorization;
            proxy_set_header X-Arbor-Emby $http_x_emby_authorization;
            proxy_set_header X-Arbor-Token $http_x_emby_token;
            proxy_set_header X-Arbor-Media-Token $http_x_mediabrowser_token;
            proxy_set_header X-Arbor-Access $cookie_access_token;
            proxy_set_header X-Arbor-Refresh $cookie_refresh_token;
          ''}
          proxy_buffer_size 32k;
          proxy_buffers 8 32k;
          add_header Cache-Control "private, no-store" always;
          add_header Set-Cookie $arbor_cookie always;
          proxy_hide_header X-Arbor-Backend-Cookie;
        '';
      };
    in
    lib.nameValuePair "${name}.${zone}" (
      tls
      // {
        locations =
          protected
          // lib.optionalAttrs cookie { "= /_arbor/credentials" = sessionProxy "internal"; }
          // lib.optionalAttrs (name == "audiobookshelf") {
            "= /auth/refresh".extraConfig = ''
              ${authorize}
              root /dev/null;
              try_files /absent $arbor_abs_refresh;
            '';
            "@media_refresh" = sessionProxy "refresh";
          }
          // lib.optionalAttrs library {
            "= /_arbor/session".extraConfig = ''
              ${authorize}
              root /dev/null;
              try_files /absent $arbor_session_${name};
            '';
            "@media_session" = sessionProxy "$http_x_arbor_session";
            "= /_arbor/check" = sessionProxy "check";
            "= /_arbor/identity.js" = {
              alias = "${../media/bootstrap}/libraries.js";
              extraConfig = ''
                ${authorize}
                default_type application/javascript;
                add_header Cache-Control "no-store" always;
              '';
            };
          }
          // {
            "/".extraConfig = ''
              client_max_body_size 0;
              ${authorize}
              # try_files runs after auth_request. Only an exact outpost group can
              # select the socket, even when Authentik permits a superuser.
              root /dev/null;
              try_files /absent $arbor_media_${name};
            '';
            "@arbor_denied".return = 403;
            "@media" = {
              proxyPass = "http://unix:/run/arbor-media/${name}.sock";
              proxyWebsockets = true;
              recommendedProxySettings = false;
              extraConfig = ''
                internal;
                proxy_redirect http://${name}.${zone}/ https://${name}.${zone}/;
                ${lib.optionalString library ''
                  auth_request /_arbor/check;
                  ${lib.optionalString (name == "audiobookshelf") ''
                    auth_request_set $library_cookie $upstream_http_x_arbor_backend_cookie;
                    proxy_set_header X-Arbor-Uid $media_uid;
                    proxy_set_header X-Arbor-Elevated $media_elevated;
                    proxy_set_header Cookie $library_cookie;
                  ''}
                  proxy_set_header Accept-Encoding "";
                  proxy_hide_header ETag;
                  sub_filter '<head>' '<head><script src="/_arbor/identity.js"></script>';
                ''}
                ${lib.optionalString cookie ''
                  auth_request /_arbor/credentials;
                  auth_request_set $backend_cookie $upstream_http_x_arbor_backend_cookie;
                  proxy_set_header Cookie $backend_cookie;
                  ${lib.optionalString (name == "seerr") ''
                    proxy_set_header X-Api-Key $arbor_seerr_key;
                    proxy_set_header X-Api-User $arbor_seerr_api_user;
                  ''}
                  proxy_hide_header Set-Cookie;
                ''}
                ${lib.optionalString (name == "sabnzbd") ''
                  # A Usenet server is intentionally absent while downloads are off.
                  if ($request_uri = "/") { return 302 https://sabnzbd.${zone}/?skip_wizard=1; }
                ''}
                ${lib.optionalString (name == "plex") ''
                  # Plex serves its authenticated API at / and the bundled UI here.
                  if ($arbor_plex_accept ~* text/html) { return 302 https://plex.${zone}/web/index.html; }
                ''}
                ${headers}
                add_header Set-Cookie $arbor_cookie always;
                add_header Cache-Control "private, no-store" always;
                proxy_hide_header Cache-Control;
                client_max_body_size 0;
                proxy_read_timeout 3600s;
                proxy_send_timeout 3600s;
                proxy_buffering off;
                proxy_request_buffering off;
              '';
            };
          };
      }
    );
  home = site "home" "http://127.0.0.1:${toString infrastructure.homepage}" { };
  apps = lib.filterAttrs (
    name: s: s.host == host && s.proxy.enable && (!homepageOnly || name == "auth")
  ) services;
  legacy = import ./proxy.nix {
    inherit lib snapshot host;
    proxy = true;
    homepage = false;
    dashboardHosts = [ ];
  };
  redirect = destination: "308 https://${destination}$request_uri";
in
{
  enable = true;
  enableReload = false;
  commonHttpConfig = ''
    ${lib.optionalString (central && services ? homelable) ''
      map $uri $homelable_target {
        default 127.0.0.1:${toString services.homelable.port};
        ~^/(api/|docs|redoc|openapi[.]json$|ws/) 127.0.0.1:3084;
      }
    ''}
    ${lib.optionalString central portal.maps}
    ${portal.annexMaps}
    ${lib.optionalString (!central && media ? audiobookshelf) ''
      map $arbor_groups $media_elevated {
        default 0;
        "~^(?=.*(?:^|[|])authentik Admins(?:[|]|$))(?=.*(?:^|[|])arbor-media-admins(?:[|]|$))" 1;
      }
      map $arbor_groups $arbor_abs_refresh {
        default @arbor_denied;
        "~(^|[|])arbor-${media.audiobookshelf}([|]|$)" @media_refresh;
      }
    ''}
    ${lib.optionalString (!central && media ? seerr) ''
      map $arbor_seerr_key $arbor_seerr_api_user {
        "" "";
        default $http_x_api_user;
      }
      map $arbor_groups $arbor_seerr_key {
        default "";
        "~(^|[|])arbor-media-admins([|]|$)" $http_x_api_key;
      }
    ''}
    ${lib.optionalString (!central && media ? plex) ''
      map "$request_method:$request_uri" $arbor_plex_accept {
        default "";
        "GET:/" $http_accept;
        "GET:/web" $http_accept;
        "GET:/web/" $http_accept;
      }
    ''}
    ${lib.optionalString (!central) (
      lib.concatStrings (
        lib.mapAttrsToList (name: group: ''
          map $arbor_groups $arbor_media_${name} {
            default @arbor_denied;
            "~(^|[|])arbor-${group}([|]|$)" @media;
          }
          ${lib.optionalString
            (builtins.elem name [
              "jellyfin"
              "audiobookshelf"
              "kavita"
              "tdarr"
            ])
            ''
              map $arbor_groups $arbor_session_${name} {
                default @arbor_denied;
                "~(^|[|])arbor-${group}([|]|$)" @media_session;
              }
            ''
          }
        '') media
      )
    )}
    # Native webapp URLs carry a per-process token. Keep the query out
    # of both the local and relayed outpost headers.
    map $request_uri $arbor_forward_url {
      ~^/desktop/ https://$host/desktop/;
      ~^/annex/ https://$host/annex/;
      default https://$host$request_uri;
    }
    map $remote_addr $arbor_original {
      default $arbor_forward_url;
      ${lib.optionalString central "${hosts.t320-0} $http_x_original_url;"}
    }
    map $uri $arbor_log_uri {
      ~^/recovery/use-token/ /recovery/use-token/;
      default $uri;
    }
    log_format arbor_private '$remote_addr - - [$time_local] "$request_method $arbor_log_uri $server_protocol" $status $body_bytes_sent "-" "$http_user_agent"';
    access_log /var/log/nginx/access.log arbor_private;
  '';
  virtualHosts =
    lib.optionalAttrs homepageOnly (
      removeAttrs legacy.virtualHosts [
        "_"
        services.auth.fqdn
      ]
    )
    // lib.optionalAttrs (!central) (lib.mapAttrs' mediaSite media)
    // lib.mapAttrs' (name: s: lib.nameValuePair s.proxyHost (site name s.upstreamUrl s.proxy)) (
      removeAttrs apps [ "homelable" ]
    )
    // lib.optionalAttrs (apps ? homelable) {
      homelable = site "homelable" apps.homelable.upstreamUrl apps.homelable.proxy;
      "${apps.homelable.fqdn}" = tls // {
        locations."/".return = "308 ${apps.homelable.url}$request_uri";
      };
      "homelable-http" = {
        listen = [
          {
            inherit addr;
            port = infrastructure.http;
          }
        ];
        serverName = apps.homelable.fqdn;
        locations."/".return = "308 ${apps.homelable.url}$request_uri";
      };
    }
    // {
      "_" = tls // {
        default = true;
        locations."/".return = 404;
      };
      "${zone}" =
        if snapshot.homepages ? ${host} then
          home
          // {
            locations =
              home.locations
              // lib.optionalAttrs registryAdmin registry.home
              // lib.optionalAttrs (central && webSSO) (import ./desktop.nix { inherit zone; });
          }
        else
          tls // { locations."/".return = 404; };
      "home.${zone}" = tls // {
        locations."/".return = redirect zone;
      };
      "${host}.${zone}" =
        let
          base = if central then home else tls // { locations."/".return = redirect zone; };
        in
        base
        // {
          locations =
            base.locations
            // lib.optionalAttrs webSSO (
              portal.annexLocations
              // lib.optionalAttrs central portal.hydrusLocations
              // lib.optionalAttrs (!central) (outpost // { "@arbor_denied".return = 403; })
            );
        };
      "arbor-http" = {
        listen = [
          {
            inherit addr;
            port = infrastructure.http;
          }
        ];
        default = true;
        serverName = "_";
        locations."/".return = 404;
      };
      "arbor-redirect" = {
        listen = [
          {
            inherit addr;
            port = infrastructure.http;
          }
        ];
        serverName = zone;
        serverAliases = [
          "${host}.${zone}"
        ]
        ++ lib.mapAttrsToList (_: s: s.proxyHost) (
          removeAttrs apps [
            "auth"
            "homelable"
          ]
        )
        ++ lib.optionals (!central) mediaNames;
        locations."/".return = redirect "$host";
      };
    }
    // {
      "home-http" = {
        listen = [
          {
            inherit addr;
            port = infrastructure.http;
          }
        ];
        serverName = "home.${zone}";
        locations."/".return = redirect zone;
      };
    }
    // lib.optionalAttrs central {
      "auth-http" = {
        listen = [
          {
            inherit addr;
            port = infrastructure.http;
          }
        ];
        serverName = services.auth.fqdn;
        locations = guide // {
          "/".return = redirect services.auth.fqdn;
          ${recovery} = {
            return = redirect services.auth.fqdn;
            extraConfig = privateRecovery;
          };
        };
      };
      "t320-0.${zone}" = tls // {
        # T320 verifies this relay's certificate with the T320 SNI,
        # while the HTTP Host header selects the correct outpost application.
        serverAliases = lib.optional webSSO services.romm.fqdn ++ mediaNames;
        locations = outpost // {
          "/".return = 404;
        };
        extraConfig = "allow ${hosts.t320-0}; deny all;";
      };
    };
}
