{ config, lib, ... }:
let
  cfg = config.arbor.services;
  central = config.networking.hostName == "r640-0";
in
{
  options.arbor.services.identity.enable =
    lib.mkEnableOption "private HTTPS and Arbor single sign-on";
  config = lib.mkIf cfg.identity.enable {
    assertions = [
      {
        assertion = cfg.dns.enable && cfg.proxy.enable && cfg.homepage.enable && cfg.firewall.enable;
        message = "Arbor identity needs the complete private service participant.";
      }
    ];
    # Do not interpolate secrets in a store path or a unit environment.
    systemd.services.nginx = lib.mkIf central {
      requires = [ "arbor-depot-key.service" ];
      after = [ "arbor-depot-key.service" ];
    };
    systemd.services.arbor-depot-key = lib.mkIf central {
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
