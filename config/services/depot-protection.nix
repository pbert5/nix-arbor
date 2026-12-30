{
  pkgs,
  enforce ? false,
}:
let
  protection = import ./web-protection.nix { inherit pkgs enforce; };
  inherit (protection) nginx;
  conf = pkgs.writeText "depot-nginx.conf" ''
    daemon off;
    worker_processes 1;
    pid /tmp/nginx.pid;
    error_log stderr info;
    events { worker_connections 1024; }
    http {
      ${protection.http}
      # Combined format without query strings, referrers or credentials.
      log_format lan '$remote_addr - - [$time_local] "$request_method $uri $server_protocol" '
                     '$status $body_bytes_sent "-" "$http_user_agent"';
      access_log /dev/stdout lan;
      server {
        listen 127.0.0.1:18081 proxy_protocol;
        set_real_ip_from 127.0.0.1;
        real_ip_header proxy_protocol;
        resolver 127.0.0.11 valid=5s ipv6=off;
        client_max_body_size 16m;
        location = /api/depot-lan-access { return 404; }
        location / {
          ${protection.location}
          set $depot_lan web:81;
          proxy_pass http://$depot_lan;
        }
      }
    }
  '';
  image = pkgs.dockerTools.buildLayeredImage {
    name = "arbor-depot-protection";
    config = {
      User = "65534:65534";
      Entrypoint = [
        "${nginx}/bin/nginx"
        "-e"
        "stderr"
        "-c"
        conf
      ];
    };
  };
  overlay = (pkgs.formats.yaml { }).generate "depot-protection.yaml" {
    services = {
      depot-lan.environment = {
        DEPOT_LAN_PROXY_PROTOCOL = "1";
        DEPOT_LAN_UPSTREAM_HOST = "127.0.0.1";
        DEPOT_LAN_UPSTREAM_PORT = "18081";
      };
      depot-protection = {
        image = "${image.imageName}:${image.imageTag}";
        pull_policy = "never";
        network_mode = "service:depot-lan";
        restart = "unless-stopped";
        read_only = true;
        tmpfs = [ "/tmp:size=128m,mode=1777" ];
        cap_drop = [ "ALL" ];
        security_opt = [ "no-new-privileges:true" ];
        logging = {
          driver = "journald";
          options.tag = "arbor-depot-protection";
        };
      };
    };
  };
in
{
  inherit
    nginx
    conf
    image
    overlay
    ;
}
