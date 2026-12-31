{ ui }:
let
  inherit (ui)
    host
    rows
    value
    state
    strip
    chart
    stepped
    explain
    ;
  age = ''time() - arbor_registry_sample_seconds{job="node"}'';
  fresh = "and on(instance) (${age} < 180) and on(instance) (${age} > -60)";
  metric = key: ''arbor_registry_${key}{job="node"} ${fresh}'';
  series =
    keys:
    ''label_replace({job="node",__name__=~"arbor_registry_(${keys})"}, "kind", "$1", "__name__", "arbor_registry_(.*)") ${fresh}'';
  number = title: key: value title "short" (metric key) host;
  history = title: keys: stepped (chart title "short" (series keys) "{{instance}} · {{kind}}");
  sync =
    explain
      "Unknown means the worker has reported no new attempt for three minutes since its last success."
      (ui.securityState "Sync worker" (metric "sync_state") host);
in
rows [
  [
    4
    [
      6
      (state "Registry summary" (metric "summary_success") host)
    ]
    [
      6
      (state "Transport status" (metric "transport_success") host)
    ]
    [
      6
      (ui.snapshot sync)
    ]
    [
      6
      (explain "Gauges disappear after three minutes without a fresh sample." (
        value "Sample age" "s" age host
      ))
    ]
  ]
  [
    4
    [
      6
      (number "Generation" "generation")
    ]
    [
      6
      (number "Accepted records" "accepted")
    ]
    [
      6
      (number "Quarantined" "quarantined")
    ]
    [
      6
      (number "Projected records" "projected")
    ]
  ]
  [
    7
    [
      12
      (history "Registry records" "records|accepted|quarantined|projected")
    ]
    [
      12
      (explain "Active relationships come from the Registry. Transport connections can vary independently." (
        history "Relationships and connections" "parents|peers|connections"
      ))
    ]
  ]
  [
    4
    [
      6
      (number "Active parents" "parents")
    ]
    [
      6
      (number "Active peers" "peers")
    ]
    [
      6
      (number "Connections" "connections")
    ]
    [
      6
      (explain
        "Elapsed time at collection since the worker last completed an attempt, including failures."
        (
          value "Last attempt" "s"
            ''arbor_registry_sample_seconds{job="node"} - ${metric "sync_attempt_seconds"}''
            host
        )
      )
    ]
  ]
  [
    6
    [
      12
      (ui.timeline (sync // { title = "Sync history"; }))
    ]
    [
      12
      (strip "Local reads" (series "summary_success|worker_success|transport_success")
        "{{instance}} · {{kind}}"
      )
    ]
  ]
]
