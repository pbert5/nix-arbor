# Serve signed-in companion pages with the ACL of their own dashboard.
{
  grafana,
  webSSO,
  uid,
  name,
  access,
  pagePaths,
  html,
  scriptPath,
  script,
}:
let
  internal = "/arbor/internal/${name}";
  login = "@${name}_login";
  # Check the actual dashboard ACL using the browser session. The widget
  # service account and the Registry socket token never enter this path.
  protected = ''
    allow 100.64.0.0/10;
    deny all;
    auth_request ${access};
    auth_request_set $grafana_page_cookie $upstream_http_set_cookie;
    add_header Set-Cookie $grafana_page_cookie always;
    add_header Cache-Control "private, no-store" always;
    add_header X-Content-Type-Options nosniff always;
  '';
  page = {
    alias = html;
    extraConfig = protected + ''
      default_type text/html;
      error_page 401 = ${login};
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
      try_files /unused ${internal}/${target};
    '';
  };
  js = {
    alias = script;
    extraConfig = protected + ''
      default_type application/javascript;
    '';
  };

  locations =
    paths: entry:
    builtins.listToAttrs (
      map (path: {
        name = "= ${path}";
        value = entry;
      }) paths
    );
in
locations pagePaths (if webSSO then gate "page" else page)
// locations [ scriptPath ] (if webSSO then gate "js" else js)
// (
  if webSSO then
    {
      "= ${internal}/page" = page // {
        extraConfig = "internal;\n" + page.extraConfig;
      };
      "= ${internal}/js" = js // {
        extraConfig = "internal;\n" + js.extraConfig;
      };
    }
  else
    { }
)
// {
  "= ${access}" = {
    proxyPass = "${grafana.upstreamUrl}/api/dashboards/uid/${uid}";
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
  "${login}".return = "302 /login?redirectTo=/d/${uid}";
}
