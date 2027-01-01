{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.arbor.observability.central;
  inherit (lib)
    mkEnableOption
    mkIf
    mkOption
    types
    ;
  loopback = "127.0.0.1";
  local = port: "${loopback}:${toString port}";
  prometheus = config.services.prometheus;
  prometheusAddress = local prometheus.port;
  blackboxAddress = local prometheus.exporters.blackbox.port;
  alertmanagerAddress = local prometheus.alertmanager.port;
  datasourceUid = "arbor-prometheus";
  ipv4 = types.strMatching "([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])(\\.([0-9]|[1-9][0-9]|1[0-9]{2}|2[0-4][0-9]|25[0-5])){3}";
  runtimeFile = types.addCheck (types.strMatching "/[a-zA-Z0-9_./-]+") (
    path: !builtins.hasContext path && !lib.hasPrefix "/nix/store/" path
  );
  links =
    description:
    mkOption {
      type = types.listOf (
        types.submodule {
          options = {
            title = mkOption { type = types.nonEmptyStr; };
            url = mkOption { type = types.strMatching "https?://[^[:space:]]+"; };
          };
        }
      );
      default = [ ];
      inherit description;
    };
  httpModule = {
    prober = "http";
    timeout = "5s";
    http = {
      preferred_ip_protocol = "ip4";
      follow_redirects = false;
    };
  };
  blackboxConfig = pkgs.writeText "arbor-blackbox.yml" (
    builtins.toJSON {
      modules = {
        http_2xx = httpModule;
        http_reachable = httpModule // {
          http = httpModule.http // {
            valid_status_codes = (lib.range 200 299) ++ [
              301
              302
              303
              307
              308
            ];
          };
        };
      };
    }
  );
  resolvConf = pkgs.writeText "arbor-blackbox-resolv.conf" ''
    ${lib.concatMapStringsSep "\n" (ip: "nameserver ${ip}") cfg.probeNameservers}
    options timeout:1 attempts:2
  '';
  securityEnabled = cfg.expectedSecurityChecks != { };
  identityProbe = lib.findFirst (probe: probe.service == "auth") null cfg.probes;
  identityEnabled = identityProbe != null;
  securityRules = import ./security-rules.nix {
    inherit lib;
    expected = cfg.expectedSecurityChecks;
  };
  rules = pkgs.writeText "arbor-alert-rules.yml" (
    builtins.toJSON {
      groups =
        (import ./rules.nix).groups
        ++ lib.optional securityEnabled securityRules
        ++ lib.optional identityEnabled (
          import ./identity-rules.nix {
            inherit lib;
            host = identityProbe.host;
            tlsHosts = lib.filter (
              host: lib.any (probe: probe.host == host && lib.hasPrefix "https://" probe.url) cfg.probes
            ) (builtins.attrNames cfg.nodeTargets);
          }
        );
    }
  );
  dashboards = import ./dashboards.nix {
    inherit
      lib
      pkgs
      datasourceUid
      securityEnabled
      identityEnabled
      ;
    inherit (cfg) grafana probes;
    controls = lib.unique (lib.flatten (builtins.attrValues cfg.expectedSecurityChecks));
    auditScanners =
      lib.filter
        (name: lib.any (checks: lib.elem name checks) (builtins.attrValues cfg.expectedSecurityChecks))
        [
          "lynis"
          "vulnix"
        ];
  };
