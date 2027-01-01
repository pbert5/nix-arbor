# Arbor observability rollout

The `observabilityCentral` profile runs on R640 and provides Prometheus,
Blackbox Exporter, Alertmanager, Grafana and a local Node Exporter. The
`observabilityNode` profile runs on T320 and provides Node Exporter on
`100.97.17.20:9100`. T320 accepts that connection through `tailscale0` from
R640's `100.110.27.100` address. The nftables guard checks the interface and
source before the normal Tailscale and container firewall rules, and the
exporter depends on the guard starting successfully.

The [Arbor service inventory](service-discovery.md) publishes
[Grafana](https://grafana.arbor.home.arpa) through the existing private DNS,
Nginx and Homepage. Grafana requires login. Its backend on port 3200,
Prometheus on 9090, Blackbox Exporter on 9115, Alertmanager on 9093 and R640's
Node Exporter on 9100 listen on loopback. The monitoring modules live in the
[standalone Arbor Observability flake](../components/arbor-observability/README.md)
inside this checkout pending publication.

With the full [web gateway](identity.md), users with `arbor-grafana`
see **Monitoring** on Homepage. It links to **Host metrics**, **Service
health**, **Security controls** and **Registry & coordination**. After the
host switch provisions resilience monitoring, open **Sign-in and recovery**
from the dashboard links inside Grafana. See the [recovery runbook](identity-recovery.md) for backup,
restore drill, authentication and certificate checks.
Each Grafana dashboard links to the other dashboards and to the inventory DNS
name for Homepage on R640. The **Probe success** panel links to the
applications published in Homepage. The **Service health** dashboard also
probes Homepage through the R640 DNS name. Node Exporter still monitors both hosts.

**Host metrics** opens with a compact map of node exporter reachability,
uptime since boot, and a dashboard list that keeps your selected time range.
CPU and memory gauges show current pressure alongside their history. The
storage gauges rank writable mounts by used and reserved space. Orange starts
at 80% and red at 90%. Check the available bytes chart for the rate of decline.

On **Service health**, compare **Probe success** with **Probe collection** to
distinguish a failed HTTP check from a monitoring outage. Success percentages
count recorded samples over the selected range. Gaps do not count as passes
or failures. These timelines use Prometheus metrics. Raw journal and security
logs stay on the hosts.

Open **Service dashboards** on **Service health** for each probed application
and Homepage instance. Compare direct and proxy routes where available.
The HTTP phase chart breaks response time down into connection, processing
and transfer stages. Prometheus, Alertmanager and Blackbox Exporter have
separate process and scrape dashboards.

Open **Control dashboards** on **Security controls** for a check's scope,
current state, transitions and history. Sampler age measures the time since
the check returned a result. It does not measure the age of a scan or signature
database. Tailscale also shows interface throughput. Lynis and Vulnix show
historical counts while their reports are healthy.

### Disks and storage

Open [Disks & storage](https://grafana.arbor.home.arpa/d/arbor-disks) from
**Host metrics** under **Arbor dashboards**. The tiles show the six fullest
writable mounts per machine, with used and total GB next to the percentage.
The physical map shows the three largest mounted datasets by used bytes
under **mypool** and **big**, the largest under **fast**, and the root and
boot filesystems under each **System** drive. Each bar measures how full
that mount is at the end of the selected time range. These bars stay with
their hardware when you filter the tables. **No reading** means a missing
sample or dataset, or a host that stopped reporting. The map does not
estimate individual drive usage within a pool.

Click a pool or drive to filter the live I/O views. **Drive** and **Mount** are independent because
several devices can back one filesystem and multiple datasets can share a pool.

Choose **Open treemap** for the [storage treemap](https://grafana.arbor.home.arpa/arbor/treemap).
Each machine has its own scale. Block area represents used bytes. Filter
by machine or pool, then select a block or a row to inspect used, total,
available and reserved space in decimal GB. Small and empty mounts stay in
the list. The map uses live filesystem and mounted ZFS dataset metrics,
refreshes every minute and never scans files or directories. It keeps the
shortest mount path for aliases of the same device and filesystem type.
The page uses the Disks & storage dashboard permissions and the viewer’s
Grafana session. Deploy its nginx release before the Grafana link on R640.

- **Full** includes reserved space. **Available** measures space left for
  ordinary writes. Never add ZFS dataset sizes or available bytes together.
  The table includes read-only datasets and omits the duplicate Nix store
  mount, temporary filesystems and Docker's internal ZFS graph mounts.
- **Missing** flags a device name seen within 24 hours that a reporting
  host no longer lists. Check the exporter first. Linux can reuse names.
  RAID controllers may expose only a logical volume. The dashboard cannot
  establish individual drive health behind a controller.
- Throughput, operations, latency, busy time and average queue depth use
  five-minute windows. Idle drives have no average latency. Use a longer
  dashboard time range to see growth or a change in drive count.

Node Exporter supplies live inventory, activity, pool status and mount
capacity. The nested diagram is a dated hardware survey. After storage
changes, compare `lsblk -b -o NAME,TYPE,SIZE,MODEL,FSTYPE,MOUNTPOINT` and
`zpool status -LP` on both hosts, update
[the map](../config/services/grafana-storage-map.nix) and its date, then
use the guarded Grafana release. Keep serial numbers and WWNs out of the map.

### Registry and coordination

On the protected Homepage, open **Monitoring** and select **Registry** for identity
and record counts or **Coordination** for relationships, transport and sync.
These read-only pages show R640, the monitored Registry participant. eVolver has a separate local Registry without a
Node Exporter target.

The pages use `/arbor/registry` and `/arbor/coordination` on the Grafana host.
Sign-in opens the **Registry & coordination** dashboard. Choose **Open registry**
or **Open coordination** there. **History in Grafana** returns to the dashboard.
Nginx checks the browser's permission to read this dashboard. Queries run with
the viewer's Grafana access to Prometheus. The Homepage widget token grants
no browser access. Use [Arbor sign-in](authentik.md#application-sign-in)
for Viewer access. Keep Grafana's local credentials for recovery.

On R640, `arbor-registry-metrics.timer` samples the local Registry summary,
sync worker and transport every minute through authenticated Unix sockets.
Only numeric gauges reach Node Exporter. Fingerprints, addresses, raw
records, peer IDs, errors and the socket token stay private. Leave
`arbor-runtime-status` masked.

Zero peers and connections are expected for a local-only participant. A
peer relationship can exist without a live connection. **Last attempt**
includes failed syncs. A worker with no new attempt for three minutes
after a success shows **Unknown**. A dash means no value is available.
Check **Local reads** for individual collection failures. If the whole
sample expires after three minutes, inspect the timer, the collector
service and Node Exporter on R640.

On **Fail2ban · SSH jail**, the local collector samples SSH jail statistics
every minute. Current bans and failures are gauges. Cumulative counts can
reset when the jail restarts. Missing or stale samples leave gaps. Inspect
`arbor-fail2ban-metrics.service` locally if the jail is healthy but counts
are missing. No addresses or individual login attempts are exported.

### Reading the detail dashboards

R640 and T320 publish numeric summaries once a minute. A missing series
means the collector could not establish a value. Check the corresponding
timer and service on the host before treating an empty chart as zero.
The HTTP probes and the local measurements run independently.

| Dashboard | What to check |
| --- | --- |
| RomM | Compare library and save totals with direct and proxy heartbeat checks. Counts depend on anonymous access to `/api/stats`. |
| Munda Manager | The gang and campaign endpoints can cache counts for 24 hours. Null results stay blank. |
| Warhammer Depot | Compare web reachability with the local API's database readiness check. A healthy database connection does not prove saves work. |
| Warhammer launcher | The local page should contain four expected link IDs. Destination probes cover the two backend services. They cannot verify browser link rewriting. |
| Homepage | Check R640 ingress and Authentik. Widget rendering is outside the probe. |
| Grafana | Check page, API and proxy response codes and dashboard search time. A quiet interval can leave the search chart empty. |
| Prometheus | Compare head series, ingestion rate and persisted block size. Check for missed rules and failed compactions. |
| Alertmanager | Firing and pending rules are local. Incoming updates include repeats. The local receiver sends no notifications. |
| Blackbox Exporter | Compare exporter reloads and scrape reachability against target failures and probe timeout use. |

### CrowdSec

In Grafana, open **CrowdSec** under Security. **Control status** checks
the service and its loopback endpoint on each host. **Metrics collection**
checks whether Prometheus received a successful sample in the last three
minutes. A healthy service can still have a failed collector.

The Homepage panels use the same local counts as the widget, sampled once
a minute on the widget host. Alerts cover the last 24 hours (up to 500).
Active bans count local alerts with an active ban decision. An alert can
outlive its ban. Neither value includes Central API alerts.

The per-host panels show retained alerts, active decisions from all origins,
ingestion, parsing and detection overflows. The engine can omit a series
when there are no matching events. **None reported** means the scrape
succeeded but the engine supplied no count. A gap means no sample is available.
Rate panels need at least two samples. Fail2ban enforces SSH bans separately.
To inspect individual alerts locally, use `sudo cscli alerts list`.

For missing data, check `systemctl status arbor-appdata.timer arbor-appdata.service`
and `journalctl -u prometheus-node-exporter.service -n 30` on the affected
host. In Prometheus, query `arbor_appdata_success{service="crowdsec"}`
and `time() - arbor_appdata_timestamp_seconds`. The collector reads only
loopback endpoints and publishes numeric totals through Node Exporter.
It has no CrowdSec credentials and discards source labels.

### CrowdSec Console

After activating the NixOS configuration, run the following on each machine
you want to connect. For remote use, open a terminal with e.g. `ssh -t t320-0`.
Keep the enrollment link private.

Finishing enrollment turns on Central API sharing. Supported alerts can
include source IPs or ranges, timestamps, scenarios and decisions even with
extra context disabled. The engine also downloads community decisions and
blocklists. Some Console plans allow remote decision management. Arbor
keeps optional context, custom and modified scenarios, and manual decision
sharing off. No firewall bouncer is installed.

1. Run `sudo arbor-crowdsec status` to check the machine's current state.
2. Run `sudo arbor-crowdsec enroll`. This registers the machine with the
   Central API and prints a [short-lived browser link](https://docs.crowdsec.net/docs/cscli/cscli_console_enroll/).
   Sign in to the intended organization and accept the engine. Repeat
   `enroll` for an expired link. It reuses the pending registration.
3. Run `sudo arbor-crowdsec finish`. It verifies the online enrollment,
   activates the credentials and restarts CrowdSec. If online startup
   fails, the tool restores local configuration and attempts a local restart.
4. Check `sudo arbor-crowdsec status` and the engine in the
   [CrowdSec Console](https://app.crowdsec.net/security-engines).

Once online, CrowdSec startup can depend on Central API availability when
its cached authentication expires. To recover local detection during an
outage, run `sudo arbor-crowdsec pause`. This restarts in local mode without
contacting the Console or removing the registration. Run `finish` to reconnect.
If interrupted, repeat the same command to restart with the intended settings.

The machine credentials stay under
`/var/lib/crowdsec/data/` with mode `0600`. The unregistered file contains
an empty YAML mapping. Pending credentials stay separate until approval.
Do not copy either file to other machines or into Git.

### Other security collectors

`arbor-security-metrics` samples SSH defaults, firewall jumps and counters,
and kernel audit backlog and loss. Packet counters can reset when rules
are reloaded. The service ingress guard counts drops before destination NAT.
Host firewall refusal counts cover only terminal verdicts in
`nixos-fw-refuse`. The remote Node Exporter guard has its own drop counter.

`arbor-clamav-metrics` reads systemd completion times and the installed
daily signature database header. Completion timestamps can disappear on
reboot. A successful update may leave the database unchanged. Inspect scan
failures locally to distinguish detections from operational errors.

Grafana loads the Prometheus plugin from the pinned Nix packages. Declare
any additional plugins in `services.grafana.declarativePlugins` before
activation. Grafana no longer scans manually installed plugins in its data
directory.

## Preflight and activation

Build from the same reviewed revision for both hosts and preserve their current
system generations. Follow the service discovery rollout and T320 migration
preflight for the underlying services. Follow the
[default deployment rule](../AGENTS.md#deploy-requested-changes-by-default)
for host activation. Tailnet policy changes still require separate approval.

1. Verify the expected Tailscale addresses with `tailscale ip -4` on each host.
   Check that the new ports are available with `ss -lntup`. The tailnet policy
   must allow R640 to reach T320 on TCP 9100, the existing DNS and ingress ports,
   and the configured direct application ports. Restrict Grafana ingress to the
   intended audience using the existing shared ingress policy and application
   authentication. The default profile uses HTTP inside Tailscale. The
   optional identity profile uses HTTPS.
2. Activate the approved T320 generation and verify its guard and exporter.
   Then activate R640 with the reviewed release procedure. Preserve the Grafana
   database in `/var/lib/grafana` and its encryption key. The admin password
   file initializes a fresh database. Rotate an existing administrator's
   password through Grafana. Keep the runtime password file provisioned for
   service restarts and database recovery.

### Grafana credentials on R640

The first switch or boot starts `arbor-grafana-credentials.service` before
systemd loads Grafana's credentials. It creates two independent random
values from 32 bytes each under `/var/lib/arbor-observability` (root only,
mode `0700`). The files are owned by root with mode `0600`.

- `grafana-admin-password` initializes the `admin` login for a new database.
- `grafana-secret-key` encrypts Grafana data and must stay with the database.

Back up both files with the approved secret manager after the first switch.
The service leaves an existing pair unchanged. For a restore, put the
original files in place before switching. If a file is missing from a pair,
permissions are unsafe, or an existing database lacks its credentials, setup
stops. Inspect `journalctl -u arbor-grafana-credentials -u grafana -b`,
restore the original files and retry the switch. The Homepage Viewer token
is provisioned separately.

### Homepage Grafana widget

The Grafana card shows the number of visible Arbor overview dashboards and
data sources. The count excludes detail dashboards. The card still links to Grafana
when these counts are unavailable.
Prometheus alerts stay in Alertmanager and can be investigated through the
authenticated monitoring tools.

1. In Grafana, create a dedicated **Viewer** service account in the organization
   that contains the Arbor dashboards. Generate a token for it using the
   approved secret-management procedure.
2. On R640, provision the token in `/var/lib/arbor-observability/homepage-grafana-token`
   with mode `0600` and owner `root:root`. Start or restart
   `arbor-homepage-grafana-widget.service` after provisioning or rotating it.
   T320 has no copy of the token.

Homepage 2.8 expects server-admin counts from `/api/admin/stats`. The R640
adapter reads the Arbor dashboard and data-source counts with the Viewer
token through Grafana's loopback listener. It returns only two integer counts.
In the full web profile nginx checks the authenticated Homepage user's
`arbor-grafana` membership before fetching the counts from loopback at the
fixed path. The browser requests `/api/arbor/stats` without receiving the
Viewer token. Grafana dashboard data still requires a login.

## Verification

From the checkout, evaluate both hosts and run the integration checks.

```sh
nix build --no-link .#checks.x86_64-linux.arbor-observability .#checks.x86_64-linux.arbor-observability-vm .#checks.x86_64-linux.arbor-services .#checks.x86_64-linux.arbor-registry-metrics
nix build --no-link .#nixosConfigurations.r640-0.config.system.build.toplevel .#nixosConfigurations.t320-0.config.system.build.toplevel
nix flake check
```

After activation, on T320 use `systemctl status arbor-node-exporter-firewall
prometheus-node-exporter` and `sudo nft list table inet arbor_node_exporter`.
On R640 check the targets and alerts.

```sh
curl -fsS http://100.97.17.20:9100/metrics >/dev/null
curl -fsS 'http://127.0.0.1:9090/api/v1/targets' |
  jq '.data.activeTargets[] | {job: .labels.job, instance: .labels.instance, health, lastError}'
curl -fsS http://127.0.0.1:9093/api/v2/alerts
```

Verify from another allowed tailnet client that the Grafana hostname resolves,
`/api/health` succeeds, and the four overview dashboards populate after login.
Open both Registry pages from the dashboard and verify their latest counts.
From a tailnet client
other than R640, confirm that `100.97.17.20:9100` refuses or drops connections.
Confirm that both hosts' LAN and Tailscale addresses reject direct connections
to the loopback backend ports.

## Security coverage

The **Security controls** dashboard lists each expected check per host. The
sampler publishes result codes, timestamps and aggregate scan counts with fixed check labels.
It keeps credentials, security logs, paths from scan output, banned addresses,
and raw CrowdSec metrics local. A check is **Unknown** when a result is
unavailable or more than three minutes old. `SecurityControlFailed` and
`SecurityTelemetryMissing` alert after five minutes in their respective states.

| Check | Signal and where to look |
| --- | --- |
| `host-firewall` | The firewall service and INPUT jumps are active. Inspect `firewall.service` and the `nixos-fw` chains. |
| `arbor-ingress-guard` | The Arbor prerouting chain contains a drop rule. Inspect `nft list table inet arbor_services`. |
| `auditd` | Both audit services are active and the kernel lists all three Arbor rule keys. |
| `lynis` | The monthly timer is active and the last report is at most 33 days old. |
| `vulnix` | The weekly timer is active and the last report is at most eight days old. |
| `tailscale` | The service is active and `tailscale0` has the inventory address. Check the daemon and tailnet connectivity. |
| `ssh-key-only` | `sshd` runs and its effective default settings enable public keys, disable password and keyboard-interactive authentication, and prohibit root passwords. Inspect `sshd.service` and `sshd -T`. |
| `fail2ban-sshd` | Fail2ban can report the SSH jail. Inspect `fail2ban.service` and run `fail2ban-client status sshd` locally. |
| `crowdsec` | CrowdSec runs and serves its local metrics endpoint. See `crowdsec.service` and use `cscli` locally to inspect SSH and Nginx acquisition. |
| `clamav-update` | The hourly FreshClam timer is active and its latest completed invocation succeeded within four hours. Inspect `clamav-freshclam.timer` and `clamav-freshclam.service`. |
| `clamav-staging-scan` | The daily scan timer is active and its latest completed invocation succeeded within 36 hours. Inspect `clamav-staging-scan.timer` and `clamav-staging-scan.service`. A failed use of `clamscan` requires local triage for detection or error. |
| `node-exporter-ingress-guard` | T320's exporter guard unit is active and its chain contains a drop rule. Investigate `arbor-node-exporter-firewall.service` and repeat the allowed and denied client checks. |

The ClamAV checks show **Awaiting result** while a newly active timer has no
observed completion within four hours for FreshClam or 36 hours for the staging
scan. These windows cover normal scheduling delays. After those windows, a
missing completion reports Unknown. An active job shows Awaiting result for up
to one hour for FreshClam or 24 hours for the staging scan. An active job that
exceeds its window reports Failing. To diagnose missing results,
check the node scrape target and `arbor-security-observability.timer` on that
host. Ban effectiveness, full firewall policy, SSH `Match` overrides, Tailscale
grants, malware detection coverage, and signature currency require separate checks.
The `host-security` build check covers the configured Nix dependency and CA
mitigations and evaluates deployment settings for these controls.

## Host audits

Every host runs Lynis on the first day of the month and Vulnix on Mondays,
starting at local midnight with up to two hours of jitter. Persistent timers
catch up after downtime. To seed the first reports after activation or retry
a failure, run the following on the target host.

```sh
sudo systemctl start arbor-lynis.service arbor-vulnix.service
sudo grep -E '^(warning|suggestion)\[\]=' /var/lib/arbor-lynis/report
sudo cat /var/lib/arbor-vulnix/report
sudo journalctl -u arbor-lynis -u arbor-vulnix
```

Lynis runs as root and writes a private log beside its report. Vulnix uses a
temporary service identity and a persistent cache at `/var/cache/arbor-vulnix`.
It needs outbound access to NVD. The last valid reports survive scan errors.
Treat matches as leads for review. Neither scanner remediates or blocks traffic.

On R640 and T320 the **Security controls** dashboard shows Lynis warning
counts and the number of derivations with Vulnix advisories. It omits unhealthy
scans. After the next successful reports, Lynis also shows the hardening
index, test count and suggestions. Vulnix counts distinct advisories in
affected derivations and groups them by CVSS v3 score. Missing scores remain
unclassified. These summaries exclude individual package and advisory IDs.
The control timeline shows scan health, including pending first runs
and failures. An empty panel does not imply zero findings. Check the timer,
service and report locally. Scans time out after two hours. eVolver and the
desktop keep results local.

Servers record writes and attribute changes to `/etc/passwd`, `/etc/group`,
`/etc/shadow` and the SSH configuration directory. The privilege rule covers
successful setuid, setreuid and setresuid calls with effective UID zero and a
login UID of at least 1000, excluding unset IDs. This is partial coverage.
Changes to Nix store targets outside watched paths can escape file watches.
Audit logs rotate at 32 MiB with five files. Reboot through the normal operator
process to apply the early boot audit parameters. Check for lost events and
inspect sensitive records locally.

```sh
sudo auditctl -s
sudo auditctl -l
sudo ausearch -k arbor-identity -ts today
sudo ausearch -k arbor-ssh -ts today
sudo ausearch -k arbor-privilege -ts today
```

## Interpreting results and rolling back

Prometheus scrapes every 30 seconds and retains metrics for up to 15 days or a
10 GB retention target, whichever prunes old blocks first. The size setting
governs block retention. Allow extra space for the write-ahead log and
compaction. Prometheus state is stored under `/var/lib/prometheus2`.

Blackbox probes come from the service snapshot. A direct check exercises the
published IP and port. A proxy check uses its canonical DNS name and health
path. Blackbox uses Arbor's DNS servers locally without changing the host
resolver. Checks on explicit health paths require a 2xx response. A service
using `/` as its health path may return a redirect to indicate it is reachable.
The probe records that status without following it. Probe status reflects
R640's view of the service. User login, access from other clients, and
application operations require separate checks.

The initial alerts cover missing exporter data, failed HTTP checks, missing
monitoring component metrics and low space on writable filesystems. Alertmanager
displays received alerts locally. External notifications require a receiver.
The stack has one collector. An R640 outage stops monitoring and alert delivery.

For a rollback, restore the recorded NixOS generation on each affected host
using the same release procedure. Keep the monitoring state and secrets in
place for recovery. Confirm each host's active generation, SSH, DNS, existing
service endpoints and TCP 9100 state after the rollback.
