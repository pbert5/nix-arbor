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
  securityChecks =
    host:
    import ./observability-security.nix {
      inherit lib;
      address = hosts.${host};
      remote = host != grafana.host;
    };
  localNode = { config, pkgs, ... }: {
    systemd.services.arbor-security-observability.postStart = builtins.readFile ./audit-counts.sh;
    arbor.observability.node = {
      enable = true;
      port = infrastructure.nodeExporter;
      securityChecks = lib.mapAttrs (
        name: script:
        pkgs.writeShellScript "arbor-check-${name}" (script {
          inherit config pkgs;
        })
      ) (securityChecks config.networking.hostName);
    };
  };
  remotes = lib.filterAttrs (
    _: machine: builtins.elem "observabilityNode" machine.machine.profiles
  ) machines;
  nodeTargets = lib.mapAttrs (name: _: endpoint hosts.${name}) remotes // {
    ${grafana.host} = endpoint "127.0.0.1";
  };
  homepageProbes = lib.mapAttrsToList (host: page: {
    inherit host;
    service = "homepage-${host}";
    route = "proxy";
    url = page.url + "/";
    allowRedirect = false;
  }) snapshot.homepages;
  probes =
    homepageProbes
    ++ lib.concatMap (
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
    ({ config, pkgs, ... }: {
      services.grafana.provision.dashboards.settings.providers = [
        {
          name = "Arbor audits";
          folder = "Arbor";
          type = "file";
          options.path = toString (
            pkgs.writeTextDir "audits.json" (
              builtins.toJSON {
                uid = "arbor-audits";
                title = "Security audit findings";
                schemaVersion = 39;
                refresh = "1m";
                panels =
                  lib.imap0
                    (i: scanner: {
                      id = i + 1;
                      title = if scanner == "lynis" then "Lynis warnings" else "Vulnix derivations with advisories";
                      type = "stat";
                      gridPos = {
                        x = i * 12;
                        y = 0;
                        w = 12;
                        h = 8;
                      };
                      datasource = {
                        type = "prometheus";
                        uid = "arbor-prometheus";
                      };
                      targets = [
                        {
                          refId = "A";
                          instant = true;
                          range = false;
                          legendFormat = "{{instance}}";
                          expr = ''arbor_audit_findings{job="node",check="${scanner}"} and on(instance,check) (arbor_security_check_state == 1)'';
                        }
                      ];
                    })
                    [
                      "lynis"
                      "vulnix"
                    ];
              }
            )
          );
        }
      ];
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
        inherit nodeTargets probes;
        expectedSecurityChecks = lib.mapAttrs (
          host: _: builtins.attrNames (securityChecks host)
        ) nodeTargets;
        probeNameservers = lib.unique ([ collector ] ++ builtins.attrValues hosts);
        grafana = {
          inherit (grafana) port;
          rootUrl = grafana.url;
          dashboardLinks = lib.mapAttrsToList (host: page: {
            title = "Arbor Homepage (${host})";
            inherit (page) url;
          }) snapshot.homepages;
          serviceLinks =
            map
              (service: {
                title = service.homepage.name;
                inherit (service) url;
              })
              (
                builtins.filter (service: service.name != grafana.name && service.homepage.enable) (
                  builtins.attrValues services
                )
              );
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
