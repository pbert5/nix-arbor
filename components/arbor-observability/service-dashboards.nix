{
  ui,
  lib,
  probes,
  name,
}:
let
  inherit (ui)
    rows
    value
    state
    chart
    spark
    strip
    stepped
    bars
    explain
    ;
  labels = ''job="http-probe",service=${builtins.toJSON name}'';
  http = key: "${key}{${labels}}";
  route = "{{host}} · {{route}}";
  success = http "probe_success";
  duration = http "probe_duration_seconds";
  response = value "HTTP status" "short" (http "probe_http_status_code") route;
  live = state "Reachability" success route;
  availability =
    explain "Percent of recorded HTTP checks that passed. Collection gaps are excluded."
      (value "Success in range" "percent" "100 * avg_over_time(${success}[$__range])" route);
  p95 = value "Response time · p95" "s" "quantile_over_time(0.95, ${duration}[$__range])" route;
  speed = chart "End-to-end response" "s" duration "{{route}}";
  phases =
    chart "Where time goes" "s" ''probe_http_duration_seconds{${labels},phase!="tls"}''
      "{{route}} · {{phase}}";
  history = strip "HTTP checks" success route;
  collection = strip "Probe collection" (http "up") route;
  routes = [
    4
    [
      6
      live
    ]
    [
      6
      response
    ]
    [
      6
      availability
    ]
    [
      6
      p95
    ]
  ];
  diagnostics = [
    [
      6
      [
        12
        speed
      ]
      [
        12
        phases
      ]
    ]
    [
      4
      [
        12
        history
      ]
      [
        12
        collection
      ]
    ]
  ];
  fresh = ''
    and on(instance) (time() - arbor_appdata_timestamp_seconds{job="node"} < 180)
          and on(instance) (time() - arbor_appdata_timestamp_seconds{job="node"} > -60)'';
  app = key: ''arbor_${name}_${key}{job="node"} ${fresh}'';
  sampled =
    strip "Local collection"
      ''arbor_appdata_success{job="node",service=${builtins.toJSON name}} ${fresh}''
      "{{instance}}";
  grafana = key: ''${key}{job="grafana"}'';
  responses =
    area:
    bars (
      chart "${area} · responses / 5 min" "short"
        "increase(${grafana "grafana_${area}_response_status_total"}[5m])"
        "{{code}}"
    );
  homepage = lib.removePrefix "homepage-" name;
  localServices = ''job="http-probe",host=${builtins.toJSON homepage},service!=${builtins.toJSON name}'';
  # The two landing pages support different sets of applications.
  homes = [
    [
      4
      [
        8
        live
      ]
      [
        8
        availability
      ]
      [
        8
        p95
      ]
    ]
    [
      5
      [
        24
        (strip "Homepage availability across hosts"
          ''probe_success{job="http-probe",service=~"homepage-.+"}''
          "{{host}}"
        )
      ]
    ]
  ]
  ++ (
    if lib.any (p: p.host == homepage && p.service == "grafana") probes then
      [
        [
          7
          [
            15
            (strip "Applications on this host" "probe_success{${localServices}}" "{{service}} · {{route}}")
          ]
          [
            9
            (strip "Monitoring dependencies" ''up{job="arbor-monitoring"}'' "{{instance}}")
          ]
        ]
      ]
    else
      [
        [
          7
          [
            14
            (chart "Page and application latency" "s"
              ''probe_duration_seconds{job="http-probe",host=${builtins.toJSON homepage}}''
              "{{service}} · {{route}}"
            )
          ]
          [
            10
            (spark "Available memory" "bytes"
              ''node_memory_MemAvailable_bytes{job="node",instance=${builtins.toJSON homepage}}''
              homepage
            )
          ]
        ]
      ]
  )
  ++ [
    [
      6
      [
        12
        phases
      ]
      [
        12
        collection
      ]
    ]
  ];
  designs = {
    romm = [
      [
        4
        [
          6
          live
        ]
        [
          6
          (value "Games" "locale" (app "roms") "ROMs")
        ]
        [
          6
          (value "Platforms" "locale" (app "platforms") "Systems")
        ]
        [
          6
          (value "Library size" "bytes" (app "filesize_bytes") "Reported")
        ]
      ]
      [
        7
        [
          14
          (stepped (chart "Library growth" "short" (app "roms") "ROMs"))
        ]
        [
          10
          (stepped (
            chart "Player progress" "short"
              ''label_replace({__name__=~"arbor_romm_saves|arbor_romm_states",job="node"}, "kind", "$1", "__name__", "arbor_romm_(.*)") ${fresh}''
              "{{kind}}"
          ))
        ]
      ]
      [
        4
        [
          12
          history
        ]
        [
          12
          sampled
        ]
      ]
      [
        6
        [
          12
          speed
        ]
        [
          12
          phases
        ]
      ]
      [
        4
        [
          8
          response
        ]
        [
          8
          availability
        ]
        [
          8
          collection
        ]
      ]
    ];
    munda = [
      [
        4
        [
          8
          live
        ]
        [
          8
          (value "Gangs" "short" (app "gangs") "Cached total")
        ]
        [
          8
          (value "Campaigns" "short" (app "campaigns") "Cached total")
        ]
      ]
      [
        7
        [
          12
          (stepped (chart "Gang roster · cached up to 24h" "short" (app "gangs") "Gangs"))
        ]
        [
          12
          (stepped (chart "Campaigns · cached up to 24h" "short" (app "campaigns") "Campaigns"))
        ]
      ]
      [
        4
        [
          8
          sampled
        ]
        [
          8
          response
        ]
        [
          8
          availability
        ]
      ]
    ]
    ++ diagnostics;
    depot = [
      [
        4
        [
          8
          live
        ]
        [
          8
          (explain "The local API tests its PostgreSQL connection with SELECT 1." (
            state "API and database" (app "ready") "Local readiness"
          ))
        ]
        [
          8
          response
        ]
      ]
      [
        5
        [
          14
          history
        ]
        [
          10
          (strip "Database readiness" (app "ready") "{{instance}}")
        ]
      ]
      [
        7
        [
          12
          speed
        ]
        [
          12
          (chart "Processing time at each entry point" "s"
            ''probe_http_duration_seconds{${labels},phase="processing"}''
            "{{route}}"
          )
        ]
      ]
      [
        4
        [
          8
          availability
        ]
        [
          8
          collection
        ]
        [
          8
          sampled
        ]
      ]
    ];
    launcher = [
      [
        4
        [
          6
          live
        ]
        [
          6
          (value "Navigation links" "short" (app "links") "Expected 4")
        ]
        [
          6
          response
        ]
        [
          6
          availability
        ]
      ]
      [
        7
        [
          14
          (strip "Launcher and destinations"
            ''probe_success{job="http-probe",route="direct",service=~"launcher|depot|munda"}''
            "{{service}}"
          )
        ]
        [
          10
          (chart "Time to reach each destination" "s"
            ''probe_duration_seconds{job="http-probe",route="direct",service=~"launcher|depot|munda"}''
            "{{service}}"
          )
        ]
      ]
      [
        5
        [
          12
          (explain "Checks for the four expected link IDs in the local page. Browser navigation is separate." sampled)
        ]
        [
          12
          collection
        ]
      ]
      [
        6
        [
          12
          phases
        ]
        [
          12
          (chart "Page payload" "bytes" (http "probe_http_uncompressed_body_length") "HTML")
        ]
      ]
    ];
    grafana = [
      [
        4
        [
          6
          live
        ]
        [
          6
          (state "Metrics" (grafana "up") "Loopback")
        ]
        [
          6
          (value "Dashboards" "short" (grafana "grafana_stat_totals_dashboard") "All folders")
        ]
        [
          6
          (value "Process uptime" "dtdurations" "time() - ${grafana "process_start_time_seconds"}" "Grafana")
        ]
      ]
      [
        7
        [
          8
          (responses "page")
        ]
        [
          8
          (responses "api")
        ]
        [
          8
          (responses "proxy")
        ]
      ]
      [
        6
        [
          12
          (chart "Dashboard search · mean" "ms"
            "rate(${grafana "grafana_api_dashboard_search_milliseconds_sum"}[5m]) / (rate(${grafana "grafana_api_dashboard_search_milliseconds_count"}[5m]) > 0)"
            "Search"
          )
        ]
        [
          12
          speed
        ]
      ]
      [
        4
        [
          12
          history
        ]
        [
          12
          collection
        ]
      ]
    ];
  };
in
rows (
  if lib.hasPrefix "homepage-" name then homes else designs.${name} or ([ routes ] ++ diagnostics)
)
