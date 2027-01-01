{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.services;
  secure = cfg.identity.enable;
  homepageOnly = secure && cfg.identity.homepageOnly;
  webSSO = secure && !homepageOnly && cfg.identity.webSSO;
  media = lib.optionalAttrs (webSSO && cfg.identity.mediaAccess) (import ../../apps/media/grants.nix);
  inventory = import ./inventory.nix;
  snapshot = import ./snapshot.nix {
    inherit lib;
    inherit secure homepageOnly;
    mediaNames = builtins.attrNames media;
    inventory =
      if secure then
        import ./identity-inventory.nix {
          inherit
            lib
            inventory
            homepageOnly
            webSSO
            ;
        }
      else
        inventory;
  };
  inherit (snapshot)
    services
    hosts
    infrastructure
    zone
    ;
  host = config.networking.hostName;
  dashboardHosts = [
    zone
    "home.${zone}"
    snapshot.homepages.${host}.fqdn
  ]
  ++ lib.optional (!secure) hosts.${host};
  ingress = cfg.proxy.enable || cfg.homepage.enable;
  grafana = services.grafana or null;
  serveGrafanaWidget =
    cfg.homepage.enable && cfg.proxy.enable && grafana != null && host == grafana.host;
  widgetLocalUrl = "http://127.0.0.1:${toString infrastructure.homepageGrafanaWidget}";
  widgetUrl = if serveGrafanaWidget then widgetLocalUrl else null;
  direct = lib.filterAttrs (_: s: s.host == host && s.direct) services;
  tcp =
    lib.optional cfg.dns.enable infrastructure.dns
    ++ lib.optional ingress infrastructure.http
    ++ lib.optional secure infrastructure.https
    ++ lib.mapAttrsToList (_: s: s.proxy.port) (
      lib.filterAttrs (_: s: s.host == host && s.proxy.enable && s.proxy.port != null) services
    )
    ++ lib.mapAttrsToList (_: s: s.port) direct;
  udp = lib.optional cfg.dns.enable infrastructure.dns;
  guard = pkgs.writeText "arbor-services.nft" (
    import ./guard.nix {
      inherit lib tcp udp;
      blocked = lib.optionals (secure && !homepageOnly) (
        lib.mapAttrsToList (_: s: s.port) (
          lib.filterAttrs (_: s: s.host == host && (s.direct or false)) inventory.services
        )
        ++ lib.optionals (host == services.depot.host) [
          services.depot.port
          services.auth.port
        ]
      );
    }
  );
  # A fixed-IP socket survives interface recreation. Retry late address assignment
  # indefinitely without holding the host's boot transaction open.
  listener = {
    after = [ "tailscaled.service" ];
    startLimitIntervalSec = lib.mkForce 0;
    serviceConfig = {
      RestartSec = "10s";
    };
  };
in
{
  imports = [
    ./identity.nix
    ./annex.nix
    ./identity-resilience.nix
    ../../apps/homelable
    ../../apps/authentik/authentik.nix
    ../../apps/web-releases.nix
    ../../apps/homepage/release.nix
  ];
  options.arbor.services = {
    snapshot = lib.mkOption {
      type = lib.types.attrs;
      readOnly = true;
      default = snapshot;
      description = "Immutable service endpoints for optional local integrations.";
    };
    dns.enable = lib.mkEnableOption "authoritative Arbor DNS";
    proxy.enable = lib.mkEnableOption "local Arbor application ingress";
    depotProtection.enable = lib.mkEnableOption "Depot LAN inspection overlay and CrowdSec journal input";
    homepage.enable = lib.mkEnableOption "Arbor Homepage and its HTTP ingress";
    firewall.enable = lib.mkEnableOption "Arbor Tailscale firewall allowances";
  };
  config = {
    assertions = [
      {
        assertion = !cfg.depotProtection.enable || (cfg.proxy.enable && host == services.depot.host);
        message = "Depot protection needs the proxy host that runs Depot.";
      }
      {
        assertion =
          config.services.tailscale.enable
          && config.networking.firewall.enable
          && config.cluster.networking.networks.tailscale.enabled
          && config.cluster.networking.networks.tailscale.serviceExposure == "explicit-allowlist";
        message = "Arbor services require Tailscale, an explicit service allowlist and a firewall.";
      }
    ];
    cluster.networking.networks.tailscale.serviceExposure = "explicit-allowlist";
    environment.etc = {
      "arbor/services/depot-protection.yaml" = lib.mkIf cfg.depotProtection.enable {
        source = (import ./depot-protection.nix { inherit pkgs; }).overlay;
      };
      "arbor/services/inventory.json".text = builtins.toJSON snapshot;
      "arbor/services/ingress.nft".source = guard;
    }
    // lib.mapAttrs' (
      name: s:
      lib.nameValuePair "arbor/services/${name}.env" {
        text = ''
          ARBOR_SERVICE_NAME=${name}
          ARBOR_SERVICE_PORT=${toString s.port}
          ARBOR_SERVICE_HOST=${s.host}
          ARBOR_SERVICE_FQDN=${lib.optionalString s.dns.enable s.fqdn}
        '';
      }
    ) services;
    networking.firewall = lib.mkIf cfg.firewall.enable {
      interfaces.tailscale0 = {
        allowedTCPPorts = tcp;
        allowedUDPPorts = udp;
      };
      # One atomic transaction on firewall start/reload. Remove only our
      # table on stop, never flush a container runtime's rules.
      extraCommands = "${pkgs.nftables}/bin/nft -f ${guard}";
    };
    systemd.services.firewall.postStop = lib.mkIf cfg.firewall.enable ''
      ${pkgs.nftables}/bin/nft destroy table inet arbor_services
    '';
    services.coredns = lib.mkIf cfg.dns.enable {
      enable = true;
      config = import ./dns.nix {
        inherit
          lib
          pkgs
          snapshot
          host
          ;
      };
    };
    services.nginx = lib.mkIf ingress (
      if secure then
        import ../../apps/nginx/identity-proxy.nix {
          inherit pkgs;
          registryAdmin = (config.cluster.baoDelivery.enable or false) && webSSO && host == "r640-0";
          dashboards = inputs.arbor-observability.lib.dashboards;
          inherit
            lib
            snapshot
            host
            homepageOnly
            webSSO
            media
            ;
        }
      else
        import ../../apps/nginx/proxy.nix {
          inherit
            lib
            snapshot
            host
            dashboardHosts
            ;
          proxy = cfg.proxy.enable;
          homepage = cfg.homepage.enable;
        }
    );
    services.homepage-dashboard = lib.mkIf cfg.homepage.enable (
      import ../../apps/homepage/homepage.nix {
        inherit secure;
        inherit
          lib
          snapshot
          dashboardHosts
          widgetUrl
          ;
        crowdsecHost = if config.services.crowdsec.enable then host else null;
        dashboards = inputs.arbor-observability.lib.dashboards;
      }
    );
    systemd.services = {
      coredns = lib.mkIf cfg.dns.enable listener;
      nginx = lib.mkIf ingress listener;
      homepage-dashboard = lib.mkIf cfg.homepage.enable {
        environment.HOSTNAME = "127.0.0.1";
        restartTriggers = [ config.environment.etc."homepage-dashboard/services.yaml".source ];
      };
      arbor-homepage-crowdsec-widget = lib.mkIf (cfg.homepage.enable && config.services.crowdsec.enable) (
        let
          api = config.services.crowdsec.settings.config.api;
          python = pkgs.python3.withPackages (ps: [ ps.pyyaml ]);
        in
        {
          description = "Local CrowdSec counts for Arbor Homepage";
          wantedBy = [ "multi-user.target" ];
          wants = [ "crowdsec.service" ];
          after = [ "crowdsec.service" ];
          partOf = [ "crowdsec.service" ];
          serviceConfig = {
            ExecStart = "${python}/bin/python ${./homepage-crowdsec-widget.py} ${toString infrastructure.homepageCrowdsecWidget} ${api.server.listen_uri} ${config.services.crowdsec.package.version}";
            LoadCredential = "crowdsec.yaml:${api.client.credentials_path}";
            DynamicUser = true;
            IPAddressDeny = "any";
            IPAddressAllow = "localhost";
            RestrictAddressFamilies = [ "AF_INET" ];
            Restart = "on-failure";
          };
        }
      );
      arbor-homepage-grafana-widget = lib.mkIf serveGrafanaWidget (
        import ./homepage-grafana-widget.nix {
          inherit lib pkgs;
          grafanaPort = grafana.port;
          listenPort = infrastructure.homepageGrafanaWidget;
          dashboards = inputs.arbor-observability.lib.dashboards;
        }
      );
    };
  };
}
