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

Run `arbor-admin` or `arbor-explorer` from any directory on a host with the
Arbor installed-tools module. `tools/arbor/tuis/admin`,
`tools/arbor/tuis/explorer`, `tools/arbor/admin` and `tools/arbor/tui` resolve
to the installed commands. The `admin-registry` alias also uses this
installation and accepts an optional `--overrides FILE`.
Use `arbor-admin-demo` or `arbor-explorer-demo` for fictional data. On hosts without those commands the launchers retain checkout mode. Explorer
evaluates the checkout's machine inventory, Admin builds its locked Registry
adapter, and admin-registry authenticates via sudo before opening the console.
Only explicitly selected demos use fictional data.

Explorer displays the installed build revision and static public inventory.
The Nodes tab identifies configured nodes and overlays current Registry
observation and connection status. The Registry and Delivery tabs show
accepted public metadata and receipt stages. An unavailable projection
leaves the configured inventory visible. Press `r` to refresh runtime
observations. Explorer has no credential value operations.

Admin runs under your user account. Run it in a terminal and authenticate
when a protected operation needs the Registry service account. The host
administrator grants that access through the `arbor-operators` group.
If authentication expires, repeat the operation after inspecting its state.
A capability or version error calls for checking the installed Registry
daemon and adapter together.

Admin steps 1–7 inspect identity, initialize standalone roots, enroll fresh
nodes and change Manager session overrides. Step 8 pairs existing roots.
Use Status before Offer or Accept, compare root identity with the other
operator, and confirm the active relationship digest on both hosts.
Step 9 lists or inspects credentials and previews Generate, Import, Grant,
Revoke, Rotate and Retry. Review issuer, target fingerprint, slot, expiry,
scope, effect and revision before typing `APPLY`. Request a fresh preview
if the revision changes. For Import, enter the value only at the protected
helper's prompt. Enter public identifiers in Admin prompts. Inspect the
resulting receipt stages in Explorer.

Admin's session state override defaults to
`${XDG_STATE_HOME:-$HOME/.local/state}/arbor/session-overrides.json`.
It takes effect when Manager planning consumes it.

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
