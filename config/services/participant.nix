{
  imports = [ ./default.nix ];
  arbor.services = {
    dns.enable = true;
    proxy.enable = true;
    homepage.enable = true;
    firewall.enable = true;
  };
}
