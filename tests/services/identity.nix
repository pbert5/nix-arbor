{
  config,
  pkgs,
  lib,
}:
let
  secure =
    host:
    (config.flake.nixosConfigurations.${host}.extendModules {
      modules = [ { arbor.services.identity.enable = true; } ];
    }).config;
  fixture =
    host:
    let
      c = secure host;
      s = c.arbor.services.snapshot;
      cards = lib.concatMap (group: group."Nix Arbor" or [ ]) c.services.homepage-dashboard.services;
      tcp = c.networking.firewall.interfaces.tailscale0.allowedTCPPorts;
    in
    assert builtins.elem 443 tcp;
    assert lib.all (port: !(builtins.elem port tcp)) [
      8095
      9000
      19095
      19096
      19097
      19099
    ];
    assert s.records."auth.arbor.home.arpa" == [ s.hosts.r640-0 ];
    assert lib.any (
      card: card.Registry.href or null == "${s.services.grafana.url}/arbor/registry"
    ) cards;
    assert lib.any (
      card: card.Coordination.href or null == "${s.services.grafana.url}/arbor/coordination"
    ) cards;
    assert lib.all (app: !app.direct && lib.hasPrefix "https://" app.url) (
      builtins.attrValues s.services
    );
    assert
      host != "r640-0"
      || (
        c.virtualisation.oci-containers.containers.arbor-authentik-server.ports == [ "127.0.0.1:9000:9000" ]
        && c.services.grafana.settings.server.root_url == "https://grafana.arbor.home.arpa"
        && lib.all (
          p: p.route == "proxy" && lib.hasPrefix "https://" p.url
        ) c.arbor.observability.central.probes
      );
    assert c.systemd.services.homepage-dashboard.environment.HOSTNAME == "127.0.0.1";
    {
      nginx = c.environment.etc."nginx/nginx.conf".source;
      guard = c.environment.etc."arbor/services/ingress.nft".source;
      ip = s.hosts.${host};
    };
  fixtures = pkgs.writeText "identity.json" (
    builtins.toJSON (lib.genAttrs [ "r640-0" "t320-0" ] fixture)
  );
in
assert import ./romm-identity.nix config.flake.nixosConfigurations.t320-0;
pkgs.runCommand "arbor-identity"
  {
    nativeBuildInputs = with pkgs; [
      bash
      openssl
      nginx
      python3
    ];
  }
  ''
    bash ${../../scripts/arbor-identity-ca} "$PWD/pki"
    python3 ${./trust-ca.py} ${../../tools/arbor}/trust-ca
    python3 ${./identity.py} ${fixtures}
    touch "$out"
  ''
