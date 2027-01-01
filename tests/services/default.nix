{
  config,
  lib,
  pkgs,
}:
let
  # Keep exercising the original HTTP-only recovery profile.
  legacy =
    host:
    (config.flake.nixosConfigurations.${host}.extendModules {
      modules = [ { arbor.services.identity.enable = false; } ];
    }).config;
  snapshot = (legacy "r640-0").arbor.services.snapshot;
  fixture =
    host: ip:
    let
      c = legacy host;
      firewall = c.networking.firewall;
      tail = firewall.interfaces.tailscale0;
      direct = lib.filterAttrs (_: s: s.host == host && s.direct) snapshot.services;
      ports = [
        53
        80
      ]
      ++ lib.mapAttrsToList (_: s: s.port) direct;
      homepage = c.services.homepage-dashboard;
      etc = c.environment.etc;
    in
    assert lib.all (
      p: builtins.elem p tail.allowedTCPPorts && !(builtins.elem p firewall.allowedTCPPorts)
    ) ports;
    assert builtins.elem 53 tail.allowedUDPPorts && !(builtins.elem 53 firewall.allowedUDPPorts);
    assert !(builtins.elem 443 tail.allowedTCPPorts);
    assert c.services.openssh.enable && builtins.elem 22 firewall.allowedTCPPorts;
    assert
      host != "r640-0"
      || (
        c.programs.mosh.enable
        &&
          tail.allowedUDPPortRanges == [
            {
              from = 60000;
              to = 61000;
            }
          ]
      );
    assert lib.hasInfix (builtins.unsafeDiscardStringContext "nft -f ${
      etc."arbor/services/ingress.nft".source
    }") firewall.extraCommands;
    assert lib.hasInfix "ARBOR_SERVICE_FQDN=\n" etc."arbor/services/launcher.env".text;
    assert builtins.elem "--accept-dns=false" c.services.tailscale.extraSetFlags;
    assert c.cluster.networking.networks.publicYggPeering.serviceExposure == "none";
    assert homepage.enable == (host == "r640-0");
    assert
      !homepage.enable || c.systemd.services.homepage-dashboard.environment.HOSTNAME == "127.0.0.1";
    assert
      !homepage.enable
      ||
        c.systemd.services.arbor-homepage-crowdsec-widget.serviceConfig.LoadCredential
        == "crowdsec.yaml:/var/lib/crowdsec/data/local_api_credentials.yaml";
    assert c.services.crowdsec.settings.config.api.server.listen_uri == "127.0.0.1:8080";
    assert
      !(builtins.elem snapshot.infrastructure.homepageCrowdsecWidget (
        tail.allowedTCPPorts ++ firewall.allowedTCPPorts
      ));
    assert !homepage.openFirewall && homepage.docker == { };
    assert (builtins.fromJSON etc."arbor/services/inventory.json".text) == snapshot;
    assert lib.hasInfix "ARBOR_SERVICE_PORT=19096" etc."arbor/services/depot.env".text;
    {
      inherit ip;
      core = c.services.coredns.config;
      nginx = etc."nginx/nginx.conf".source;
      allowedHosts = if homepage.enable then homepage.allowedHosts else null;
      dashboard = lib.mapAttrs' (
        name: entry: lib.nameValuePair (lib.removePrefix "homepage-dashboard/" name) entry.source
      ) (lib.filterAttrs (name: _: lib.hasPrefix "homepage-dashboard/" name) etc);
    };
  t320 = legacy "t320-0";
  romm = t320.virtualisation.oci-containers.containers.romm;
  fixtures = pkgs.writeText "arbor-fixtures.json" (
    builtins.toJSON {
      inherit snapshot;
      hosts = lib.mapAttrs fixture snapshot.hosts;
      grafanaDashboards =
        (builtins.head (legacy "r640-0").services.grafana.provision.dashboards.settings.providers)
        .options.path;
    }
  );
in
assert import ./inventory.nix { inherit lib; };
assert romm.ports == [ "127.0.0.1:8095:8080" ];
assert t320.systemd.sockets.romm-direct.listenStreams == [ "100.97.17.20:8095" ];
assert t320.systemd.sockets.romm-direct.socketConfig.FreeBind;
assert lib.hasSuffix " 127.0.0.1:8095" t320.systemd.services.romm-direct.serviceConfig.ExecStart;
assert romm.environment.ROMM_BASE_URL == snapshot.services.romm.url;
assert
  (legacy "r640-0").systemd.services.arbor-homepage-grafana-widget.serviceConfig.LoadCredential
  == "grafana-token:/var/lib/arbor-observability/homepage-grafana-token";
assert !(t320.systemd.services ? arbor-homepage-grafana-widget);
assert !(t320.systemd.services ? arbor-homepage-crowdsec-widget);
pkgs.runCommand "arbor-services"
  {
    nativeBuildInputs = with pkgs; [
      (python3.withPackages (ps: [ ps.pyyaml ]))
      coredns
      bind.dnsutils
      nginx
      homepage-dashboard
      nodejs
      prometheus.cli
    ];
  }
  ''
    node ${./treemap.cjs} ${../../config/services/storage/treemap.js}
    python3 ${./integration.py} ${fixtures} ${../../config/services/homepage-grafana-widget.py} ${../../config/services/homepage-crowdsec-widget.py}
    touch "$out"
  ''
