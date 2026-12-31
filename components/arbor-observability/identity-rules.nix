{
  lib,
  host,
  tlsHosts,
}:
let
  alert = name: expr: duration: severity: summary: {
    alert = name;
    inherit expr;
    for = duration;
    labels = { inherit severity; };
    annotations = { inherit summary; };
  };
  readiness = ''probe_success{job="http-probe",service="auth"}'';
  backup = ''arbor_authentik_backup_timestamp_seconds{job="node",instance="${host}"}'';
  drill = ''arbor_authentik_restore_drill_timestamp_seconds{job="node",instance="${host}"}'';
  mount = ''arbor_authentik_backup_mount_ready{job="node",instance="${host}"}'';
  offsite = ''arbor_authentik_offsite_ready{job="node",instance="${host}"}'';
  mirror = ''arbor_authentik_offsite_timestamp_seconds{job="node",instance="${host}"}'';
in
{
  name = "arbor-identity";
  rules = [
    (alert "ArborAuthentikUnavailable" "${readiness} == 0 or absent(${readiness})" "5m" "critical"
      "Authentik readiness is failing or missing"
    )
    (alert "ArborAuthentikBackupMountMissing" "${mount} == 0 or absent(${mount})" "15m" "warning"
      "Authentik backup storage is unavailable"
    )
    (alert "ArborAuthentikBackupStale" "time() - ${backup} > 129600 or absent(${backup})" "15m"
      "warning"
      "No Authentik backup younger than 36 hours"
    )
    (alert "ArborAuthentikOffsiteBackupStale"
      "${offsite} == 0 or time() - ${mirror} > 129600 or absent(${mirror})"
      "15m"
      "warning"
      "Authentik off-host backup is unconfigured, unavailable or stale"
    )
    (alert "ArborAuthentikRestoreDrillStale" "time() - ${drill} > 691200 or absent(${drill})" "15m"
      "warning"
      "No successful isolated Authentik restore drill in eight days"
    )
  ]
  ++ lib.concatMap (
    instance:
    map
      (
        certificate:
        let
          expiry = ''arbor_identity_tls_not_after_timestamp_seconds{job="node",instance="${instance}",certificate="${certificate}"}'';
          limit = if certificate == "leaf" then 3888000 else 7776000;
          rule =
            alert "ArborIdentityCertificateExpiry"
              "(${expiry} - time() < ${toString limit}) or absent(${expiry})"
              "15m"
              "warning"
              "Arbor ${certificate} certificate on ${instance} is expiring or missing";
        in
        rule
        // {
          labels = rule.labels // {
            inherit instance certificate;
          };
        }
      )
      [
        "leaf"
        "issuer"
      ]
  ) tlsHosts;
}
