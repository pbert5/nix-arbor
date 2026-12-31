{ lib, ... }:
{
  imports = [ ./default.nix ];
  arbor.services = {
    identity.enable = lib.mkDefault true;
    identity.homepageOnly = lib.mkDefault true;
    dns.enable = true;
    proxy.enable = true;
    homepage.enable = true;
    firewall.enable = true;
  };
}
