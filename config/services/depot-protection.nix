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
        listen unix:/run/depot-protection/nginx.sock proxy_protocol;
        set_real_ip_from unix:;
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
        (pkgs.writeShellScript "start-depot-protection" ''
          set -eu
          # The relay keeps this volume mounted even if nginx is killed.
          socket=/run/depot-protection/nginx.sock
          if [ -S "$socket" ]; then
            ${pkgs.coreutils}/bin/unlink "$socket"
          fi
          exec ${nginx}/bin/nginx -e stderr -c ${conf}
        '')
      ];
    };
  };
  overlay = (pkgs.formats.yaml { }).generate "depot-protection.yaml" {
    volumes.depot-protection-run.driver_opts = {
      type = "tmpfs";
      device = "tmpfs";
      o = "uid=65534,gid=65534,mode=0755,size=1m";
    };
    services = {
      depot-lan = {
        environment.DEPOT_LAN_INSPECTION_SOCKET = "/run/depot-protection/nginx.sock";
        volumes = [ "depot-protection-run:/run/depot-protection:ro" ];
        depends_on.depot-protection.condition = "service_started";
      };
      depot-protection = {
        image = "${image.imageName}:${image.imageTag}";
        pull_policy = "never";
        volumes = [ "depot-protection-run:/run/depot-protection" ];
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
