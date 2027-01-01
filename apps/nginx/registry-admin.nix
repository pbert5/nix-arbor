# Only the private Homepage origin forwards Registry requests. A static
# verification page lets the authenticator use the existing Authentik RP.
let
  static = file: type: {
    alias = file;
    extraConfig = ''
      default_type ${type};
      add_header Cache-Control "no-store" always;
      add_header X-Content-Type-Options "nosniff" always;
      add_header Referrer-Policy "no-referrer" always;
      add_header Content-Security-Policy "default-src 'none'; script-src 'self'; style-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'" always;
    '';
  };
in
{
  auth = {
    "= /registry-verify/verify.html" = static ../registry-admin/verify.html "text/html";
    "= /registry-verify/verify.js" = static ../registry-admin/verify.js "text/javascript";
    "= /registry-verify/style.css" = static ../registry-admin/style.css "text/css";
  };
  home = {
    "= /registry-admin".return = "308 /registry-admin/";
    "^~ /registry-admin/" = {
      proxyPass = "http://unix:/run/arbor-registry-web.sock:";
      recommendedProxySettings = false;
      extraConfig = ''
        auth_request /outpost.goauthentik.io/auth/nginx;
        auth_request_set $registry_user $upstream_http_x_authentik_username;
        auth_request_set $registry_groups $upstream_http_x_authentik_groups;
        auth_request_set $registry_token $upstream_http_x_authentik_jwt;
        auth_request_set $registry_session $upstream_http_set_cookie;
        add_header Set-Cookie $registry_session always;
        client_max_body_size 64k;
        client_body_buffer_size 128k;
        proxy_request_buffering off;
        proxy_buffering off;
        proxy_read_timeout 180s;
        proxy_pass_request_headers off;
        proxy_set_header Host $host;
        proxy_set_header Origin $http_origin;
        proxy_set_header Content-Type $http_content_type;
        proxy_set_header X-Arbor-Window $http_x_arbor_window;
        proxy_set_header X-Arbor-Request $http_x_arbor_request;
        proxy_set_header X-Arbor-Approval $http_x_arbor_approval;
        proxy_set_header X-Arbor-User $registry_user;
        proxy_set_header X-Arbor-Groups $registry_groups;
        proxy_set_header X-Arbor-Token $registry_token;
      '';
    };
  };
}
