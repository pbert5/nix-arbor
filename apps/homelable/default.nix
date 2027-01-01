{
  config,
  lib,
  pkgs,
  ...
}:
let
  snapshot = config.arbor.services.snapshot;
  inherit (snapshot) services;
  host = config.networking.hostName;
  central = host == services.homelable.host;
  state = "/var/lib/arbor-homelable";
  unit = "arbor-container-inventory";
  timer = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnActiveSec = "30s";
      OnUnitActiveSec = "1min";
      AccuracySec = "5s";
    };
  };
  links = import ./links.nix {
    inherit snapshot lib;
    media = config.arbor.services.identity.mediaAccess;
  };
in
{
  config = lib.mkIf (services ? homelable) (
    lib.mkMerge [
      {
        services.prometheus.exporters.node.extraFlags = [
          "--collector.textfile.directory=/run/${unit}"
        ];
        systemd.services.${unit} = {
          description = "Sample local container network membership for Node Exporter";
          path = [ pkgs.docker ] ++ lib.optional (!central) pkgs.podman;
          serviceConfig = {
            RuntimeDirectory = unit;
            RuntimeDirectoryPreserve = "yes";
            Type = "oneshot";
            TimeoutStartSec = "50s";
            ExecStart = "${pkgs.python3}/bin/python3 -I ${./collect.py} /run/${unit} docker${
              lib.optionalString (!central) " podman"
            }";
          };
        };
        systemd.timers.${unit} = timer;
      }
      (lib.mkIf central {
        systemd.tmpfiles.rules = [
          "d ${state} 0700 root root -"
          "d ${state}/data 0700 65532 65532 -"
        ];
        systemd.services.arbor-homelable-tls = {
          description = "Enroll private HTTPS for Homelable";
          after = [
            "arbor-identity-bootstrap.service"
            "nginx.service"
          ];
          unitConfig.ConditionPathExists = "/var/lib/arbor-identity/fullchain.pem";
          path = with pkgs; [
            coreutils
            diffutils
            gnused
            openssl
            systemd
            util-linux
          ];
          serviceConfig = {
            Type = "oneshot";
            RuntimeDirectory = "arbor-homelable-tls";
            RuntimeDirectoryPreserve = "yes";
            TimeoutStartSec = "2min";
            ExecStart = "${pkgs.bash}/bin/bash ${./enroll-tls} /var/lib/arbor-identity /run/arbor-homelable-tls ${../../config/services/identity-renew.sh}";
          };
        };
        systemd.timers.arbor-homelable-tls = timer // {
          timerConfig = {
            OnActiveSec = "1min";
            OnUnitInactiveSec = "5min";
          };
        };
        systemd.services.arbor-homelable-credentials = {
          requires = [ "arbor-authentik-homepage.service" ];
          after = [ "arbor-authentik-homepage.service" ];
          path = [
            pkgs.coreutils
            pkgs.gawk
            pkgs.gnused
            pkgs.diffutils
            pkgs.docker
            pkgs.openssl
          ];
          script = builtins.readFile ./stage;
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            PrivateTmp = true;
            UMask = "0077";
          };
        };
        systemd.services.docker-arbor-homelable-backend = {
          requires = [ "arbor-homelable-credentials.service" ];
          after = [ "arbor-homelable-credentials.service" ];
        };
        virtualisation.oci-containers.containers = {
          arbor-homelable-backend = {
            image = "ghcr.io/pouzor/homelable-backend:4.0.0@sha256:f015f18b6217c1879bee6409eb3ce33e889518a39fc4a1724cd1721dcdb6e084";
            # Reach private Authentik via the host's own allowed loopback route.
            # A bridged container is deliberately denied by Arbor's ingress guard.
            networks = [ "host" ];
            user = "65532:65532";
            extraOptions = [
              "--cap-drop=ALL"
              "--security-opt=no-new-privileges:true"
              "--add-host=${services.auth.fqdn}:${snapshot.hosts.${host}}"
            ];
            cmd = [
              "uvicorn"
              "arbor_guard:create_app"
              "--factory"
              # CanvasGuard serializes editor and writer requests in this process.
              "--workers"
              "1"
              "--host"
              "127.0.0.1"
              "--port"
              "3084"
              "--no-access-log"
            ];
            volumes = [
              "${./guard.py}:/app/arbor_guard.py:ro"
              "${state}/data:/app/data"
              "${state}/ca-bundle.pem:/app/ca.pem:ro"
            ];
            environmentFiles = [ "${state}/backend.env" ];
            environment = {
              SQLITE_PATH = "/app/data/homelab.db";
              SSL_CERT_FILE = "/app/ca.pem";
              AUTH_MODE = "oidc";
              OIDC_CLIENT_ID = "arbor-homelable";
              OIDC_DISCOVERY_URL = "${services.auth.url}/application/o/homelable/.well-known/openid-configuration";
              OIDC_REDIRECT_URI = "${services.homelable.url}/api/v1/auth/oidc/callback";
              CORS_ORIGINS = builtins.toJSON [ services.homelable.url ];
            };
          };
          arbor-homelable = {
            image = "ghcr.io/pouzor/homelable-frontend:4.0.0@sha256:8151089d15962d006c25502b88c0aafeca0fa78852d18797bb3e37211fb47b12";
            ports = [ "127.0.0.1:${toString services.homelable.port}:80" ];
            # The authenticated NixOS proxy handles all API and WebSocket paths.
            environment.BACKEND_UPSTREAM = "127.0.0.1:1";
          };
        };
        systemd.timers.arbor-homelable-map = timer;
        systemd.services.arbor-homelable-map = {
          description = "Reconcile Homelable with Arbor container metrics";
          unitConfig.ConditionPathExists = "${state}/writer";
          after = [
            "prometheus.service"
            "docker-arbor-homelable-backend.service"
          ];
          serviceConfig = {
            Type = "oneshot";
            DynamicUser = true;
            StateDirectory = "arbor-homelable-map";
            StateDirectoryMode = "0700";
            LoadCredential = "writer:${state}/writer";
            IPAddressDeny = "any";
            IPAddressAllow = "localhost";
            ExecStart = "${pkgs.python3}/bin/python3 -I ${./sync.py} ${pkgs.writeText "arbor-links.json" (builtins.toJSON links)} ${toString snapshot.infrastructure.prometheus}";
          };
        };
      })
    ]
  );
}
