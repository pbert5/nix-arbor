{
  lib,
  pkgs,
  datasourceUid,
  securityEnabled,
  identityEnabled,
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
    ++ lib.optional securityEnabled security
    ++ lib.optional identityEnabled identity
    ++ lib.optional grafana.registry.enable registry;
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
      pages ? { },
      variables ? [ ],
      ...
    }:
    panels:
    pkgs.writeText "${uid}.json" (
      builtins.toJSON {
        inherit uid title tags;
        ${if variables == [ ] then null else "templating"} = {
          list = variables;
        };
        links =
          map (dashboardLink true) (
            map (entry: {
              inherit (entry) title;
              url = lib.removeSuffix "/" grafana.rootUrl + entry.path;
            }) (builtins.filter (entry: entry.uid != uid) available)
          )
          ++ map (dashboardLink false) grafana.dashboardLinks
          ++ lib.mapAttrsToList (
            name: path:
            (dashboardLink false {
              title = "Open " + name;
              url = lib.removeSuffix "/" grafana.rootUrl + path;
            })
            // {
              targetBlank = true;
            }
          ) pages;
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
        wideLayout = false;
        text = {
          titleSize = 13;
          valueSize = 29;
        };
        textMode = "value_and_name";
        colorMode = if entry.fieldConfig.defaults ? mappings then "value" else "none";
      };
    };
  ui = import ./panels.nix {
    inherit
      lib
      panel
      snapshot
      timeline
      status
      securityState
      ;
  };
  gauge = ui.meter 100 80 90;
  status =
    down: up: entry:
    entry
    // {
      fieldConfig.defaults = {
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
                color = "#39B7A0";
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
        rowHeight = 0.58;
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
  cpu = ui.chart "CPU utilization" "percent" ''
    100 * (1 - avg by(instance) (rate(node_cpu_seconds_total{job="node", mode="idle"}[5m])))
  '' host;
  memory = ui.chart "Memory utilization" "percent" ''
    100 * (1 - node_memory_MemAvailable_bytes{job="node"} / node_memory_MemTotal_bytes{job="node"})
  '' host;
  filesystems = ''job="node",fstype!~"tmpfs|devtmpfs|overlay|squashfs|ramfs|autofs"'';
  storage = import ./storage-dashboard.nix {
    inherit (grafana) storageMap storageMapQueries storageTreemap;
    inherit
      lib
      ui
      datasource
      filesystems
      ;
  };
  storageLink = {
    inherit (storage) title;
    url = lib.removeSuffix "/" grafana.rootUrl + "/d/" + storage.uid;
  };
  availableSpace = ui.chart "Available filesystem space" "bytes" ''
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
              color = "#39B7A0";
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
    at (i * 12) 20 12 5 (
      ui.value (
        if scanner == "lynis" then "Lynis warnings" else "Vulnix · affected derivations"
      ) "short" (auditQuery scanner) host
    )
  ) auditScanners;
  checkCount =
    title: state:
    lib.recursiveUpdate
      (ui.value title "short" "sum by(instance) (arbor_security_check_state == bool ${state})" host)
      {
        options.colorMode = "value";
        fieldConfig.defaults.thresholds = {
          mode = "absolute";
          steps = [
            {
              color = "#8D99AC";
              value = null;
            }
            {
              color =
                {
                  "0" = "red";
                  "-1" = "orange";
                  "1" = "green";
                  "2" = "blue";
                }
                .${state};
              value = 1;
            }
          ];
        };
      };
  diskRate =
    direction: metric:
    ui.chart direction "Bps"
      ''sum by(instance) (rate(node_disk_${metric}_bytes_total{job="node",device!~"loop.*|ram.*|dm-.*"}[5m]))''
      host;
