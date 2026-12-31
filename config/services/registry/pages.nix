{
  pkgs,
  grafana,
  host,
  registry,
  webSSO ? false,
}:
let
  inherit (registry) pages;
  html = pkgs.replaceVars ./index.html {
    inherit host;
    inherit (pages) registry coordination;
    dashboard = registry.path;
  };
  # Check the actual dashboard ACL using the browser session. The widget
  # service account and the Registry socket token never enter this path.
  protected = ''
    allow 100.64.0.0/10;
    deny all;
    auth_request /arbor/access;
    auth_request_set $registry_cookie $upstream_http_set_cookie;
    add_header Set-Cookie $registry_cookie always;
    add_header Cache-Control "private, no-store" always;
    add_header X-Content-Type-Options nosniff always;
  '';
  page = {
    alias = html;
    extraConfig = protected + ''
      default_type text/html;
      error_page 401 = @registry_login;
      add_header Content-Security-Policy "default-src 'none'; style-src 'unsafe-inline'; script-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'" always;
    '';
  };
  # nginx skips access checks on subrequests. Run both checks on the main
  # request, with a post-access internal redirect between them.
  gate = target: {
    extraConfig = ''
      auth_request /outpost.goauthentik.io/auth/nginx;
      error_page 401 = @arbor_login;
      root /dev/null;
      try_files /unused /arbor/internal/${target};
    '';
  };
  js = {
    alias = ./status.js;
    extraConfig = protected + ''
      default_type application/javascript;
    '';
  };
in
(
  if webSSO then
    {
      "= ${pages.registry}" = gate "page";
      "= ${pages.coordination}" = gate "page";
      "= /arbor/status.js" = gate "js";
      "= /arbor/internal/page" = page // {
        extraConfig = "internal;\n" + page.extraConfig;
      };
      "= /arbor/internal/js" = js // {
        extraConfig = "internal;\n" + js.extraConfig;
      };
    }
  else
    {
      "= ${pages.registry}" = page;
      "= ${pages.coordination}" = page;
      "= /arbor/status.js" = js;
    }
)
// {
  "= /arbor/access" = {
    proxyPass = "${grafana.upstreamUrl}/api/dashboards/uid/${registry.uid}";
    recommendedProxySettings = false;
    extraConfig = ''
      internal;
      proxy_method GET;
      proxy_pass_request_headers off;
      proxy_pass_request_body off;
      proxy_set_header Content-Length "";
      proxy_set_header Cookie $http_cookie;
      proxy_set_header Host $host;
    '';
  };
  # Grafana handles its post-login redirect in the browser. Land on a native
  # route with links to both pages, so its router never handles /arbor/*.
  "@registry_login".return = "302 /login?redirectTo=${registry.path}";
}
