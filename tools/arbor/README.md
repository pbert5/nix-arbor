# Arbor tools

Run the Manager snapshot and network executables from any working directory via their checkout paths. They
use the root flake's locked Arbor Manager package; Nix with flakes enabled and
cached or fetchable flake inputs are required. Component submodules and a
separate Arbor CLI installation are not required.

```sh
tools/arbor/status --snapshot deployment.json --socket /run/arbor/networkd.sock
tools/arbor/nodes --snapshot deployment.json --scope selected --format names
tools/arbor/inspect --snapshot deployment.json --name my-node
tools/arbor/snapshot --snapshot deployment.json
tools/arbor/plan --snapshot deployment.json --format text
tools/arbor/network/status --socket /run/arbor/networkd.sock
```

Use `--help` on any command for options. Snapshot, nodes, inspect and plan
read an existing Manager deployment snapshot and use Manager's validation;
they do not generate a Registry snapshot. Snapshot prints the validated
snapshot, while plan presents its embedded deployment plan. Network queries
require an explicit socket. Status exits nonzero if either input was omitted,
invalid, or unavailable, and reports each separately. A reachable network daemon
may still report `ready: false` or a reload error; inspect its returned status. Snapshot output includes the raw snapshot; plan output is also unredacted. Both
can contain sensitive fields;
handle it accordingly. These commands do not deploy or modify hosts.

## Terminal interfaces

```sh
tools/arbor/tuis/explorer
tools/arbor/tuis/admin
tools/arbor/tuis/admin-registry
tools/arbor/tuis/explorer-demo
tools/arbor/tuis/admin-demo
```

Explorer evaluates the checkout's real machine configurations at startup and
creates a temporary Manager deployment snapshot. It is read-only; the plan is
an inspection of all eligible machines, not a deployment. Restart it to
reevaluate changes. Admin uses the locked Registry runtime adapter and its
default `/etc/arbor-registry/config.json`. The operator needs permission to
access the Registry socket and token. On this host those are restricted to the
`arbor-registry` service account, so the ordinary `ash` account can open Admin
but Registry actions fail without separately configured access. Use the explicit
`admin-registry` variant on hosts where sudo permits access as `arbor-registry`:
run it in a terminal: it prompts for sudo authentication before opening the console, then runs only
the adapter as that service account, with the fixed local Registry config. It
rejects custom adapter and config options. If authentication expires during a session,
exit and reopen the variant to authenticate again. Admin actions can modify Registry state;
opening the console itself does not. Demo variants use fictional data. The
state edits default to `${XDG_STATE_HOME:-$HOME/.local/state}/arbor/session-overrides.json`;
this is a separate session override and does not change the evaluated machine
inventory unless incorporated into its sources. The old `tools/arbor/tui` and
`tools/arbor/admin` paths remain aliases. Pass Manager
TUI options after the launcher name. See the [Manager operator guide](https://github.com/pbert5/arbor-manager#administration-console)
for controls and action previews.

## Local Registry

Run the commands for your host from its checkout. On eVolver, for example,
run `tools/arbor/registry/status eVolver` in `~/nix-arbor`. For status, inspect, and summary, omit the target to use the local hostname.
Initialization and restart require an explicit host. From r640-0, selecting eVolver
uses the configured `root-evolver` SSH alias with strict host-key checking,
public key authentication, and noninteractive sudo. The SSH route streams the
helper from the invoking checkout. The r640-0 target requires running on r640-0.

The commands use Bash, jq, systemd, sudo and the adapter from the running
Registry service’s Nix store package. Run local identity commands in a terminal
if sudo needs your password. The adapter runs as `arbor-registry` and reads the
token itself. In VS Code, choose **Tasks: Run Task** and select **Arbor: Registry**.

```sh
tools/arbor/registry/status r640-0
tools/arbor/registry/status eVolver
tools/arbor/registry/inspect r640-0
tools/arbor/registry/inspect eVolver
tools/arbor/registry/summary r640-0
tools/arbor/registry/summary eVolver
```

Status checks both unit states, their canary state directories, the local IPC
configuration and the masked status probe. Inspect discovers any existing
local identity. Summary also checks public record and projection counts.
A fresh host has `initialized: false`, no discovered node and zero records.
If a check fails, stop and inspect that host's unit status and configuration.
Retain historical state and any unclaimed key material.

When ready to initialize an independent root on each host, run the following
one at a time. Each invocation writes genesis for the selected host in
`nix-arbor-live-v1` or asks the daemon to verify an existing matching genesis.
The daemon rejects conflicting domains and keys. A failed initialization may
have written state. Inspect and summarize the host before any retry.

```sh
tools/arbor/registry/init-self r640-0
tools/arbor/registry/init-self eVolver
```

Record the public fingerprint from each result and verify the two differ.
Expect generation 1, local genesis, self-rooted, zero parents and zero peers.
The two identities have independent authority. Peering, enrollment and private
Ygg activation are outside this workflow.

To test persistence during a maintenance window, restart one host at a time.
The command requires an initialized identity and restarts transport and Registry
in one systemd transaction. Registry starts after transport. The check waits
for the transport Unix listener (using `ss`) and a valid adapter reply, compares
the full public identity, and verifies both services are active. A mismatch or
unavailable service exits nonzero.

```sh
tools/arbor/registry/restart-check r640-0
tools/arbor/registry/restart-check eVolver
```

For checkout setup and machine switch commands, see the
[checkout tools guide](../README.md). The [synthetic acceptance harness](../../tests/arbor-registry/README.md)
runs separately from either host.

## Services

Use `tools/arbor/services list`, `ports`, `check`, `resolve romm`, `status`
or `dns-test` for the static service inventory and read-only probes.
See [service discovery and rollout](../../docs/service-discovery.md) for
onboarding, network policy, Tailscale configuration and rollback.

## Device trust

Run `tools/arbor/trust-ca --help` with Python 3 and OpenSSL 3 available.
The [offline guide generator](../../docs/identity.md#device-setup) checks the
public root against the supplied fingerprint and creates a new directory.
It never modifies a trust store.

See [application releases](../../apps/README.md) for `tools/arbor/apps`.