in
pkgs.linkFarm "arbor-observability-dashboards" (
  {
    "arbor-disks.json" = dashboard storage storage.panels;
    "hosts.json" = dashboard catalog.hosts [
      (at 0 0 7 5 (snapshot nodeHealth))
      (at 7 0 10 5 (
        ui.value "Uptime since boot" "dtdurations" ''time() - node_boot_time_seconds{job="node"}'' host
      ))
      (at 17 0 7 5 (directory "Arbor dashboards" "arbor"))
      (at 0 5 6 6 (gauge cpu))
      (at 6 5 6 6 (cpu // { title = "CPU history"; }))
      (at 12 5 6 6 (gauge memory))
      (at 18 5 6 6 (memory // { title = "Memory history"; }))
      (at 0 11 12 9 (
        gauge (
          panel "Writable filesystems · used and reserved" "percent" ''
            sort_desc(
              100 * (1 - node_filesystem_avail_bytes{${filesystems}} / (node_filesystem_size_bytes{job="node"} > 0))
              and on(instance,device,mountpoint) (node_filesystem_readonly{job="node"} == 0)
            )
          '' mount
        )
      ))
      (at 12 11 12 9 (availableSpace // { links = [ storageLink ]; }))
      (at 0 20 12 6 (diskRate "Disk reads" "read"))
      (at 12 20 12 6 (diskRate "Disk writes" "written"))
      (at 0 26 12 6 (ui.chart "Five-minute load" "short" ''node_load5{job="node"}'' host))
      (at 12 26 12 6 (successRate "Node scrape success" ''up{job="node"}'' host))
      (at 0 32 24 5 (timeline (nodeHealth // { title = "Node exporter reachability"; })))
    ];
    "services.json" = dashboard catalog.services [
      (at 0 0 16 10 (timeline (probe // { links = grafana.serviceLinks; })))
      (at 16 0 8 14 (directory "Service dashboards" "arbor-service"))
      (at 0 10 5 4 (ui.value "Routes passing" "short" ''sum(probe_success{job="http-probe"})'' "Now"))
      (at 5 10 5 4 (
        ui.value "Routes failing" "short" ''sum(probe_success{job="http-probe"} == bool 0)'' "Now"
      ))
      (at 10 10 6 4 (
        ui.value "Missing probes" "short" ''sum(up{job="http-probe"} == bool 0)'' "Scrape failures"
      ))
      (at 0 14 14 10 (
        (instantStat (
          panel "Response time · p95" "s"
            ''sort_desc(quantile_over_time(0.95, probe_duration_seconds{job="http-probe"}[$__range]))''
            route
        ))
        // {
          type = "bargauge";
          fieldConfig.defaults = {
            unit = "s";
            min = 0;
            color = {
              mode = "fixed";
              fixedColor = "#45CADA";
            };
          };
          options = {
            orientation = "horizontal";
            displayMode = "basic";
          };
        }
      ))
      (at 14 14 10 10 (
        (instantStat (
          panel "HTTP responses · current" "short"
            ''count_values("code", probe_http_status_code{job="http-probe"})''
            "HTTP {{code}}"
        ))
        // {
          type = "piechart";
          options = {
            pieType = "donut";
            legend = {
              showLegend = true;
              placement = "right";
              values = [ "value" ];
            };
          };
          fieldConfig.defaults = {
            color.mode = "palette-classic";
            unit = "short";
          };
        }
      ))
      (at 0 24 16 8 (
        ui.chart "Response time by route" "s" ''probe_duration_seconds{job="http-probe"}'' route
      ))
      (at 16 24 8 8 (
        timeline (
          status "Down" "Up" (panel "Monitoring component health" "short" ''up{job="arbor-monitoring"}'' host)
        )
      ))
      (at 0 32 14 10 (
        timeline (
          status "Unavailable" "Collected" (panel "Probe collection" "short" ''up{job="http-probe"}'' route)
        )
      ))
      (at 14 32 10 10 (successRate "Successful samples" ''probe_success{job="http-probe"}'' route))
    ];
  }
  // (import ./detail-dashboards.nix {
    inherit
      lib
      dashboard
      ui
      probes
      controls
      auditQuery
      ;
  })
  // lib.optionalAttrs identityEnabled {
    "identity.json" = dashboard catalog.identity (import ./identity-dashboard.nix { inherit ui; });
  }
  // lib.optionalAttrs grafana.registry.enable {
    "registry.json" = dashboard catalog.registry (import ./registry-dashboard.nix { inherit ui; });
  }
  // lib.optionalAttrs securityEnabled {
    "security.json" = dashboard catalog.security (
      [
        (at 0 0 6 4 (checkCount "Failing" "0"))
        (at 6 0 6 4 (checkCount "Unknown" "-1"))
        (at 12 0 6 4 (checkCount "Awaiting result" "2"))
        (at 18 0 6 4 (checkCount "Healthy" "1"))
        (at 0 4 16 16 (
          timeline (
            securityState "Control history by host" "arbor_security_check_state" "{{instance}} · {{check}}"
          )
        ))
        (at 16 4 8 16 (directory "Control dashboards" "arbor-control"))
      ]
      ++ auditPanels
    );
  }
)
