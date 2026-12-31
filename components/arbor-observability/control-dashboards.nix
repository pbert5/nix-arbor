{
  ui,
  check,
  auditQuery,
  description,
}:
let
  inherit (ui)
    rows
    value
    state
    chart
    panel
    spark
    strip
    stepped
    bars
    timeline
    securityState
    snapshot
    host
    explain
    meter
    ;
  selector = ''check="${check}"'';
  current = "arbor_security_check_state{${selector}}";
  result = securityState "Control history" current host;
  health = explain description (snapshot (result // { title = "Control status"; }));
  age =
    value "Last check" "dtdurations"
      ''time() - arbor_security_check_timestamp_seconds{job="node",${selector}}''
      host;
  history = timeline result;
  summary = left: right: [
    5
    [
      8
      health
    ]
    [
      8
      left
    ]
    [
      8
      right
    ]
  ];
  split = a: b: [
    7
    [
      12
      a
    ]
    [
      12
      b
    ]
  ];
  fresh =
    stamp: "and on(instance) (time() - ${stamp} < 180) and on(instance) (time() - ${stamp} > -60)";
  security = expr: "${expr} ${fresh ''arbor_security_metrics_sample_timestamp_seconds{job="node"}''}";
  sample = key: security ''arbor_${key}{job="node"}'';
  rate = key: "rate(${key}[5m])";
  activity = key: "increase(${key}[5m])";
  shots =
    title: expr: legend:
    explain "Estimated change in the preceding five minutes, adjusted for counter resets." (
      bars (chart title "short" expr legend)
    );
  audit = key: ''arbor_${key}{job="node",${selector}} and on(instance,check) (${current} == 1)'';
  reportAge =
    value "Report age" "dtdurations"
      ''time() - arbor_audit_report_timestamp_seconds{job="node",${selector}}''
      host;
  findings = auditQuery check;
  jailName = key: ''arbor_fail2ban_jail_${key}{job="node",jail="sshd"}'';
  jailFresh = fresh (jailName "sample_timestamp_seconds");
  jail =
    key: "${jailName key} and on(instance,jail) (${jailName "collect_success"} == 1) ${jailFresh}";
  events = key: "${activity (jailName key)} and on(instance,jail) (${jail key})";
  cs = key: ''arbor_cs_${key}{job="node"}'';
  csFresh = fresh ''arbor_appdata_timestamp_seconds{job="node"}'';
  csCollected = ''arbor_appdata_success{job="node",service="crowdsec"} ${csFresh}'';
  csSuccess = "((${csCollected}) == 1)";
  csValid = "and on(instance) ${csSuccess}";
  # CrowdSec omits empty gauge families. Distinguish that from a confirmed
  # zero (Homepage), and leave failed or stale samples absent.
  csCount =
    title: key:
    (value title "short" "(${cs key} ${csValid}) or on(instance) (-1 * ${csSuccess})" host)
    // {
      fieldConfig.defaults = {
        unit = "short";
        mappings = [
          {
            type = "value";
            options."-1".text = "None reported";
          }
        ];
      };
    };
  csRate = key: "${rate (cs key)} ${csValid}";
  operation = if check == "clamav-update" then "freshclam" else "staging_scan";
  clamFresh = fresh ''node_textfile_mtime_seconds{job="node",file=~".*clamav[.]prom"}'';
  clam = key: ''arbor_clamav_last_${key}{job="node",operation="${operation}"} ${clamFresh}'';
  elapsed = "time() - (${clam "completion_timestamp_seconds"})";
  duration = stepped (chart "Last run duration" "s" (clam "duration_seconds") host);
  outcome = strip "Last completed run" (clam "success") host;
  network = key: rate ''node_network_${key}_total{job="node",device="tailscale0"}'';
  packets = guard: ''arbor_ingress_dropped_packets_total{job="node",guard="${guard}"}'';
  drops = guard: shots "Dropped packets · 5 min" (security (activity (packets guard))) host;
  fallback = [
    (summary age (value "State changes" "short" "changes(${current}[$__range])" host))
    [
      5
      [
        24
        history
      ]
    ]
    [
      4
      [
        12
        (strip "Node collection" ''up{job="node"} and on(instance) ${current}'' host)
      ]
      [
        12
        (chart "Sample age" "s" ''time() - arbor_security_check_timestamp_seconds{job="node",${selector}}''
          host
        )
      ]
    ]
  ];
  designs = {
    fail2ban-sshd = [
      (summary (value "Active bans" "short" (jail "currently_banned") host) (
        value "Pending failures" "short" (jail "currently_failed") host
      ))
      (split (shots "SSH failures · 5 min" (events "failed_total") host) (
        shots "Bans issued · 5 min" (events "banned_total") host
      ))
      [
        5
        [
          12
          (strip "Jail statistics collection" "${jailName "collect_success"} ${jailFresh}" host)
        ]
        [
          12
          history
        ]
      ]
      (split (stepped (chart "Active bans over time" "short" (jail "currently_banned") host)) (
        stepped (chart "Pending failure tickets" "short" (jail "currently_failed") host)
      ))
    ];
    crowdsec = [
      (summary (explain "Fresh CrowdSec metrics received by Prometheus within three minutes." (
        state "Metrics collection" "(${csCollected}) or on(instance) (0 * ${current})" host
      )) age)
      (split
        (explain
          "Same local query as Homepage, up to 500 alerts. Only hosts running the widget report this."
          (value "Homepage · alerts in 24h" "short" "${cs "alerts_24h"} ${csFresh}" host)
        )
        (
          explain
            "Local alerts with an active ban, excluding community decisions. Only hosts running the widget report this."
            (value "Homepage · active bans" "short" "${cs "active_bans"} ${csFresh}" host)
        )
      )
      (split (explain "All retained local alerts, regardless of the dashboard time range." (csCount "Retained alerts" "alerts")) (
        explain "All origins. Decisions do not confirm enforcement." (
          csCount "Active decisions" "active_decisions"
        )
      ))
      (split (chart "Journal ingestion" "ops" (csRate "journalctlsource_hits_total") host) (
        chart "File ingestion" "ops" (csRate "filesource_hits_total") host
      ))
      (split (chart "Parsed events" "ops" (csRate "parser_hits_ok_total") host) (
        chart "Unparsed events" "ops" (csRate "parser_hits_ko_total") host
      ))
      [
        6
        [
          14
          (shots "Detection bucket overflows · 5 min" "${activity (cs "bucket_overflowed_total")} ${csValid}"
            host
          )
        ]
        [
          10
          history
        ]
      ]
    ];
    auditd = [
      (summary (value "Kernel queue" "short" (sample "audit_backlog") host) (
        value "Records lost · cumulative" "short" (sample "audit_lost_total") host
      ))
      [
        7
        [
          15
          (chart "Queue utilization" "percent"
            "100 * (${sample "audit_backlog"}) / ((${sample "audit_backlog_limit"}) > 0)"
            host
          )
        ]
        [
          9
          (value "Queue capacity" "short" (sample "audit_backlog_limit") host)
        ]
      ]
      (split (shots "Records lost · 5 min" (security (
        activity ''arbor_audit_lost_total{job="node"}''
      )) host) history)
    ];
    ssh-key-only = [
      (summary age (
        value "Passing SSH settings" "short" "sum by(instance) (${sample "ssh_policy_pass"})" host
      ))
      [
        9
        [
          15
          (explain
            "Pass means public keys allowed, passwords and interactive passwords disabled, root password forbidden. Default configuration only."
            (strip "Default SSH policy" (sample "ssh_policy_pass") "{{instance}} · {{rule}}")
          )
        ]
        [
          9
          (shots "SSH failures · 5 min" (events "failed_total") host)
        ]
      ]
      [
        5
        [
          12
          history
        ]
        [
          12
          (value "Active SSH bans" "short" (jail "currently_banned") host)
        ]
      ]
    ];
    host-firewall = [
      (summary (value "Refusals · 1 hour" "short"
        (security ''sum by(instance) (increase(arbor_firewall_refused_packets_total{job="node"}[1h]))'')
        host
      ) age)
      [
        6
        [
          14
          (strip "INPUT jump to nixos-fw" (sample "firewall_jump_present") "{{instance}} · {{family}}")
        ]
        [
          10
          history
        ]
      ]
      [
        7
        [
          24
          (shots "Terminal DROP and REJECT verdicts · 5 min" (security (
            activity ''arbor_firewall_refused_packets_total{job="node"}''
          )) "{{instance}} · {{family}}")
        ]
      ]
    ];
    arbor-ingress-guard = [
      (summary (value "Service drops · 1 hour" "short" (security "increase(${packets "services"}[1h])")
        host
      ) age)
      [
        7
        [
          15
          (drops "services")
        ]
        [
          9
          (value "Packets dropped since rules loaded" "short" (security (packets "services")) host)
        ]
      ]
      [
        5
        [
          12
          history
        ]
        [
          12
          (timeline (
            securityState "Host firewall" ''arbor_security_check_state{check="host-firewall"}'' host
          ))
        ]
      ]
    ];
    node-exporter-ingress-guard = [
      (summary (state "Collector can scrape" ''up{job="node"} and on(instance) ${current}'' host) (
        value "Packets denied" "short" (security (packets "node_exporter")) host
      ))
      [
        7
        [
          15
          (drops "node_exporter")
        ]
        [
          9
          (chart "Exporter scrape latency" "s"
            ''scrape_duration_seconds{job="node"} and on(instance) ${current}''
            host
          )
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
          (strip "Scrape reachability" ''up{job="node"} and on(instance) ${current}'' host)
        ]
      ]
    ];
    tailscale = [
      (summary (spark "Inbound" "Bps" (network "receive_bytes") host) (
        spark "Outbound" "Bps" (network "transmit_bytes") host
      ))
      [
        4
        [
          24
          (history // { title = "Daemon and expected IPv4 address"; })
        ]
      ]
      (split (chart "Packets received" "pps" (network "receive_packets") host) (
        chart "Packets sent" "pps" (network "transmit_packets") host
      ))
      (split (chart "Receive drops" "pps" (network "receive_drop") host) (
        chart "Transmit drops" "pps" (network "transmit_drop") host
      ))
    ];
    lynis = [
      (summary reportAge (value "Tests performed" "short" (audit "lynis_tests") host))
      [
        6
        [
          12
          (value "Hardening index · out of 100" "short" (audit "lynis_hardening_index") host)
        ]
        [
          12
          history
        ]
      ]
      (split (stepped (chart "Warnings" "short" findings host)) (
        stepped (chart "Suggestions" "short" (audit "lynis_suggestions") host)
      ))
    ];
    vulnix = [
      (summary (value "Affected derivations" "short" findings host) (
        value "Distinct advisories" "short" (audit "vulnix_cves") host
      ))
      [
        7
        [
          16
          (stepped (
            chart "CVSS v3 severity by host" "short" (audit "vulnix_cves_by_severity")
              "{{instance}} · {{severity}}"
          ))
        ]
        [
          8
          reportAge
        ]
      ]
      (split (stepped (chart "Affected derivations over time" "short" findings host)) history)
    ];
    clamav-update = [
      (summary
        (value "Daily database version" "none" ''arbor_clamav_daily_version{job="node"} ${clamFresh}'' host)
        (
          value "Signature build age" "dtdurations"
            ''time() - arbor_clamav_daily_build_timestamp_seconds{job="node"} ${clamFresh}''
            host
        )
      )
      [
        6
        [
          14
          (meter 14400 7200 14400 (panel "Since last update run · 4h limit" "dtdurations" elapsed host))
        ]
        [
          10
          outcome
        ]
      ]
      (split duration history)
    ];
    clamav-staging-scan = [
      (summary (state "Last scan" (clam "success") host) (
        value "Elapsed scan time" "s" (clam "duration_seconds") host
      ))
      [
        6
        [
          14
          (meter 129600 86400 129600 (panel "Since scan finished · 36h limit" "dtdurations" elapsed host))
        ]
        [
          10
          history
        ]
      ]
      (split duration (
        timeline (
          securityState "Signature updater" ''arbor_security_check_state{check="clamav-update"}'' host
        )
      ))
    ];
  };
in
rows (designs.${check} or fallback)
