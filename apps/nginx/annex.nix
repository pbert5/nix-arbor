{
  lib,
  pkgs,
  host,
  central,
  claims,
  grantMaps,
  grants,
}:
let
  repos = (import ../../config/services/annex-inventory.nix).${host};
  # Offer the corresponding source of this webapp from the same gateway.
  source = pkgs.runCommand "arbor-annex-source" { nativeBuildInputs = [ pkgs.patch ]; } ''
    mkdir -p "$out" git-annex
    cp -R ${pkgs.git-annex.src}/. git-annex/
    chmod -R u+w git-annex
    patch -d git-annex -p1 < ${../../config/services/annex-webapp.patch}
    tar -czf "$out/source.tar.gz" git-annex
  '';
  menu = pkgs.writeTextDir "index.html" ''
    <!doctype html><html lang="en"><meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Git-annex · ${host}</title>
    <style>body{font:1.1rem/1.6 system-ui;margin:4em auto;padding:0 1em;max-width:40em;background:#11242b;color:#edf5f8}a{color:#82e1ce}li{margin:1em 0}</style>
    <main><small>${host}</small><h1>Git-annex</h1>
    <p>Choose a repository to open its webapp. Background automation starts only when you turn it on.</p>
    <ul>${
      lib.concatStrings (
        lib.mapAttrsToList (name: repo: ''
          <li><a href="/annex/${name}/">${repo.title}</a> <code>${repo.path}</code></li>
        '') repos
      )
    }</ul>
    <a href="/annex/source.tar.gz">Git-annex source</a></main></html>
  '';
  privacy = ''
    access_log off;
    error_log /dev/null;
    add_header Cache-Control "private, no-store" always;
    add_header Set-Cookie $arbor_cookie always;
    add_header Referrer-Policy no-referrer always;
    add_header X-Frame-Options DENY always;
    add_header X-Content-Type-Options nosniff always;
  '';
  routes = {
    menu = {
      match = "= /annex/";
      config = ''
        root ${menu};
        try_files /index.html =404;
      '';
    };
    source = {
      match = "= /annex/source.tar.gz";
      config = ''
        root ${source};
        try_files /source.tar.gz =404;
      '';
    };
  }
  // lib.mapAttrs (name: _: {
    match = "^~ /annex/${name}/";
    config = ''
      proxy_pass http://unix:/run/arbor-annex-${name}.sock:$arbor_annex_uri;
      proxy_pass_request_headers off;
      proxy_set_header Host $host;
      proxy_set_header Content-Type $content_type;
      proxy_set_header Cookie "_SESSION=$cookie__SESSION";
      proxy_cookie_path / /annex/${name}/;
      proxy_cookie_flags ~ secure httponly samesite=strict;
      proxy_buffering off;
      proxy_read_timeout 1850s;
      proxy_redirect off;
    '';
  }) repos;
in
{
  maps =
    lib.optionalString (!central) (grantMaps {
      inherit (grants) Annex;
    })
    + ''
      # Keep encoded path components intact for Yesod routes containing file paths.
      map $request_uri $arbor_annex_uri {
        default /;
        ~^/annex/[^/]+(/.*)$ $1;
      }
    ''
    + lib.concatStrings (
      lib.mapAttrsToList (key: _: ''
        map "$arbor_Annex:$arbor_username" $arbor_annex_${key} {
          default @arbor_denied;
          ~^1:.+ @annex_${key};
        }
      '') routes
    );
  locations = {
    "@annex_login".extraConfig = ''
      internal;
      ${privacy}
      return 302 https://$host/outpost.goauthentik.io/start?rd=https://$host/annex/;
    '';
  }
  // lib.foldl' lib.mergeAttrs { } (
    lib.mapAttrsToList (key: route: {
      ${route.match}.extraConfig = ''
        access_log off;
        error_log /dev/null;
        auth_request /outpost.goauthentik.io/auth/nginx;
        error_page 401 = @annex_login;
        ${claims}
        auth_request_set $arbor_cookie $upstream_http_set_cookie;
        root /dev/null;
        try_files /absent $arbor_annex_${key};
      '';
      "@annex_${key}".extraConfig = ''
        internal;
        ${privacy}
        ${route.config}
      '';
    }) routes
  );
}
