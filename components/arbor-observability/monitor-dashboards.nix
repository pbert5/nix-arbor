{ ui, probes }:
let
  inherit (ui)
    rows
    value
    chart
    spark
    state
    strip
    explain
    bars
    ;
  metric = name: key: ''${key}{job="arbor-monitoring",instance="${name}"}'';
  prom = metric "prometheus";
  am = metric "alertmanager";
  bb = metric "blackbox";
  health = name: state "Collector" (metric name "up") name;
  reload =
    m: prefix: state "Configuration" (m "${prefix}_config_last_reload_successful") "Last reload";
  uptime = m: value "Uptime" "dtdurations" "time() - ${m "process_start_time_seconds"}" "Process";
  history = name: strip "Scrape history" (metric name "up") name;
  probeOutcome = ''probe_success{job="http-probe"} or (up{job="http-probe"} == 0) * -1 - 1'';
in
{
  prometheus = rows [
    [
      4
      [
        5
        (health "prometheus")
      ]
      [
        5
        (reload prom "prometheus")
      ]
      [
        7
        (spark "Active series" "short" (prom "prometheus_tsdb_head_series") "Head")
      ]
      [
        7
        (spark "Persisted blocks" "bytes" (prom "prometheus_tsdb_storage_blocks_bytes") "Disk")
      ]
    ]
    [
      8
      [
        14
        (chart "Ingestion" "ops" "sum(rate(${prom "prometheus_tsdb_head_samples_appended_total"}[5m]))"
          "Samples / s"
        )
      ]
      [
        10
        (chart "Query slots in use" "percent"
          "100 * ${prom "prometheus_engine_queries"} / ${prom "prometheus_engine_queries_concurrent_max"}"
          "Concurrency"
        )
      ]
    ]
    [
      6
      [
        12
        (bars (
          chart "Failed compactions · rolling hour" "short"
            "increase(${prom "prometheus_tsdb_compactions_failed_total"}[1h])"
            "Compactions"
        ))
      ]
      [
        12
        (chart "Rule evaluations missed · rolling hour" "short"
          "sum(increase(${prom "prometheus_rule_group_iterations_missed_total"}[1h]))"
          "Iterations"
        )
      ]
    ]
    [
      3
      [
        24
        (history "prometheus")
      ]
    ]
  ];
  alertmanager = rows [
    [
      4
      [
        5
        (health "alertmanager")
      ]
      [
        5
        (reload am "alertmanager")
      ]
      [
        7
        (value "Active alerts" "short"
          ''alertmanager_alerts{job="arbor-monitoring",instance="alertmanager",state="active"}''
          "Local only"
        )
      ]
      [
        7
        (value "Active silences" "short"
          ''alertmanager_silences{job="arbor-monitoring",instance="alertmanager",state="active"}''
          "Silences"
        )
      ]
    ]
    [
      7
      [
        15
        (explain
          "The local receiver has no outbound notification channel. Each update may repeat an existing alert."
          (
            bars (
              chart "Incoming updates · 5 min" "short"
                "sum by(status) (increase(${am "alertmanager_alerts_received_total"}[5m]))"
                "{{status}}"
            )
          )
        )
      ]
      [
        9
        (chart "Suppression and processing" "short" (am "alertmanager_alerts") "{{state}}")
      ]
    ]
    [
      6
      [
        16
        (explain "Shows firing and pending rules. An empty panel is normal when no rules are active." (
          ui.timeline (
            (ui.panel "Active rules · local only" "short"
              ''(ALERTS{alertstate="firing"} * 2) or ALERTS{alertstate="pending"}''
              "{{alertname}} · {{instance}} {{check}} {{mountpoint}}"
            )
            // {
              fieldConfig.defaults.mappings = [
                {
                  type = "value";
                  options = {
                    "1" = {
                      text = "Pending";
                      color = "orange";
                    };
                    "2" = {
                      text = "Firing";
                      color = "red";
                    };
                  };
                }
              ];
            }
          )
        ))
      ]
      [
        8
        (spark "Rejected updates" "short" "sum(increase(${am "alertmanager_alerts_invalid_total"}[1h]))"
          "Rolling hour"
        )
      ]
    ]
    [
      3
      [
        24
        (history "alertmanager")
      ]
    ]
  ];
  blackbox = rows (
    [
      [
        4
        [
          5
          (health "blackbox")
        ]
        [
          5
          (reload bb "blackbox_exporter")
        ]
        [
          7
          (uptime bb)
        ]
        [
          7
          (value "Unknown modules" "short" "increase(${bb "blackbox_module_unknown_total"}[1h])"
            "Rolling hour"
          )
        ]
      ]
      [
        3
        [
          24
          (history "blackbox")
        ]
      ]
    ]
    ++ (
      if probes == [ ] then
        [ ]
      else
        [
          [
            10
            [
              15
              (ui.timeline (ui.securityState "Route outcomes" probeOutcome "{{service}} · {{route}}"))
            ]
            [
              9
              (chart "Probe budget used" "percent"
                ''100 * probe_duration_seconds{job="http-probe"} / probe_timeout_seconds{job="http-probe"}''
                "{{service}} · {{route}}"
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
          (chart "Workers" "short" (bb "go_goroutines") "Goroutines")
        ]
        [
          12
          (chart "Resident memory" "bytes" (bb "process_resident_memory_bytes") "RSS")
        ]
      ]
    ]
  );
}
