{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.services;
  host = config.networking.hostName;
  central = host == "r640-0";
  seed = if central then "/home/ash/.arbor-identity" else "/var/lib/arbor-identity-seed";
  bootstrap = "arbor-identity-bootstrap.service";
  dependencies = [
    bootstrap
  ]
  ++ lib.optional (
    central && !cfg.identity.homepageOnly && !cfg.identity.webSSO
  ) "arbor-depot-key.service";
in
{
  options.arbor.services.identity.webSSO =
    lib.mkEnableOption "protect existing application logins with Authentik forward auth";
  options.arbor.services.identity.homepageOnly =
    lib.mkEnableOption "stage Homepage sign-in before migrating applications";
  options.arbor.services.identity.enable =
    lib.mkEnableOption "private HTTPS and Arbor single sign-on";
  config = lib.mkIf cfg.identity.enable {
    assertions = [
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
        exec ${pkgs.bash}/bin/bash ${./identity-bootstrap.sh} /var/lib/arbor-identity ${host} ${seed} ${../../tools/arbor}/trust-ca ${config.services.nginx.user}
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
