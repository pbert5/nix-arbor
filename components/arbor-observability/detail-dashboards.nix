{
  lib,
  dashboard,
  ui,
  probes,
  controls,
  auditQuery,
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

  titles = {
    host-firewall = "Host firewall";
    arbor-ingress-guard = "Service ingress";
    node-exporter-ingress-guard = "Node Exporter ingress";
    tailscale = "Tailscale";
    ssh-key-only = "SSH key policy";
    fail2ban-sshd = "Fail2ban · SSH jail";
    crowdsec = "CrowdSec";
    auditd = "Linux Audit";
    lynis = "Lynis · host hardening";
    vulnix = "Vulnix · advisories";
    clamav-update = "ClamAV · signatures";
    clamav-staging-scan = "ClamAV · staging scans";
  };
  applications = {
    grafana = "Grafana";
    romm = "RomM · game library";
    munda = "Munda Manager";
    launcher = "Warhammer launcher";
    depot = "Warhammer Depot";
  };
  display =
    name:
    if lib.hasPrefix "homepage-" name then
      "Homepage · " + lib.removePrefix "homepage-" name
    else
      applications.${name} or name;
  descriptions = {
    host-firewall = "The firewall service is active and INPUT jumps to nixos-fw for IPv4 and each enabled IPv6 stack.";
    arbor-ingress-guard = "The Arbor service ingress chain contains a drop rule. This check does not test every network path.";
    node-exporter-ingress-guard = "The remote exporter firewall unit is active and its ingress chain contains a drop rule.";
    tailscale = "Tailscaled is active and tailscale0 has the inventory IPv4 address. Traffic below covers the whole interface.";
    ssh-key-only = "SSHD is active, accepts public keys, disables password and keyboard-interactive login, and restricts root login.";
    fail2ban-sshd = "Fail2ban is active and answers status requests for the sshd jail. Counts omit addresses. Totals can reset on restart.";
    crowdsec = "Healthy means the local CrowdSec service and metrics endpoint respond. Check Metrics collection separately for delivery to Prometheus. Fail2ban handles SSH enforcement.";
    auditd = "Auditd and the rules service are active. Identity, SSH and privilege rule keys are loaded.";
    lynis = "The monthly host audit completed successfully within 33 days. The warning count is shown only for healthy reports.";
    vulnix = "The weekly audit completed successfully within 8 days. Counts represent derivations with advisories.";
    clamav-update = "The FreshClam timer is active and a successful update ran within four hours.";
    clamav-staging-scan = "The staging scan timer is active and its last successful run is within 36 hours. Inspect scan details locally.";
  };
  monitors = import ./monitor-dashboards.nix { inherit ui probes; };
  service =
    name:
    detail "service" name (display name) (
      import ./service-dashboards.nix {
        inherit
          ui
          lib
          probes
          name
          ;
      }
    );
  control =
    check:
    detail "control" check (titles.${check} or check) (
      import ./control-dashboards.nix {
        inherit ui check auditQuery;
        description =
          descriptions.${check} or "Local check ${check}. Unknown means no fresh result was received.";
      }
    );
in
builtins.listToAttrs (
  lib.mapAttrsToList (
    name: panels:
    detail "monitor" name (
      {
        prometheus = "Prometheus";
        alertmanager = "Alertmanager";
        blackbox = "Blackbox Exporter";
      }
      .${name}
    ) panels
  ) monitors
  ++ map control controls
  ++ map service (lib.unique (map (p: p.service) probes))
)
