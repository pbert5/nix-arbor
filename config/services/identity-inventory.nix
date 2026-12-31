# Apply before schema validation, so all derived links and DNS records agree.
{
  lib,
  inventory,
  homepageOnly ? false,
  webSSO ? false,
}:
let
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
      name = "Authentik Dashboard";
      icon = "mdi-account-key";
      description = "Accounts, passkeys and authorized applications";
    };
  };
in
lib.recursiveUpdate inventory (
  {
    services = { inherit auth; };
  }
  // lib.optionalAttrs (!homepageOnly) {
    infrastructure.depotLegacy = if webSSO then 19099 else inventory.services.depot.port;
    services = {
      inherit auth;
      romm.direct = false;
      depot = {
        direct = false;
        port = if webSSO then inventory.services.depot.port else 19099;
      };
      launcher = {
        direct = false;
        dns.enable = true;
        proxy.enable = true;
      };
      munda.direct = false;
    };
  }
)
