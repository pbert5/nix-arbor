{
  lib,
  machines,
  snapshot,
  component,
}:
let
  inherit (snapshot) infrastructure hosts services;
  grafana = services.grafana;
  collector = hosts.${grafana.host};
  endpoint = address: "${address}:${toString infrastructure.nodeExporter}";
  localNode = {
    arbor.observability.node = {
      enable = true;
      port = infrastructure.nodeExporter;
    };
  };
  remotes = lib.filterAttrs (
    name: _: builtins.elem "observabilityNode" machines.${name}.machine.profiles
  ) hosts;
  probes = lib.concatMap (
    service:
    let
      target = route: url: {
        inherit route;
        inherit (service) host;
        service = service.name;
        url = url + service.healthPath;
        allowRedirect = service.healthPath == "/";
      };
    in
    lib.optional service.direct (target "direct" service.directUrl)
    ++ lib.optional (service.dns.enable && service.proxy.enable) (target "proxy" service.url)
  ) (builtins.attrValues services);
in
{
  observabilityCentral = [
    component.nixosModules.default
    localNode
    ({ config, ... }: {
      assertions = [
        {
          assertion =
            config.networking.hostName == grafana.host
            && config.arbor.services.dns.enable
            && config.arbor.services.proxy.enable;
          message = "The central observability profile belongs on the Grafana inventory host with Arbor DNS and ingress enabled.";
        }
      ];
      services.prometheus = {
        port = infrastructure.prometheus;
        alertmanager.port = infrastructure.alertmanager;
        exporters.blackbox.port = infrastructure.blackbox;
      };
      arbor.observability.central = {
        enable = true;
        nodeTargets = lib.mapAttrs (_: endpoint) remotes // {
          ${grafana.host} = endpoint "127.0.0.1";
        };
        inherit probes;
        probeNameservers = lib.unique ([ collector ] ++ builtins.attrValues hosts);
        grafana = {
          inherit (grafana) port;
          rootUrl = grafana.url;
        };
      };
    })
  ];
  observabilityNode = [
    component.nixosModules.node
    localNode
    ({ config, ... }: {
      assertions = [
        {
          assertion = config.services.tailscale.enable;
          message = "The monitored Arbor profile requires Tailscale.";
        }
      ];
      arbor.observability.node.remote = {
        address = hosts.${config.networking.hostName};
        collectorAddress = collector;
      };
    })
  ];
}
