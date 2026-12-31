{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.services) openssh nginx crowdsec;
  settings = crowdsec.settings.config;
  credentials = "${settings.config_paths.data_dir}/arbor-console.yaml";
  # The running engine must stay local through browser approval, including
  # across reboots. Only the enrollment CLI sees the pending credentials.
  pendingConfig = pkgs.linkFarm "arbor-crowdsec-pending" {
    "config.yaml" = "${crowdsec.package}/share/crowdsec/config/config.yaml";
    "config.yaml.local" = (pkgs.formats.yaml { }).generate "pending.yaml" (
      lib.recursiveUpdate settings {
        api.server.online_client.credentials_path = "${credentials}.pending";
      }
    );
  };
  console = pkgs.writeShellApplication {
    name = "arbor-crowdsec";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.diffutils
      pkgs.util-linux
      pkgs.systemd
      pkgs.jq
      crowdsec.package
    ];
    text = ''
      credentials=${lib.escapeShellArg credentials}
      pending_config=${pendingConfig}/config.yaml
      service_user=${lib.escapeShellArg crowdsec.user}
      machine=${lib.escapeShellArg crowdsec.name}
    ''
    + builtins.readFile ./crowdsec-console.sh;
  };
in
{
  # Fail2ban remains responsible for SSH enforcement.
  services.crowdsec = {
    enable = openssh.enable || nginx.enable;
    hub.collections = [ "crowdsecurity/linux" ] ++ lib.optional nginx.enable "crowdsecurity/nginx";
    extraGroups = lib.optional nginx.enable nginx.group;
    settings = {
      config.api.server.online_client.credentials_path = credentials;
      acquisitions =
        lib.optional openssh.enable {
          source = "journalctl";
          journalctl_filter = [ "_SYSTEMD_UNIT=sshd.service" ];
          labels.type = "syslog";
        }
        ++ lib.optional nginx.enable {
          source = "file";
          # Discover the access log even if nginx initially fails to start.
          discovery_poll_enable = true;
          filenames = [ "/var/log/nginx/access.log" ];
          labels.type = "nginx";
        }
        ++ lib.optional (config.arbor.services.depotProtection.enable or false) {
          source = "journalctl";
          journalctl_filter = [
            "--output=cat"
            "CONTAINER_TAG=arbor-depot-protection"
            "PRIORITY=6"
          ];
          labels.type = "nginx";
        };
      config.prometheus = {
        enabled = true;
        listen_addr = "127.0.0.1";
        listen_port = 6060;
      };
    };
  };

  environment.systemPackages = lib.optional crowdsec.enable console;

  # CrowdSec treats an empty YAML mapping as unregistered. The NixOS
  # setup script auto-registers missing/zero-byte files, so seed once
  # without replacing credentials and fail closed if the file disappears.
  systemd.tmpfiles.settings."10-crowdsec" = lib.mkIf crowdsec.enable (
    lib.genAttrs [ credentials "${credentials}.pending" ] (_: {
      f = {
        user = crowdsec.user;
        group = crowdsec.group;
        mode = "0600";
        argument = "{}";
      };
    })
  );
  systemd.services.crowdsec-setup.preStart = lib.mkIf crowdsec.enable ''
    test -s ${lib.escapeShellArg credentials}
  '';

  # Wait for nginx to create the log directory on first boot.
  systemd.services.crowdsec = lib.mkIf nginx.enable { after = [ "nginx.service" ]; };
}
