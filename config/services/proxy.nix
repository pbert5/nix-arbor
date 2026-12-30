{
  lib,
  snapshot,
  host,
  proxy,
  homepage,
  dashboardHosts,
  grafanaWidget ? null,
}:
let
  inherit (snapshot) services hosts infrastructure;
  listen = [
    {
      addr = hosts.${host};
      port = infrastructure.http;
    }
  ];
  local = lib.filterAttrs (_: s: s.host == host && s.proxy.enable) services;
  vhost =
    {
      upstreamUrl,
      websockets ? false,
      uploadMiB ? 1,
      timeoutSeconds ? 60,
    }:
    {
      inherit listen;
      locations."/" = {
        proxyPass = upstreamUrl;
        proxyWebsockets = websockets;
        recommendedProxySettings = false;
        extraConfig = ''
          allow 100.64.0.0/10;
          deny all;
          client_max_body_size ${toString uploadMiB}m;
          proxy_read_timeout ${toString timeoutSeconds}s;
          proxy_send_timeout ${toString timeoutSeconds}s;
          proxy_buffering off;
          proxy_request_buffering off;
          ${lib.optionalString (!websockets) "proxy_http_version 1.1;"}
          proxy_set_header Host $host;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $remote_addr;
          proxy_set_header X-Forwarded-Host $host;
          proxy_set_header X-Forwarded-Proto $scheme;
          proxy_set_header X-Forwarded-Port $server_port;
          proxy_set_header Forwarded "";
        '';
      };
    };
in
{
  enable = true;
  enableReload = true;
  virtualHosts = {
    "_" = {
      inherit listen;
      default = true;
      locations."/".return = 404;
    };
  }
  // lib.optionalAttrs proxy (
    lib.mapAttrs' (
      _: s:
      lib.nameValuePair s.proxyHost (vhost {
        inherit (s) upstreamUrl;
        inherit (s.proxy) websockets uploadMiB timeoutSeconds;
      })
    ) local
  )
  // lib.optionalAttrs homepage {
    ${snapshot.zone} =
      lib.recursiveUpdate
        (vhost {
          upstreamUrl = "http://127.0.0.1:${toString infrastructure.homepage}";
        })
        (
          {
            serverAliases = builtins.tail dashboardHosts;
          }
          // lib.optionalAttrs (grafanaWidget != null) {
            locations."= ${grafanaWidget.widgetPath}/api/admin/stats" = {
              proxyPass = "${grafanaWidget.widgetLocalUrl}/api/admin/stats";
              recommendedProxySettings = false;
              extraConfig = ''
                ${lib.concatMapStrings (address: "allow ${address};\n") (
                  builtins.attrValues (removeAttrs hosts [ host ])
                )}
                deny all;
                proxy_pass_request_headers off;
                proxy_pass_request_body off;
                proxy_set_header Content-Length "";
              '';
            };
          }
        );
  };
}