in
{
  options.arbor.observability.central = {
    enable = mkEnableOption "central Arbor metrics, dashboards and alerts";
    nodeTargets = mkOption {
      type = types.attrsOf types.nonEmptyStr;
      default = { };
      example = {
        monitor = "127.0.0.1:9100";
        peer = "100.64.0.2:9100";
      };
      description = "Node Exporter targets by host name, including the HTTP port.";
    };
    expectedSecurityChecks = mkOption {
      type = types.attrsOf (types.listOf (types.strMatching "[a-z][a-z0-9-]*"));
      default = { };
      description = "Checks expected for each monitored node, including checks with no fresh result.";
    };
    probes = mkOption {
      default = [ ];
      description = "HTTP targets with labels that identify the individual service and route.";
      type = types.listOf (
        types.submodule {
          options = {
            url = mkOption {
              type = types.strMatching "https?://[^[:space:]]+";
              description = "Health URL sent to Blackbox Exporter.";
            };
            host = mkOption {
              type = types.nonEmptyStr;
              description = "Name of the host that provides the service.";
            };
            service = mkOption {
              type = types.nonEmptyStr;
              description = "Name of the monitored service.";
            };
            route = mkOption {
              type = types.enum [
                "direct"
                "proxy"
              ];
              description = "Path by which the monitored service is accessed.";
            };
            allowRedirect = mkEnableOption "redirect status codes as healthy for this HTTP target";
          };
        }
      );
    };
    probeNameservers = mkOption {
      type = types.listOf ipv4;
      default = [ ];
      description = "Optional IPv4 DNS servers used only by Blackbox Exporter.";
    };
    grafana = {
      storageTreemap = mkOption {
        type = types.nullOr (types.strMatching "/[a-zA-Z0-9/_-]+");
        default = null;
        description = "Optional path to a protected treemap on the Grafana origin.";
      };
      storageMapQueries = mkOption {
        type = types.attrsOf types.str;
        default = { };
        description = "Instant PromQL queries supplying the storage map's percentage and caption variables.";
      };
      storageMap = mkOption {
        type = types.lines;
        default = "";
        description = "Optional surveyed drive layout for Grafana's sanitized HTML text panel.";
      };
      registry.enable = mkEnableOption "the Arbor Registry and coordination dashboard";
      dashboardLinks = links "External navigation links shown on every provisioned dashboard.";
      serviceLinks = links "Application links shown on the HTTP probe status panel.";
      port = mkOption {
        type = types.port;
        default = 3200;
        description = "Loopback HTTP port for Grafana.";
      };
      rootUrl = mkOption {
        type = types.strMatching "https?://[^[:space:]]+";
        example = "https://grafana.example.org";
        default = "http://${local cfg.grafana.port}";
        description = "Canonical Grafana URL, including the scheme used by clients.";
      };
      adminPasswordFile = mkOption {
        type = runtimeFile;
        default = "/var/lib/arbor-observability/grafana-admin-password";
        description = "Root-readable runtime file containing the initial Grafana administrator password.";
      };
      secretKeyFile = mkOption {
        type = runtimeFile;
        default = "/var/lib/arbor-observability/grafana-secret-key";
        description = "Root-readable runtime file containing Grafana's persistent encryption key.";
      };
    };
  };

  config = mkIf cfg.enable {
    assertions = [
      {
        assertion = cfg.grafana.port > 0 && cfg.grafana.adminPasswordFile != cfg.grafana.secretKeyFile;
        message = "Arbor Grafana requires a nonzero port and separate password and encryption key files.";
      }
      {
        assertion = lib.all (
          host: cfg.nodeTargets ? ${host} && lib.allUnique cfg.expectedSecurityChecks.${host}
        ) (builtins.attrNames cfg.expectedSecurityChecks);
        message = "Expected Arbor security checks must be unique and attached to known node targets.";
      }
    ];

    services.prometheus = {
      enable = true;
      listenAddress = loopback;
      retentionTime = "15d";
      extraFlags = [ "--storage.tsdb.retention.size=10GB" ];
      globalConfig = {
        scrape_interval = lib.mkDefault "30s";
        evaluation_interval = lib.mkDefault "30s";
      };
      ruleFiles = [ rules ];
      scrapeConfigs = [
        {
          job_name = "node";
          static_configs = lib.mapAttrsToList (host: address: {
            labels.instance = host;
            targets = [ address ];
          }) cfg.nodeTargets;
        }
        {
          job_name = "grafana";
          static_configs = [
            {
              targets = [ (local cfg.grafana.port) ];
              labels.instance = "grafana";
            }
          ];
          metric_relabel_configs = [
            {
              source_labels = [ "__name__" ];
              action = "keep";
              regex = "grafana_((page|api|proxy)_response_status_total|api_dashboard_search_milliseconds_(sum|count)|stat_totals_dashboard)|process_start_time_seconds";
            }
          ];
        }
        {
          job_name = "arbor-monitoring";
          static_configs =
            lib.mapAttrsToList
              (name: address: {
                labels.instance = name;
                targets = [ address ];
              })
              {
                prometheus = prometheusAddress;
                blackbox = blackboxAddress;
                alertmanager = alertmanagerAddress;
              };
        }
      ]
      ++ lib.optional (cfg.probes != [ ]) {
        job_name = "http-probe";
        metrics_path = "/probe";
        static_configs = map (probe: {
          targets = [ probe.url ];
          labels = {
            inherit (probe) host service route;
            __param_module = if probe.allowRedirect then "http_reachable" else "http_2xx";
          };
        }) cfg.probes;
        relabel_configs = [
          {
            source_labels = [ "__address__" ];
            target_label = "__param_target";
          }
          {
            source_labels = [ "__param_target" ];
            target_label = "instance";
          }
          {
            target_label = "__address__";
            replacement = blackboxAddress;
          }
        ];
      };
      alertmanagers = [
        {
          static_configs = [ { targets = [ alertmanagerAddress ]; } ];
        }
      ];
      alertmanager = {
        enable = true;
        listenAddress = loopback;
        openFirewall = false;
        extraFlags = [ "--cluster.listen-address=" ];
        configuration = {
          route = {
            receiver = "local-only";
            group_by = [
              "alertname"
              "instance"
            ];
          };
          receivers = [ { name = "local-only"; } ];
        };
      };
      exporters.blackbox = {
        enable = true;
        listenAddress = loopback;
        openFirewall = false;
        configFile = blackboxConfig;
      };
    };

    systemd.services.prometheus-blackbox-exporter.serviceConfig.BindReadOnlyPaths = mkIf (
      cfg.probeNameservers != [ ]
    ) [ "${resolvConf}:/etc/resolv.conf" ];

    services.grafana = {
      # Grafana 13 distributes the Prometheus datasource separately.
      declarativePlugins = [ pkgs.grafanaPlugins.prometheus ];
      enable = true;
      openFirewall = false;
      settings = {
        server = {
          http_addr = loopback;
          http_port = cfg.grafana.port;
          root_url = cfg.grafana.rootUrl;
        };
        security = {
          admin_password = "$__file{/run/credentials/grafana.service/admin-password}";
          secret_key = "$__file{/run/credentials/grafana.service/secret-key}";
          cookie_secure = lib.hasPrefix "https://" cfg.grafana.rootUrl;
          disable_gravatar = true;
        };
        users.allow_sign_up = false;
        "auth.anonymous".enabled = false;
        analytics = {
          reporting_enabled = false;
          check_for_updates = false;
          check_for_plugin_updates = false;
        };
      };
      provision = {
        enable = true;
        datasources.settings.datasources = [
          {
            uid = datasourceUid;
            name = "Prometheus";
            type = "prometheus";
            access = "proxy";
            url = "http://${prometheusAddress}";
            isDefault = true;
            editable = false;
          }
        ];
        dashboards.settings.providers = [
          {
            name = "Arbor";
            folder = "Arbor";
            type = "file";
            options.path = toString dashboards;
          }
        ];
      };
    };

    systemd.services.grafana = {
      serviceConfig.LoadCredential = [
        "admin-password:${cfg.grafana.adminPasswordFile}"
        "secret-key:${cfg.grafana.secretKeyFile}"
      ];
      preStart = ''
        export LC_ALL=C
        password="$(<"$CREDENTIALS_DIRECTORY/admin-password")"
        key="$(<"$CREDENTIALS_DIRECTORY/secret-key")"
        if [[ "$password" =~ [^[:print:][:space:]] || "$key" =~ [^[:print:][:space:]] ||
              ! "$password" =~ [^[:space:]] || "$password" =~ ^[[:space:]]*admin[[:space:]]*$ ||
              ! "$key" =~ [^[:space:]] ]]; then
          echo "Grafana requires a non-default administrator password and a nonempty encryption key in ASCII." >&2
          exit 1
        fi
      '';
    };
  };
}
