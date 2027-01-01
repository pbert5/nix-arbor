{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.services;
  host = config.networking.hostName;
  auth = "${cfg.snapshot.services.auth.url}/application/o";
  central = host == "r640-0";
  seed = if central then "/home/ash/.arbor-identity" else "/var/lib/arbor-identity-seed";
  mediaHosts =
    lib.optionals
      (!central && cfg.identity.mediaAccess && cfg.identity.webSSO && !cfg.identity.homepageOnly)
      (
        map (name: "${name}.${cfg.snapshot.zone}") (builtins.attrNames (import ../../apps/media/grants.nix))
      );
  bootstrap = "arbor-identity-bootstrap.service";
  dependencies = [
    bootstrap
  ]
  ++ lib.optional (
    central && !cfg.identity.homepageOnly && !cfg.identity.webSSO
  ) "arbor-depot-key.service";
in
{
  options.arbor.services.identity.mediaAccess = lib.mkOption {
    type = lib.types.bool;
    default = import ../../apps/media/access.nix;
    description = "Publish the T320 media applications through full web SSO.";
  };
  options.arbor.services.identity.rommOIDC =
    lib.mkEnableOption "RomM OIDC behind the existing web gateway";
  options.arbor.services.identity.grafanaOIDC =
    lib.mkEnableOption "Grafana OIDC behind the existing web gateway";
  options.arbor.services.identity.webSSO =
    lib.mkEnableOption "protect existing application logins with Authentik forward auth";
  options.arbor.services.identity.homepageOnly =
    lib.mkEnableOption "stage Homepage sign-in before migrating applications";
  options.arbor.services.identity.enable =
    lib.mkEnableOption "private HTTPS and Arbor single sign-on";
  config = lib.mkIf cfg.identity.enable {
    arbor.services.identity.grafanaOIDC = lib.mkDefault (
      central && cfg.identity.webSSO && !cfg.identity.homepageOnly
    );
    systemd.services.grafana.after = lib.mkIf (central && cfg.identity.grafanaOIDC) [
      "arbor-authentik-homepage.service"
    ];
    systemd.services.grafana.wants = lib.mkIf (central && cfg.identity.grafanaOIDC) [
      "arbor-authentik-homepage.service"
    ];
    services.grafana.settings."auth.generic_oauth" = lib.mkIf (central && cfg.identity.grafanaOIDC) {
      enabled = true;
      name = "Arbor";
      client_id = "arbor-grafana";
      client_secret = "$__file{/run/credentials/grafana.service/oidc-secret}";
      scopes = "openid profile email";
      auth_url = "${auth}/authorize/";
      token_url = "${auth}/token/";
      api_url = "${auth}/userinfo/";
      jwk_set_url = "${auth}/grafana/jwks/";
      validate_id_token = true;
      use_pkce = true;
      tls_client_ca = "/var/lib/arbor-identity/ca.pem";
      allow_sign_up = true;
      auto_login = false;
      role_attribute_path = "\"arbor_web_admin == `true` && 'GrafanaAdmin' || 'Viewer'\"";
      role_attribute_strict = true;
      allow_assign_grafana_admin = true;
    };
    # Grafana uses the default Go HTTP client for JWKS, independently of
    # tls_client_ca. Add only Arbor's public CA alongside the public roots.
    systemd.services.grafana.environment.SSL_CERT_DIR = lib.mkIf (
      central && cfg.identity.grafanaOIDC
    ) "/run/arbor-grafana-ca";
    systemd.services.grafana.serviceConfig.BindReadOnlyPaths =
      lib.mkIf (central && cfg.identity.grafanaOIDC)
        [
          "/var/lib/arbor-identity/ca.pem:/run/arbor-grafana-ca/ca.pem"
        ];
    systemd.services.grafana.serviceConfig.LoadCredential =
      lib.mkIf (central && cfg.identity.grafanaOIDC)
        [
          "oidc-secret:/var/lib/arbor-observability/grafana-oidc-secret"
        ];
    networking.hosts = lib.mkIf (central && cfg.identity.grafanaOIDC) {
      ${cfg.snapshot.hosts.r640-0} = [ cfg.snapshot.services.auth.fqdn ];
    };
    assertions = [
      {
        assertion =
          !(cfg.identity.grafanaOIDC || cfg.identity.rommOIDC)
          || (cfg.identity.webSSO && !cfg.identity.homepageOnly);
        message = "Staged native sign-in requires the full web gateway.";
      }
      {
        assertion =
          cfg.dns.enable
          && cfg.proxy.enable
          && (cfg.homepage.enable == (cfg.snapshot.homepages ? ${host}))
          && cfg.firewall.enable;
        message = "Arbor identity requires DNS, proxy, firewall and Homepage on its designated host.";
      }
    ];
    # Do not interpolate secrets in a store path or a unit environment.
    systemd.services.arbor-identity-bootstrap = {
      description = "Prepare private HTTPS and first-install credentials";
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = with pkgs; [
        coreutils
        diffutils
        util-linux
        openssl
        python3
      ];
      script = ''
        exec ${pkgs.bash}/bin/bash ${./identity-bootstrap.sh} /var/lib/arbor-identity ${host} ${seed} ${../../tools/arbor}/trust-ca ${config.services.nginx.user} ${
          lib.escapeShellArgs (
            mediaHosts
            ++ lib.optional (central && cfg.snapshot.services ? homelable) cfg.snapshot.services.homelable.fqdn
          )
        }
      '';
    };
    systemd.services.nginx = {
      requires = dependencies;
      after = dependencies;
    };
    systemd.services.docker-arbor-authentik-db = lib.mkIf central {
      requires = [ bootstrap ];
      after = [ bootstrap ];
    };
    systemd.services.arbor-depot-key =
      lib.mkIf (central && !cfg.identity.homepageOnly && !cfg.identity.webSSO)
        {
          description = "Prepare nginx credentials for the private Depot upstream";
          serviceConfig = {
            Type = "oneshot";
            RemainAfterExit = true;
            RuntimeDirectory = "arbor-identity";
            RuntimeDirectoryMode = "0750";
            Group = config.services.nginx.group;
            UMask = "0077";
            LoadCredential = "key:/var/lib/arbor-identity/depot-proxy-key";
          };
          script = ''
            set -eu
            key=$(cat "$CREDENTIALS_DIRECTORY/key")
            [[ $key =~ ^[0-9a-f]{64}$ ]] || exit 1
            printf 'proxy_set_header X-Arbor-Proxy-Key "%s";\n' "$key" > "$RUNTIME_DIRECTORY/depot.conf"
            chmod 0400 "$RUNTIME_DIRECTORY/depot.conf"
            chown ${config.services.nginx.user} "$RUNTIME_DIRECTORY/depot.conf"
          '';
        };
  };
}
