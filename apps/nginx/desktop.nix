{ zone }:
{
  "= /desktop".return = "302 /desktop/";
  "@desktop_login".extraConfig = ''
    internal;
    add_header Set-Cookie $arbor_cookie always;
    return 302 https://${zone}/outpost.goauthentik.io/start?rd=https://${zone}/desktop/;
  '';
  "^~ /desktop/" = {
    proxyPass = "http://unix:/var/lib/arbor-nginx/desktop.sock";
    proxyWebsockets = true;
    recommendedProxySettings = false;
    extraConfig = ''
      access_log off;
      error_log /dev/null;
      auth_request /outpost.goauthentik.io/auth/nginx;
      error_page 401 = @desktop_login;
      auth_request_set $arbor_cookie $upstream_http_set_cookie;
      auth_request_set $arbor_groups $upstream_http_x_authentik_groups;
      auth_request_set $desktop_uid $upstream_http_x_authentik_uid;
      add_header Set-Cookie $arbor_cookie always;
      add_header Referrer-Policy no-referrer always;
      add_header X-Frame-Options SAMEORIGIN always;
      add_header X-Content-Type-Options nosniff always;
      proxy_pass_request_headers off;
      proxy_set_header Host ${zone};
      proxy_set_header X-Desktop-Uid $desktop_uid;
      proxy_set_header X-Desktop-Grant $arbor_Desktop;
      proxy_set_header X-Desktop-Admin $arbor_Admin;
      proxy_set_header X-Desktop-Action $http_x_desktop_action;
      proxy_set_header Origin $http_origin;
      proxy_set_header Content-Type $content_type;
      proxy_set_header Guacamole-Token $http_guacamole_token;
      proxy_set_header Sec-WebSocket-Key $http_sec_websocket_key;
      proxy_set_header Sec-WebSocket-Protocol $http_sec_websocket_protocol;
      proxy_set_header Sec-WebSocket-Version $http_sec_websocket_version;
      # Even an open stream needs a fresh gateway grant every few minutes.
      sub_filter '</head>' '<script src="/desktop/lease.js"></script></head>';
      proxy_read_timeout 3600s;
      proxy_buffering off;
      proxy_request_buffering off;
      client_max_body_size 0;
    '';
  };
}
