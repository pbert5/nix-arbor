# A separate nginx build keeps request inspection out of unrelated vhosts.
{
  pkgs,
  enforce ? false,
}:
let
  nginx = pkgs.nginx.override { modules = [ pkgs.nginxModules.modsecurity ]; };
  crs = pkgs.modsecurity-crs;
  rules = pkgs.writeText "arbor-request-rules.conf" ''
    SecRuleEngine ${if enforce then "On" else "DetectionOnly"}
    SecAuditEngine Off
    SecRequestBodyAccess On
    SecRequestBodyLimit 16777216
    SecRequestBodyLimitAction ProcessPartial
    SecResponseBodyAccess Off
    SecRule REQUEST_HEADERS:Content-Type "@beginsWith application/json" "id:10001,phase:1,t:lowercase,pass,nolog,ctl:requestBodyProcessor=JSON"
    Include ${crs}/share/modsecurity-crs/crs-setup.conf.example
    Include ${crs}/rules/REQUEST-*.conf
  '';
in
{
  inherit nginx;
  http = ''
    limit_req_zone $binary_remote_addr zone=arbor_clients:10m rate=30r/s;
    map $http_upgrade $arbor_connection {
      default upgrade;
      "" close;
    }
  '';
  location = ''
    modsecurity on;
    modsecurity_rules_file ${rules};
    limit_req zone=arbor_clients burst=100 nodelay;
    limit_req_dry_run ${if enforce then "off" else "on"};
    limit_req_status 429;
    limit_req_log_level warn;
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $arbor_connection;
    proxy_set_header Host $http_host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Host $http_host;
    proxy_set_header X-Forwarded-Proto $scheme;
    proxy_set_header X-Forwarded-Port $proxy_protocol_server_port;
    proxy_set_header Forwarded "";
  '';
}
