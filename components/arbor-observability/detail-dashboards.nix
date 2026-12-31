{
  lib,
  dashboard,
  panel,
  snapshot,
  status,
  timeline,
  successRate,
  at,
  controls,
  probes,
  securityState,
  auditScanners,
  auditQuery,
  host,
}:
let
  # Grafana UIDs are limited to 40 characters. Keep arbitrary service names
  # out of filenames and use PromQL string quoting for label values.
  detail =
    kind: name: title: panels:
    let
      uid =
        "arbor-${kind}-"
        + (
          if builtins.match "[a-z0-9-]{1,24}" name != null then
            name
          else
            builtins.substring 0 24 (builtins.hashString "sha256" name)
        );
    in
    lib.nameValuePair "${uid}.json" (
      dashboard {
        inherit uid title;
        tags = [ (if kind == "monitor" then "arbor-service" else "arbor-${kind}") ];
      } panels
    );

  service =
    name:
    let
      labels = ''job="http-probe",service=${builtins.toJSON name}'';
      route = "{{host}} · {{route}}";
      metric =
        title: unit: key:
        panel title unit "${key}{${labels}}" route;
      probe = status "Failed" "Passed" (metric "HTTP probe" "short" "probe_success");
    in
    detail "service" name "Service · ${name}" [
      (at 0 0 8 5 (snapshot probe))
      (at 8 0 8 5 (successRate "Successful samples" "probe_success{${labels}}" route))
      (at 16 0 8 5 (snapshot (metric "HTTP status" "short" "probe_http_status_code")))
      (at 0 5 24 5 (timeline (probe // { title = "Route history"; })))
      (at 0 10 12 8 (metric "Response time" "s" "probe_duration_seconds"))
      (at 12 10 12 8 (
        panel "Time by HTTP phase" "s" "probe_http_duration_seconds{${labels}}"
          "{{host}} · {{route}} · {{phase}}"
      ))
      (at 0 18 12 6 (metric "HTTP status history" "short" "probe_http_status_code"))
      (at 12 18 12 6 (
        timeline (status "Unavailable" "Collected" (metric "Probe collection" "short" "up"))
      ))
    ];

  monitoring =
    name:
    let
      labels = ''job="arbor-monitoring",instance="${name}"'';
      health = status "Down" "Up" (panel "Scrape health" "short" "up{${labels}}" host);
    in
    detail "monitor" name "Monitoring · ${name}" [
      (at 0 0 8 5 (snapshot health))
      (at 8 0 8 5 (successRate "Successful scrapes" "up{${labels}}" host))
      (at 16 0 8 5 (
        snapshot (
          panel "Process uptime" "dtdurations" "time() - process_start_time_seconds{${labels}}" host
        )
      ))
      (at 0 5 24 5 (timeline (health // { title = "Scrape history"; })))
      (at 0 10 12 7 (panel "Resident memory" "bytes" "process_resident_memory_bytes{${labels}}" host))
      (at 12 10 12 7 (
        panel "CPU cores used" "short" "rate(process_cpu_seconds_total{${labels}}[5m])" host
      ))
      (at 0 17 12 7 (panel "Scrape duration" "s" "scrape_duration_seconds{${labels}}" host))
      (at 12 17 12 7 (panel "Samples per scrape" "short" "scrape_samples_scraped{${labels}}" host))
    ];

  descriptions = {
    host-firewall = "The firewall service is active and INPUT jumps to nixos-fw for IPv4 and each enabled IPv6 stack.";
    arbor-ingress-guard = "The Arbor service ingress chain contains a drop rule. This check does not test every network path.";
    node-exporter-ingress-guard = "The remote exporter firewall unit is active and its ingress chain contains a drop rule.";
    tailscale = "Tailscaled is active and tailscale0 has the inventory IPv4 address. Traffic below covers the whole interface.";
    ssh-key-only = "SSHD is active, accepts public keys, disables password and keyboard-interactive login, and restricts root login.";
    fail2ban-sshd = "Fail2ban is active and answers status requests for the sshd jail. Counts omit addresses. Totals can reset on restart.";
    crowdsec = "CrowdSec is active and its local metrics endpoint responds. This does not confirm enforcement.";
    auditd = "Auditd and the rules service are active. Identity, SSH and privilege rule keys are loaded.";
    lynis = "The monthly host audit completed successfully within 33 days. The warning count is shown only for healthy reports.";
    vulnix = "The weekly audit completed successfully within 8 days. Counts represent derivations with advisories.";
    clamav-update = "The FreshClam timer is active and a successful update ran within four hours.";
    clamav-staging-scan = "The staging scan timer is active and its last successful run is within 36 hours. Inspect scan details locally.";
  };
  jail = key: ''
    arbor_fail2ban_jail_${key}{job="node",jail="sshd"}
    and on(instance,jail) (arbor_fail2ban_jail_collect_success{job="node",jail="sshd"} == 1)
    and on(instance,jail) (time() - arbor_fail2ban_jail_sample_timestamp_seconds{job="node",jail="sshd"} < 180)
    and on(instance,jail) (time() - arbor_fail2ban_jail_sample_timestamp_seconds{job="node",jail="sshd"} > -60)
  '';
  extras =
    check:
    if lib.elem check auditScanners then
      [
        (at 0 15 24 7 (
          panel (
            if check == "lynis" then "Warnings" else "Derivations with advisories"
          ) "short" (auditQuery check) host
        ))
      ]
    else if check == "fail2ban-sshd" then
      [
        (at 0 15 12 5 (snapshot (panel "Active bans" "short" (jail "currently_banned") host)))
        (at 12 15 12 5 (snapshot (panel "Current failures" "short" (jail "currently_failed") host)))
        (at 0 20 12 7 (panel "Jail bans · cumulative" "short" (jail "banned_total") host))
        (at 12 20 12 7 (panel "Jail failures · cumulative" "short" (jail "failed_total") host))
      ]
    else if check == "tailscale" then
      [
        (at 0 15 12 7 (
          panel "Tailscale receive" "Bps"
            ''rate(node_network_receive_bytes_total{job="node",device="tailscale0"}[5m])''
            host
        ))
        (at 12 15 12 7 (
          panel "Tailscale transmit" "Bps"
            ''rate(node_network_transmit_bytes_total{job="node",device="tailscale0"}[5m])''
            host
        ))
      ]
    else
      [ ];
  control =
    check:
    let
      state = ''arbor_security_check_state{check="${check}"}'';
      current = securityState "Control status" state host;
    in
    detail "control" check "Control · ${check}" (
      [
        (at 0 0 8 5 (snapshot current))
        (at 8 0 8 5 (
          snapshot (
            panel "Age of sampler result" "dtdurations"
              ''time() - arbor_security_check_timestamp_seconds{job="node",check="${check}"}''
              host
          )
        ))
        (at 16 0 8 5 (snapshot (panel "State changes in range" "short" "changes(${state}[$__range])" host)))
        (at 0 5 24 4 {
          title = "What this check verifies";
          type = "text";
          options = {
            mode = "markdown";
            content =
              descriptions.${check}
                or "Local security check `${check}`. Unknown means no fresh result was received.";
          };
        })
        (at 0 9 24 6 (timeline (current // { title = "Control history"; })))
      ]
      ++ extras check
    );
in
builtins.listToAttrs (
  (map monitoring [
    "prometheus"
    "alertmanager"
    "blackbox"
  ])
  ++ (map control controls)
  ++ (map service (lib.unique (map (p: p.service) probes)))
)
