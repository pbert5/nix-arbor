{ claims, zone }:
let
  url = "https://r640-0.${zone}";
in
{
  maps = ''
    map $arbor_groups $arbor_hydrus_owner {
      default 0;
      "~(^|[|])arbor-hydrus([|]|$)" 1;
    }
    # Both claims come from the outpost subrequest. Keep Ash's personal
    # grant tied to the provisioned account even after a username change.
    map "$arbor_Admin:$arbor_hydrus_owner:$arbor_username" $arbor_Hydrus {
      default 0;
      ~^1:[01]:.+ 1;
      ~^0:1:ash$ 1;
    }
    map $arbor_Hydrus $arbor_hydrus_route {
      default @arbor_denied;
      1 @hydrus;
    }
    map "$http_upgrade:$http_origin" $arbor_hydrus_origin {
      default 0;
      ~^: 1;
      "websocket:${url}" 1;
    }
    map $arbor_Hydrus $arbor_hydrui_route {
      default @arbor_denied;
      1 @hydrui;
    }
    map "$request_method:$http_origin:$http_upgrade" $arbor_hydrui_origin {
      default 0;
      ~^(GET|HEAD)::$ 1;
      "GET:${url}:websocket" 1;
      "GET:${url}:" 1;
      "HEAD:${url}:" 1;
      "POST:${url}:" 1;
    }
    map $http_cookie $arbor_hydrui_session {
      default "";
      "~(?:^|; *)hydrui-session=([a-zA-Z0-9_.-]+)" $1;
    }
    map $uri $arbor_hydrus_path {
      default /;
      ~^/hydrus(/.*)$ $1;
    }
  '';
  locations = {
    "^~ /hydrui/".extraConfig = ''
      client_max_body_size 0;
      auth_request /outpost.goauthentik.io/auth/nginx;
      error_page 401 = @hydrui_login;
      ${claims}
      auth_request_set $arbor_cookie $upstream_http_set_cookie;
      root /dev/null;
      try_files /absent $arbor_hydrui_route;
    '';
    "@hydrui_login".extraConfig = ''
      internal;
      add_header Set-Cookie $arbor_cookie always;
      return 302 ${url}/outpost.goauthentik.io/start?rd=${url}/hydrui/;
    '';
    "@hydrui".extraConfig = ''
      internal;
      if ($arbor_hydrui_origin = 0) { return 403; }
      rewrite ^/hydrui(/.*)$ $1 break;
      proxy_pass http://unix:/run/arbor-hydrus/web/hydrui.sock;
      proxy_http_version 1.1;
      proxy_pass_request_headers off;
      proxy_set_header Host $host;
      proxy_set_header Content-Type $content_type;
      proxy_set_header Range $http_range;
      proxy_set_header If-Range $http_if_range;
      proxy_set_header Cookie "hydrui-session=$arbor_hydrui_session";
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection upgrade;
      proxy_set_header Sec-WebSocket-Key $http_sec_websocket_key;
      proxy_set_header Sec-WebSocket-Version $http_sec_websocket_version;
      proxy_set_header Sec-WebSocket-Protocol $http_sec_websocket_protocol;
      proxy_cookie_path / /hydrui/;
      proxy_hide_header X-Arbor-User;
      proxy_hide_header X-Arbor-Admin;
      proxy_hide_header X-Arbor-Hydrus;
      proxy_hide_header Access-Control-Allow-Origin;
      proxy_buffering off;
      proxy_request_buffering off;
      client_max_body_size 0;
      proxy_read_timeout 3600s;
      add_header Set-Cookie $arbor_cookie always;
      add_header Cache-Control "private, no-store" always;
      add_header X-Frame-Options DENY always;
      add_header X-Content-Type-Options nosniff always;
    '';
    "^~ /hydrus/".extraConfig = ''
      auth_request /outpost.goauthentik.io/auth/nginx;
      error_page 401 = @hydrus_login;
      ${claims}
      auth_request_set $arbor_cookie $upstream_http_set_cookie;
      root /dev/null;
      try_files /absent $arbor_hydrus_route;
    '';
    "@hydrus_login".extraConfig = ''
      internal;
      add_header Set-Cookie $arbor_cookie always;
      return 302 ${url}/outpost.goauthentik.io/start?rd=${url}/hydrus/;
    '';
    "@hydrus".extraConfig = ''
      internal;
      if ($arbor_hydrus_origin = 0) { return 403; }
      proxy_pass http://unix:/run/arbor-hydrus/desktop.sock:$arbor_hydrus_path;
      proxy_http_version 1.1;
      proxy_pass_request_headers off;
      proxy_hide_header X-Arbor-User;
      proxy_hide_header X-Arbor-Admin;
      proxy_hide_header X-Arbor-Hydrus;
      proxy_hide_header Set-Cookie;
      proxy_set_header Host $host;
      proxy_set_header Upgrade $http_upgrade;
      proxy_set_header Connection upgrade;
      proxy_set_header Sec-WebSocket-Key $http_sec_websocket_key;
      proxy_set_header Sec-WebSocket-Version $http_sec_websocket_version;
      proxy_set_header Sec-WebSocket-Protocol $http_sec_websocket_protocol;
      proxy_buffering off;
      proxy_read_timeout 3600s;
      add_header Set-Cookie $arbor_cookie always;
      add_header Cache-Control "private, no-store" always;
      add_header X-Frame-Options DENY always;
      add_header Content-Security-Policy "frame-ancestors 'none'; connect-src 'self' wss://r640-0.${zone}" always;
    '';
  };
}
