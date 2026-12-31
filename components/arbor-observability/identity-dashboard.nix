{ ui }:
let
  host = "{{instance}}";
  certificates = ''arbor_identity_tls_not_after_timestamp_seconds{job="node"}'';
in
ui.rows [
  [
    5
    [
      6
      (ui.state "Authentik readiness"
        ''probe_success{job="http-probe",service="auth"} or absent(probe_success{job="http-probe",service="auth"}) * 0''
        "HTTPS"
      )
    ]
    [
      6
      (ui.state "Backup storage" ''arbor_authentik_backup_mount_ready{job="node"}'' host)
    ]
    [
      6
      (ui.value "Last encrypted backup" "dtdurations"
        ''time() - (arbor_authentik_backup_timestamp_seconds{job="node"} > 0)''
        host
      )
    ]
    [
      6
      (ui.value "Last successful restore drill" "dtdurations"
        ''time() - (arbor_authentik_restore_drill_timestamp_seconds{job="node"} > 0)''
        host
      )
    ]
  ]
  [
    5
    [
      12
      (ui.state "Off-host backup configured and mounted" ''arbor_authentik_offsite_ready{job="node"}''
        host
      )
    ]
    [
      12
      (ui.value "Last off-host copy" "dtdurations"
        ''time() - (arbor_authentik_offsite_timestamp_seconds{job="node"} > 0)''
        host
      )
    ]
  ]
  [
    7
    [
      12
      (ui.chart "Certificate time remaining" "dtdurations" "${certificates} - time()"
        "{{instance}} · {{certificate}}"
      )
    ]
    [
      12
      (ui.strip "Authentik readiness history" ''probe_success{job="http-probe",service="auth"}'' "HTTPS")
    ]
  ]
]
