{ config, lib, ... }:
let
  inherit (config.services) openssh nginx;
in
{
  # Fail2ban remains responsible for SSH enforcement.
  services.crowdsec = {
    enable = openssh.enable || nginx.enable;
    hub.collections = [ "crowdsecurity/linux" ] ++ lib.optional nginx.enable "crowdsecurity/nginx";
    extraGroups = lib.optional nginx.enable nginx.group;
    settings = {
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

  # Wait for nginx to create the log directory on first boot.
  systemd.services.crowdsec = lib.mkIf nginx.enable { after = [ "nginx.service" ]; };
}
