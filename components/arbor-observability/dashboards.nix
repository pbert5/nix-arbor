{
  lib,
  pkgs,
  datasourceUid,
  securityEnabled,
  auditScanners,
  controls,
  probes,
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
    {
      uid,
      title,
      tags ? [ "arbor" ],
      ...
    }:
    panels:
    pkgs.writeText "${uid}.json" (
      builtins.toJSON {
        inherit uid title tags;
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
  at =
    x: y: w: h: entry:
    entry
    // {
      gridPos = {
        inherit
          x
          y
          w
          h
          ;
      };
    };
  snapshot =
    entry:
    (instantStat entry)
    // {
      options = {
        graphMode = "none";
        textMode = "value_and_name";
        colorMode = if entry.fieldConfig.defaults ? mappings then "value" else "none";
      };
    };
  gauge =
    entry:
    (instantStat entry)
    // {
      type = "bargauge";
      options = {
        orientation = "horizontal";
        displayMode = "basic";
        showUnfilled = true;
      };
      fieldConfig.defaults = entry.fieldConfig.defaults // {
        min = 0;
        max = 100;
        color.mode = "thresholds";
        thresholds = {
          mode = "absolute";
          steps = [
            {
              color = "green";
              value = null;
            }
            {
              color = "orange";
              value = 80;
            }
            {
              color = "red";
              value = 90;
            }
          ];
        };
      };
    };
  status =
    down: up: entry:
    entry
    // {
      fieldConfig.defaults = {
        color.mode = "thresholds";
        mappings = [
          {
            type = "value";
            options = {
              "0" = {
                text = down;
                color = "red";
              };
              "1" = {
                text = up;
                color = "green";
              };
            };
          }
        ];
      };
    };
  timeline =
    entry:
    entry
    // {
      type = "state-timeline";
      options = {
        mergeValues = true;
        showValue = "never";
        legend.showLegend = false;
      };
    };
  host = "{{instance}}";
  mount = "{{instance}} · {{mountpoint}}";
  route = "{{service}} · {{route}} · {{host}}";
  nodeHealth = status "Unreachable" "Up" (
    panel "Host map · node exporter" "short" ''up{job="node"}'' host
  );
  cpu = panel "CPU utilization" "percent" ''
    100 * (1 - avg by(instance) (rate(node_cpu_seconds_total{job="node", mode="idle"}[5m])))
  '' host;
  memory = panel "Memory utilization" "percent" ''
    100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})
  '' host;
  filesystems = ''job="node",fstype!~"tmpfs|devtmpfs|overlay|squashfs|ramfs|autofs"'';
  availableSpace = panel "Available filesystem space" "bytes" ''
    node_filesystem_avail_bytes{${filesystems}}
  '' mount;
  probe = status "Failed" "Passed" (
    panel "Probe success" "short" ''probe_success{job="http-probe"}'' route
  );
  successRate =
    title: metric: legend:
    snapshot (panel title "percent" "100 * avg_over_time(${metric}[$__range])" legend)
    // {
      description = "Percentage of successful samples in the selected range. Missing samples are excluded.";
    };
  directory = title: tag: {
    inherit title;
    type = "dashlist";
    options = {
      keepTime = true;
      showSearch = true;
      showStarred = false;
      showHeadings = false;
      showFolderNames = false;
      tags = [ tag ];
      maxItems = 100;
    };
  };
  securityState =
    title: expr: legend:
    (panel title "short" expr legend)
    // {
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
    };
  auditQuery =
    scanner:
    ''arbor_audit_findings{job="node",check="${scanner}"} and on(instance,check) (arbor_security_check_state == 1)'';
  auditPanels = lib.imap0 (
    i: scanner:
    instantStat (
      panel (
        if scanner == "lynis" then "Lynis warnings" else "Vulnix derivations with advisories"
      ) "short" (auditQuery scanner) "{{instance}}"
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
    securityState "Security controls" "arbor_security_check_state"
      "{{instance}} · {{check}}";
in
pkgs.linkFarm "arbor-observability-dashboards" (
  {
    "hosts.json" = dashboard catalog.hosts [
      (at 0 0 8 5 (
        (snapshot nodeHealth)
        // {
          options = {
            colorMode = "background_solid";
            graphMode = "none";
            textMode = "value_and_name";
          };
        }
      ))
      (at 8 0 9 5 (
        snapshot (
          panel "Uptime since boot" "dtdurations" ''time() - node_boot_time_seconds{job="node"}'' host
        )
      ))
      (at 17 0 7 5 (directory "Arbor dashboards" "arbor"))
      (at 0 5 12 5 (gauge cpu))
      (at 12 5 12 5 (gauge memory))
      (at 0 10 12 7 (cpu // { title = "CPU history"; }))
      (at 12 10 12 7 (memory // { title = "Memory history"; }))
      (at 0 17 12 9 (
        gauge (
          panel "Writable filesystems · used and reserved" "percent" ''
            sort_desc(
              100 * (1 - node_filesystem_avail_bytes{${filesystems}} / (node_filesystem_size_bytes{job="node"} > 0))
              and on(instance,device,mountpoint) (node_filesystem_readonly{job="node"} == 0)
            )
          '' mount
        )
      ))
      (at 12 17 12 9 availableSpace)
      (at 0 26 12 6 (panel "Five-minute load" "short" ''node_load5{job="node"}'' host))
      (at 12 26 12 6 (successRate "Node scrape success" ''up{job="node"}'' host))
      (at 0 32 24 5 (timeline (nodeHealth // { title = "Node exporter reachability"; })))
    ];
    "services.json" = dashboard catalog.services [
      (at 0 0 16 10 (timeline (probe // { links = grafana.serviceLinks; })))
      (at 16 0 8 10 (directory "Service dashboards" "arbor-service"))
      (at 0 27 24 8 (successRate "HTTP probe success rate" ''probe_success{job="http-probe"}'' route))
      (at 0 10 12 8 (panel "HTTP status" "short" ''probe_http_status_code{job="http-probe"}'' route))
      (at 12 10 12 8 (panel "HTTP probe duration" "s" ''probe_duration_seconds{job="http-probe"}'' route))
      (at 0 18 16 9 (
        timeline (
          status "Unavailable" "Collected" (panel "Probe collection" "short" ''up{job="http-probe"}'' route)
        )
      ))
      (at 16 18 8 9 (
        timeline (
          status "Down" "Up" (panel "Monitoring component health" "short" ''up{job="arbor-monitoring"}'' host)
        )
      ))
    ];
  }
  // (import ./detail-dashboards.nix {
    inherit
      lib
      dashboard
      panel
      snapshot
      status
      timeline
      successRate
      at
      controls
      probes
      securityState
      auditScanners
      auditQuery
      host
      ;
  })
  // lib.optionalAttrs securityEnabled {
    "security.json" = securityDashboard [
      (
        (instantStat securityStatus)
        // {
          gridPos = {
            x = 0;
            y = 0;
            w = 16;
            h = 14;
          };
          options = {
            colorMode = "value";
            graphMode = "none";
            textMode = "value_and_name";
          };
        }
      )
      (at 16 0 8 14 (directory "Control dashboards" "arbor-control"))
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
