{
  lib,
  snapshot,
  media,
}:
let
  inherit (snapshot) services zone;
  ingress = id: {
    service_name = services.${id}.homepage.name;
    host = services.${id}.url;
  };
  entry = service_name: path: {
    inherit service_name;
    host = "https://${path}";
  };
  mediaNames = lib.foldl' lib.mergeAttrs { } (builtins.attrValues (import ../media/cards.nix));
in
{
  r640-0.docker = {
    arbor-authentik-server = [ (ingress "auth") ];
    arbor-homelable = [ (ingress "homelable") ];
    warhammer-home-1 = [ (ingress "launcher") ];
    warhammer-munda-web-1 = [ (ingress "munda") ];
    depot-web-1 = [ (ingress "depot") ];
    arbor-hydrus = [
      (entry "Hydrui" "r640-0.${zone}/hydrui/")
      (entry "Hydrus Network" "r640-0.${zone}/hydrus/")
    ];
  };
  r640-0.host = [
    (entry "Homepage" "${zone}/")
    (ingress "grafana")
    (entry "Desktop" "${zone}/desktop/")
    (entry "Git-annex" "r640-0.${zone}/annex/")
  ];
  t320-0.host = [ (entry "Git-annex" "t320-0.${zone}/annex/") ];
  t320-0.podman.romm = [ (ingress "romm") ];
  t320-0.docker = lib.optionalAttrs media (
    lib.mapAttrs' (
      id: name: lib.nameValuePair "arbor-media-${id}-1" [ (entry name "${id}.${zone}/") ]
    ) mediaNames
  );
}
