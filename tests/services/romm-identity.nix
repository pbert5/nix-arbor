host:
let
  cfg =
    (host.extendModules {
      modules = [
        {
          arbor.services.identity = {
            enable = true;
            homepageOnly = false;
            webSSO = false;
          };
        }
      ];
    }).config;
  inherit (cfg.virtualisation.oci-containers.containers) romm romm-db;
  env = romm.environment;
  secret = "/var/lib/romm/secrets/oidc.env";
in
assert !(cfg.systemd.sockets ? romm-direct);
assert !(cfg.systemd.services ? romm-direct);
assert romm.ports == [ "127.0.0.1:8095:8080" ];
assert builtins.elem "--add-host=auth.arbor.home.arpa:100.110.27.100" romm.extraOptions;
assert builtins.elem "/var/lib/arbor-identity/ca.pem:/etc/arbor-ca.pem:ro" romm.volumes;
assert builtins.elem secret romm.environmentFiles;
assert !(builtins.elem secret romm-db.environmentFiles);
assert !(env ? OIDC_CLIENT_ID || env ? OIDC_CLIENT_SECRET);
assert env.OIDC_ENABLED == "true" && env.OIDC_PROVIDER == "authentik";
assert env.OIDC_SERVER_APPLICATION_URL == "https://auth.arbor.home.arpa/application/o/romm";
assert env.ROMM_BASE_URL == "https://romm.arbor.home.arpa";
assert env.OIDC_REDIRECT_URI == "${env.ROMM_BASE_URL}/api/oauth/openid";
assert env.OIDC_TLS_CACERTFILE == "/etc/arbor-ca.pem";
assert env.OIDC_CLAIM_ROLES == "";
assert env.DISABLE_USERPASS_LOGIN == "false";
true
