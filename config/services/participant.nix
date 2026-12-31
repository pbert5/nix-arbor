{ config, lib, ... }:
{
  imports = [ ./default.nix ];
  arbor.services = {
    identity.enable = lib.mkDefault true;
    identity.webSSO = lib.mkDefault true;
    dns.enable = true;
    proxy.enable = true;
    homepage.enable = config.arbor.services.snapshot.homepages ? ${config.networking.hostName};
    firewall.enable = true;
  };
}
