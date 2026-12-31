# Arbor Observability

This standalone NixOS flake provides host metrics, HTTP probes, dashboards and
local alert handling. It can use its own Nixpkgs lock or follow a consumer's
Nixpkgs. Import `nixosModules.node` for a host that only exports metrics,
`nixosModules.central` for the monitoring stack, or `nixosModules.default`
for both. Each role has a separate opt-in switch.

The following module runs the central stack and monitors the local host.
Supply the two runtime Grafana credential files before starting it.

```nix
{
  imports = [ arbor-observability.nixosModules.default ];
  arbor.observability = {
    node.enable = true;
    central = {
      enable = true;
      nodeTargets.monitor = "127.0.0.1:9100";
    };
  };
}
```

Use `node.remote.address` and `node.remote.collectorAddress` to allow a single
remote collector through `tailscale0`. Supply that exporter's address and port
in `central.nodeTargets`. Enable the host firewall and allow the connection in
the tailnet policy. Populate `central.probes` with the HTTP health URL, service,
host and route for each target. `central.probeNameservers` can give Blackbox
Exporter its own resolver list. It inherits the host resolver by default.

Prometheus, Blackbox Exporter, Alertmanager and Grafana listen on loopback.
Configure `central.grafana.rootUrl` to match the canonical URL when setting up
an authenticated ingress. Set Grafana's `adminPasswordFile` and
`secretKeyFile` to separate runtime files readable by root, restricted to mode
0600 and backed up securely. Use printable ASCII values such as hex. Grafana
uses the password when creating its first admin account. Keep its encryption
key stable across restarts and upgrades.
The `lib.dashboards` catalog gives consumers the titles, UIDs and URL paths
for provisioned dashboards. Set `central.grafana.dashboardLinks` for links on
all dashboards and `central.grafana.serviceLinks` for links from the probe
status panel. Both accept lists of records with `title` and `url`.
Prometheus sends firing alerts to the local Alertmanager. To send external
notifications, set the native Alertmanager routing and receiver configuration.

Enable `central.grafana.registry.enable` when the host publishes the
`arbor_registry_*` textfile gauges and serves the two authenticated pages at
`lib.dashboards.registry.pages` on the Grafana origin. The Nix Arbor central
profile supplies both integrations. The standalone default omits this dashboard.

For optional security telemetry, set `node.securityChecks` to named executable
checks. Each command runs locally and signals healthy with exit code 0, failing
with 1, awaiting a result with 3, or unknown with any other code. List the expected check names per node
in `central.expectedSecurityChecks` to provision the security dashboard and
alert on failed checks or missing results.

Run the component's x86-64 NixOS VM check from this directory with
`nix flake check`. The VM fixture models the Tailscale interface and addresses
on an isolated virtual network.
