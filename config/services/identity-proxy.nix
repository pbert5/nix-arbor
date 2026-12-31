{
  lib,
  snapshot,
  host,
}:
let
  inherit (snapshot)
    hosts
    services
    zone
    infrastructure
    ;
  central = host == services.auth.host;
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
  headers = ''
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Host $host;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Port 443;
    proxy_set_header Forwarded "";
  '';
  # The secondary dashboard reaches the embedded outpost through the
  # primary's HTTPS listener, using the original app hostname and SNI.
  outpost = {
    "/outpost.goauthentik.io/" = {
      proxyPass = if central then services.auth.upstreamUrl else "https://${hosts.${services.auth.host}}";
      recommendedProxySettings = false;
      extraConfig = ''
        ${headers}
        proxy_set_header X-Original-URL $arbor_original;
        proxy_pass_request_body off;
        proxy_set_header Content-Length "";
        proxy_buffer_size 32k;
        proxy_buffers 8 32k;
        ${lib.optionalString (!central) ''
          proxy_ssl_server_name on;
          proxy_ssl_name $host;
          proxy_ssl_verify on;
          proxy_ssl_trusted_certificate ${root}/ca.pem;
        ''}
      '';
    };
  };
  protected = {
    "@arbor_login".extraConfig = ''
      internal;
      add_header Set-Cookie $arbor_cookie always;
      if ($request_uri ~ ^/api/) { return 401; }
      return 302 https://$host/outpost.goauthentik.io/start?rd=https://$host/;
    '';
  }
  // outpost;
  site =
    name: upstream: proxy:
    let
      gated =
        !(builtins.elem name [
          "auth"
          "romm"
          "grafana"
        ]);
    in
    tls
    // {
      locations = {
        "/" = {
          proxyPass = upstream;
          proxyWebsockets = proxy.websockets or false;
          recommendedProxySettings = false;
          extraConfig = ''
            ${headers}
            client_max_body_size ${toString (proxy.uploadMiB or 1)}m;
            proxy_read_timeout ${toString (proxy.timeoutSeconds or 60)}s;
            proxy_send_timeout ${toString (proxy.timeoutSeconds or 60)}s;
            proxy_buffering off;
            proxy_request_buffering off;
            ${lib.optionalString (name == "romm") "proxy_cookie_flags ~ secure;"}
            ${lib.optionalString gated ''
              auth_request /outpost.goauthentik.io/auth/nginx;
              error_page 401 = @arbor_login;
              auth_request_set $arbor_cookie $upstream_http_set_cookie;
              add_header Set-Cookie $arbor_cookie always;
              add_header Cache-Control "private, no-store" always;
              proxy_hide_header Cache-Control;
            ''}
            ${lib.optionalString (name == "depot") ''
              auth_request_set $arbor_uid $upstream_http_x_authentik_uid;
              proxy_set_header X-Arbor-Subject $arbor_uid;
              include /run/arbor-identity/depot.conf;
            ''}
          '';
        };
      }
      // lib.optionalAttrs gated protected
      // lib.optionalAttrs (name == "auth") { "/if/flow/initial-setup".return = 404; }
      // lib.optionalAttrs (name == "depot") { "/api/depot-lan-access".return = 404; };
    };
  home = site "home" "http://127.0.0.1:${toString infrastructure.homepage}" { };
  apps = lib.filterAttrs (_: s: s.host == host && s.proxy.enable) services;
  redirect = destination: "308 https://${destination}$request_uri";
in
{
  enable = true;
  enableReload = true;
  commonHttpConfig = ''
    map $remote_addr $arbor_original {
      default https://$host$request_uri;
      ${lib.optionalString central "${hosts.t320-0} $http_x_original_url;"}
    }
    log_format arbor_private '$remote_addr - - [$time_local] "$request_method $uri $server_protocol" $status $body_bytes_sent "-" "$http_user_agent"';
    access_log /var/log/nginx/access.log arbor_private;
  '';
  virtualHosts =
    lib.mapAttrs' (name: s: lib.nameValuePair s.proxyHost (site name s.upstreamUrl s.proxy)) apps
    // {
      "_" = tls // {
        default = true;
        locations."/".return = 404;
      };
      "${zone}" = tls // {
        locations."/".return = redirect "home.${zone}";
      };
      "home.${zone}" = home;
      "${host}.${zone}" = home;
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
          "home.${zone}"
          "${host}.${zone}"
        ]
        ++ lib.mapAttrsToList (_: s: s.proxyHost) apps;
        locations."/".return = redirect "$host";
      };
    }
    // lib.optionalAttrs central {
      "t320-0.${zone}" = tls // {
        locations = outpost // {
          "/".return = 404;
        };
        extraConfig = "allow ${hosts.t320-0}; deny all;";
      };
    };
}
