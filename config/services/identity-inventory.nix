# Apply before schema validation, so all derived links and DNS records agree.
{ lib, inventory }:
lib.recursiveUpdate inventory {
  infrastructure.depotLegacy = inventory.services.depot.port;
  services = {
    auth = {
      enable = true;
      host = "r640-0";
      port = 9000;
      healthPath = "/-/health/ready/";
      networks = [ "tailscale" ];
      dns.enable = true;
      proxy.enable = true;
      proxy.websockets = true;
      homepage = {
        enable = true;
        name = "My applications";
        icon = "mdi-account-key";
        description = "Accounts, passkeys and authorized applications";
      };
    };
    romm.direct = false;
    depot = {
      direct = false;
      port = 19099;
    };
    launcher = {
      direct = false;
      dns.enable = true;
      proxy.enable = true;
    };
    munda.direct = false;
  };
}
