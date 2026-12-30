{
  lib,
  pkgs,
  datasourceUid,
  securityEnabled,
  auditScanners,
  grafana,
}:
let
  catalog = import ./dashboard-catalog.nix;
  available =
    with catalog;
    [
      hosts
      services
    ]
    ++ lib.optional securityEnabled security;
  dashboardLink = keepTime: { title, url }: {
    inherit title url keepTime;
    type = "link";
    icon = "external link";
    includeVars = false;
    targetBlank = false;
  };
  datasource = {
    type = "prometheus";
    uid = datasourceUid;
  };
  panel = title: unit: expr: legendFormat: {
    inherit title datasource;
    type = "timeseries";
    fieldConfig.defaults = { inherit unit; };
    targets = [
      {
        inherit datasource expr legendFormat;
        refId = "A";
      }
    ];
  };
  dashboard =
    { uid, title, ... }:
    panels:
    pkgs.writeText "${uid}.json" (
      builtins.toJSON {
        inherit uid title;
        links =
          map (dashboardLink true) (
            map (entry: {
              inherit (entry) title;
              url = lib.removeSuffix "/" grafana.rootUrl + entry.path;
            }) (builtins.filter (entry: entry.uid != uid) available)
          )
          ++ map (dashboardLink false) grafana.dashboardLinks;
        schemaVersion = 39;
        refresh = "1m";
        time = {
          from = "now-6h";
          to = "now";
        };
        panels = lib.imap0 (
          i: entry:
          entry
          // {
            id = i + 1;
            gridPos =
              entry.gridPos or {
                x = lib.mod i 2 * 12;
                y = builtins.div i 2 * 8;
                w = 12;
                h = 8;
              };
          }
        ) panels;
      }
    );
  instantStat =
    entry:
    entry
    // {
      type = "stat";
      targets = map (
        target:
        target
        // {
          instant = true;
          range = false;
        }
      ) entry.targets;
    };
  auditPanels = lib.imap0 (
    i: scanner:
    instantStat (
      panel (if scanner == "lynis" then "Lynis warnings" else "Vulnix derivations with advisories")
        "short"
        ''arbor_audit_findings{job="node",check="${scanner}"} and on(instance,check) (arbor_security_check_state == 1)''
        "{{instance}}"
    )
    // {
      gridPos = {
        x = i * 12;
        y = 22;
        w = 12;
        h = 8;
      };
    }
  ) auditScanners;
  securityDashboard = panels: dashboard catalog.security (panels ++ auditPanels);
  securityStatus =
    panel "Security controls" "short" "arbor_security_check_state"
      "{{instance}} · {{check}}";
in
pkgs.linkFarm "arbor-observability-dashboards" (
  {
    "hosts.json" = dashboard catalog.hosts [
      (panel "CPU utilization" "percent" ''
        100 * (1 - avg by(instance) (rate(node_cpu_seconds_total{job="node", mode="idle"}[5m])))
      '' "{{instance}}")
      (panel "Memory utilization" "percent" ''
        100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})
      '' "{{instance}}")
      (panel "Five-minute load" "short" ''node_load5{job="node"}'' "{{instance}}")
      (panel "Available filesystem space" "bytes" ''
        node_filesystem_avail_bytes{job="node",fstype!~"tmpfs|devtmpfs|overlay|squashfs|ramfs|autofs"}
      '' "{{instance}} {{mountpoint}}")
    ];
    "services.json" = dashboard catalog.services [
      (
        (panel "Probe success (1 = healthy)" "short" ''probe_success{job="http-probe"}''
          "{{service}} ({{route}})"
        )
        // {
          links = grafana.serviceLinks;
        }
      )
      (panel "HTTP status" "short" ''probe_http_status_code{job="http-probe"}'' "{{service}} ({{route}})")
      (panel "HTTP probe duration" "s" ''probe_duration_seconds{job="http-probe"}''
        "{{service}} ({{route}})"
      )
      (panel "Monitoring component health (1 = up)" "short" ''up{job="arbor-monitoring"}'' "{{instance}}")
    ];
  }
  // lib.optionalAttrs securityEnabled {
    "security.json" = securityDashboard [
      (
        (instantStat securityStatus)
        // {
          gridPos = {
            x = 0;
            y = 0;
            w = 24;
            h = 14;
          };
          options = {
            colorMode = "value";
            graphMode = "none";
            textMode = "value_and_name";
          };
          fieldConfig.defaults.mappings = [
            {
              type = "value";
              options = {
                "-1" = {
                  text = "Unknown";
                  color = "orange";
                };
                "0" = {
                  text = "Failing";
                  color = "red";
                };
                "1" = {
                  text = "Healthy";
                  color = "green";
                };
                "2" = {
                  text = "Awaiting result";
                  color = "blue";
                };
              };
            }
          ];
        }
      )
      (
        (panel "Failing checks by host" "short" "sum by(instance) (arbor_security_check_state == bool 0)"
          "{{instance}}"
        )
        // {
          gridPos = {
            x = 0;
            y = 14;
            w = 12;
            h = 8;
          };
        }
      )
      (
        (panel "Unknown checks by host" "short" "sum by(instance) (arbor_security_check_state == bool -1)"
          "{{instance}}"
        )
        // {
          gridPos = {
            x = 12;
            y = 14;
            w = 12;
            h = 8;
          };
        }
      )
    ];
  }
)
