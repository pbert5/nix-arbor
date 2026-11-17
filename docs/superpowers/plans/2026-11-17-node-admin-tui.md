# Arbor node administration TUI implementation plan

> **For agentic workers:** Use superpowers:subagent-driven-development with the user-selected multiple GPT-6.2 Astra high agents. Execute reviewed workstream contracts in dependency order. The checkboxes track work still to be done.

**Goal:** Run `arbor-manager tui` on an Arbor node to administer that node's OpenBao, Registry, OrbitDB and supported VPNs. Ship a tested local consumer rotation as the first write milestone.

**Architecture:** Extend Manager's existing terminal interface and reuse the separately owned admin operations. Manager dispatches named actions through versioned, authorized component adapters. Nix Arbor composes exact reviewed revisions and an opt-in local profile.

**Tech stack:** Python curses and standard library, Nix/NixOS, Registry's Python runtime, its OrbitDB/Helia Node transport, the existing Network Manager and Yggdrasil provider, OpenBao 2.7.2 as web UI parity baseline.

**Spec:** [Approved design at a3b1ce1](../specs/2026-11-17-node-admin-tui-design.md).

## Global constraints

- A live session binds to this machine for its lifetime. Only a verified node-owned single-server Bao authority may accept mutations. Peers can participate through their own local sessions.
- Preserve the packaged five-tab snapshot and demo viewers, their flags, selection and data access behavior. No live credentials in either mode. Retain the explicit snapshot socket's narrow network read.
- Metadata refresh and capability checks may issue only known passive operations. Each write, issuance, reveal and ceremony has a distinct authorization boundary. Scrub secret material and terminal control characters from every public output.
- Use disposable services for testing. Never invoke an existing host lifecycle command on r640-0 or eVolver in these workstreams.
- Use Git worktrees rooted in each component's actual main checkout and read its closest instructions. Only a task's owner writes its branch. Reviewers read the exact candidate SHA and owners repair findings before handoff.

## Review focus

1. A local standby can forward a credential-bearing request even when the client refuses redirects. Check the actual received traffic and the role-change window in B1.
2. A CAS conflict or lost issue response can tempt the UI to repeat a non-idempotent action. Test B2 and M2 for zero repeat calls and explicit unknown outcome.
3. Version 3 can contain version 1's value. Check version-specific evidence independently at Bao, provider and consumer in C1 and V1.
4. A signed request can return after its scope or generation changed. R2 checks rejection at both terminals and the authoritative service.
5. A reachable or newly reconnected VPN peer can remain unauthorized. N1 compares transport, accepted state and applied generation under partition and withdrawal.

## Starting revisions and handoffs

| Repository | Frozen input | Ownership and integration |
| --- | --- | --- |
| Nix Arbor | Design based on `6718ba72cb27a8a6ba93eb94833ebc17cd605c06`. Root implementation base `19c6107817cc18841c6bd431efac66bed5378dbb` adds verified paired transport and Registry restart to the host-checked lifecycle merged at `f513493b4d436b4fd57dc2d870576b30bb10b04d`. | Root owner handles opt-in node composition, input pins, cross-component VM and root checks. `tools/arbor/registry` can use SSH for eVolver. Reuse the checks in `tools/arbor/registry-host.sh` through local typed operations. Do not turn the host selection wrapper into an operator transport. |
| Arbor Manager | Root pin `a7a365dded1350e3c6ee55b7dcf70ac00f0c0a8d`. [PR 1](https://github.com/pbert5/arbor-manager/pull/1) viewer `5816b0153a7c02276510a7d006635845511963b3`. | The existing owner committed the setup, standalone init, enrollment and session inventory menu plus tests as `20ca81b427df625507b1a621dbb03838157591df` on `agent/manager/registry-manager-tui`. Use that exact candidate as the base of fresh Manager worktrees. M2 verifies the owner handoff and tests before integrating its `tui --admin` operations. |
| Arbor Registry | `6147dd3a40c1787d1385d23617884499aeb5302d` | `agent/registry/admin-pairing` has committed enrollment and its adapter as `0b149d59206379aa11d633c9778e2066d8654fa9`. Use that exact candidate as the base of fresh Registry worktrees and verify the owner handoff before integration. The implemented request, approve and finish operations exchange public signed artifacts against a preconfigured authority. R2 extends them and honors their self-root and generation preconditions. R1 initially owns only new status projection/tests. C1 owns the provider, vault runtime module and its tests. Serialize later edits to the daemon, adapter and flake. |
| Network Manager and private Yggdrasil | `2f551e4def84777d976cd243eb1a470f7e4bf611`, `8543a1c0bac87553ba1ffb8c3d015303947f907d` | N1 owns the capability/readback contracts and disposable provider verification. The separate one-pair host specialization and Ygg private-listener/firewall changes require reviewed provider handoffs before relying on those capabilities. Keep any active successor worktree with its current owner. Check for newer reviewed handoffs before proposing a provider change. |

The primary executor records ownership and dependencies. Each workstream below supplies contract content under this plan as parent. At dispatch, record the ticket or approved workstream identifier, exact component base SHA, branch and worktree, dependencies, authorized files, interface, acceptance, reviewer and intended integration branch. Use `agent/<role>/<workstream-slug>`. Proposed destination names below are component-relative. Each owner records upstream base movement and keys its final review and test results to the handed-off SHA. A clean archive of the PR 1 revision passed the Manager tui and cli flake checks on x86_64-linux. Repeat both on the newer admin candidate. Separate committed ancestry, independently reviewed results and actual deployed pins in every handoff.

**Initially independent:** M1, B1's transport and lifecycle contract tests, C1's provider evidence, R1's status projection, N1's pinned provider inspection/tests, and P1's route inventory. Use one writer per file family, start only as many as session capacity supports, and let the owning stream obtain independent review. P1 freezes the inventory before any parity claim. B2, M2, V1, R2, S1 and I1 have explicit dependencies below.

## M1 · Local profile and shared action policy

**Owner and inputs.** Manager, starting at the Manager candidate above. Create `admin/local_profile.py`, `admin/actions.py`, `tests/test_admin_policy.py`. Keep the active CLI, admin helper and flake under their current owner.

- [ ] Write failing policy tests. A missing profile yields a local setup diagnostic. A disallowed profile owner, writable ancestor, unsafe socket peer, off-node address, remote executable override or service identity mismatch produces zero outbound requests. A new/unknown operation stays unavailable.
- [ ] Implement `load_profile()` using a fixed installed path and an injected test reader. Agree with I1 on `/etc/arbor-manager/node-admin.json` version 1 containing node ID, service identities/endpoints, namespace/realm, provider declarations and public binding references. Credentials are acquired separately. Return an explicit unavailable state per service.
- [ ] Implement `prepare(action, context, inputs)`, `submit(preview, credentials)` and `reconcile(receipt)`. Bind previews to service, principal, resource, scope, freshness, lifecycle and revision. Maintain allowlisted public results and one operation ID per attempt. Redact service strings, errors and unsafe terminal bytes. Expose a small passive metadata interactor independently of write paths.
- [ ] Run `python3 -m unittest discover -s tests -p test_admin_policy.py -v` before and after implementation. Commit the verified policy API and fixture profile to the Manager integration owner.

## P1 · Tagged OpenBao parity inventory

**Owner and inputs.** Manager. Own new `docs/openbao-ui-coverage.md` and `tests/test_bao_coverage.py`. This is the acceptance ledger for B2 and S1.

- [ ] Inventory the 2.7.2 router, mounted engine routes, supported/mountable engine helpers, login helpers, tools, console and API explorer referenced by the approved design. Give each workflow a stable row and action name, capability prerequisites, effects, terminal entry path, fixture and verification status.
- [ ] Add a small test that rejects duplicate IDs, missing dispositions, terminal claims without a corresponding test identifier and silent disappearance of baseline workflows. Run `python3 -m unittest discover -s tests -p test_bao_coverage.py -v`. Commit the ledger with every initially unimplemented workflow marked open.

## B1 · Operator OpenBao transport, custody state and session boundary

**Owner and inputs.** Manager owns new `admin/bao_client.py` and `tests/test_bao_client.py`. I1 owns provisioning the actual local service identity and its readiness evidence. Reuse an existing approved lifecycle helper through its public status contract where one is installed. A credential-delivery GET adapter or controller socket cannot authenticate an operator.

- [ ] Start with the disposable `openbao-runtime` fixture from the Registry flake and pin its actual Bao binary/version. Use isolated HOME, temporary credentials and ephemeral loopback listeners. Keep real service paths outside unit tests.
- [ ] Write fake-transport tests for bootstrap required, sealed, configuration incomplete, ready, shared active, standby, unreachable and unknown topology. Assert only permitted local public status from shared/standby/unverified authority. Spoofed proxy/redirect and transparent standby forwarding must deliver zero credentials to a secondary server.
- [ ] Implement a bounded local transport and `bao_state(profile)` returning lifecycle, server/cluster identity, local role, verified single-node ownership and observation time. Require evidence of exclusive storage and enforced single-server membership. Send `X-Vault-No-Request-Forwarding`, refuse redirects, ignore ambient endpoints/proxies and bind TLS or authenticated local relay trust to the profile. Recheck state and identity before submission. A readiness endpoint can diagnose but cannot provide proof of exclusive ownership by itself.
- [ ] Implement scoped in-memory operator sessions and invalidation on namespace, role, credentials, lifecycle, profile or timeout changes. Terminal actions consume named capabilities, with no raw console. Run `python3 -m unittest discover -s tests -p test_bao_client.py -v`. Handoff the tested client and its explicit missing-service states.

## C1 · Registry credential delivery evidence

**Owner and inputs.** Registry provider at its frozen base. Own `runtime/arbor_registry_runtime/openbao_provider.py`, `modules/vault-runtime.nix`, new `runtime/tests/test_delivery_receipt.py` and `tests/vault-provider-vm.nix`. Retain existing watcher/bridge behavior, including retry of failed consumer refresh.

- [ ] Test KV v2 responses with versioned metadata, a legacy response without a version, atomic write failure, retry and a new version containing an old value. The provider may record retrieval only for the exact binding/version it observed. Exclude hashes, secrets and private destination details from public receipts.
- [ ] Publish an authorized public binding inventory and separate versioned provider evidence with observation time. Record materialization only after the corresponding protected write. Keep any internal readiness marker private. If the provider cannot correlate a version, expose unknown. Preserve existing provider response contracts and credential modes.
- [ ] Add the consumer probe contract for an opted-in local service. Return binding, applied version or unknown, observation time and public outcome. Correlate with application use via authenticated readback or a version-bound challenge. A process restart or identical credential bytes cannot establish which version was used.
- [ ] Run `nix build .#checks.x86_64-linux.runtime .#checks.x86_64-linux.vault-provider-vm .#checks.x86_64-linux.openbao-runtime` and `nix build .#checks.x86_64-linux.vault-provider-bridge-vm` when its behavior changes. Commit provider changes and report the exact checked receipt schema to M2/V1.

## R1 · Registry and OrbitDB inspection

**Owner and inputs.** Registry. Initially own new `runtime/arbor_registry_runtime/operator_status.py` and `runtime/tests/test_operator_status.py`. Integrate with the daemon and adapter only on the committed pairing handoff or through that owner.

- [ ] Test a transport status projection with configured/connected peers, realm/epoch, peer ID, stream database addresses, join/update/leave counters and most recent observations. Add stale, absent and malformed transport replies, and accepted/quarantined counts that diverge from transport observations.
- [ ] Implement `project_status(registry_status, transport_status, observed_at)` and a bounded metadata page for accepted records and safe quarantine reasons. Preserve authority validation. Treat lag and convergence as unknown without peer/checkpoint evidence.
- [ ] Expose authenticated Inspector reads and bounded manual sync through the versioned operator boundary. Retain the v1 Manager adapter's original operations and redaction. Sync is a separately submitted action. Check daemon and adapter authorization as well as local socket identity.
- [ ] Run the Registry runtime and `two-node-convergence-vm` flake checks. Cover disconnect, reconnect, admission and quarantine. Commit the projection separately if the shared integration files are still owned.

## N1 · Network Manager and VPN operations

**Owner and inputs.** Network Manager and Yggdrasil component owners. Centralize writes to shared provider and transport files under their existing owners. M2 consumes public typed responses exclusively.

- [ ] Drive the pinned Network Manager Unix interface against the pinned provider fixture. Record which status, provider, endpoint and route responses already include accepted and observed state, local tunnel identity, desired/applied generation, capabilities and freshness. Add a failing contract for each missing field used by the TUI.
- [ ] Implement authenticated preview/apply/withdraw with calling-operator authorization, generation checks and enforcement at the actual provider. Add status readback after successful apply, rejection, timeout or restart. Reject loss of the management path absent independent recovery. Expose LAN observations and inactive provider states, including unconfigured Tailscale.
- [ ] Exercise a disposable private Ygg network through authorization, observed-only denial, stale/revoked changes, reapply, partition, recovery and withdrawal. Verify actual provider state and route evidence. Commit the narrow adapters and VM checks. The component handoff supplies exact check names and two pinned revisions.

## M2/B2 · Packaged UI and the first write milestone

**Owners and dependencies.** M2 owns `bin/arbor-manager`, `bin/arbor-manager-tui`, integration with `bin/arbor-manager-admin`, `flake.nix` and `tests/tui.py` in Manager. Start from the exact committed admin/viewer handoff plus M1. B2 owns new `admin/bao_kv.py`, `admin/consumer.py` and unit tests, consuming M1, B1 and C1. Tests may run with typed fixtures while services are in development. Enable actions in the packaged product only when their real backend passes.

- [ ] Extend the packaged PTY test. With no snapshot start local Overview, with missing services show a local diagnostic, and preserve the existing snapshot/demo command contracts. Test narrow terminal, back/focus/filter, cancel and interrupt. Verify demo/ordinary snapshot create zero admin clients and explicit snapshot socket reads only network counts.
- [ ] Integrate existing admin-operation handlers behind local-menu actions after handoff. Preserve any supported prior entry point with its established semantics. Reject runtime executable, socket or config overrides in the trusted live dispatch path. Integrate Nodes, Registry/OrbitDB Diagnostics, VPN/Network, Access, Secrets, Recovery and plan inspection into one shell. Show actual capabilities, scope, data source and observation age.
- [ ] Add approved KV v2 operator commands for metadata, masked write with CAS, explicit reveal and restore of a readable prior version as a new version. Make reading prior secret bytes an explicitly authorized operation. Bound drafts and clear sensitive screens on expiry, blur and exit. Unknown outcomes trigger reconciliation, never automatic repeat.
- [ ] Connect local service detail → authorized public binding → KV version → provider receipt → application probe. Show missing mapping/retrieval/consumption independently and allow navigation back to the same service. Assert the reader cannot write or restart the service, and a CAS conflict preserves the other writer's update.
- [ ] Run B2's targeted unit tests and `nix build .#checks.x86_64-linux.tui` and `nix build .#checks.x86_64-linux.cli` against the packaged Manager, including simulated stale form/duplicate submit, secret sentinel scans and named typed commands through menu, palette and explorer. Commit the live-read shell independently, then the verified gated write form.

## V1 · Prove local delivery before expanding writes

**Owner and inputs.** Root VM owner. Create `tests/node-admin/consumer-vm.nix`, wire the check once via `modules/checks.nix` with I1 coordinating shared root files. Consume exact M2/B2, B1 and C1 heads and the minimal opt-in profile from I1.

- [ ] Start disposable real Bao, versioned KV, provider watcher and a local application that uses its credential in a checked functional transaction. Drive the packaged terminal, create v2 from v1, and verify the independently observed provider retrieval and application use. Restore v1 as v3 and verify receipt/probe v3 even though its value matches v1.
- [ ] Withhold the probe, then the binding inventory and assert appropriately scoped unknown states. Attempt a denied write, stale CAS and interrupted response. Count committed versions, verify unchanged consumer state on denial and inspect sanitized output. Prove no raw values or digest appear outside explicit private handling.
- [ ] Run `nix build .#checks.x86_64-linux.node-admin-consumer-vm` and retain fixture revisions, PTY assertions and receipt evidence. This passing gate authorizes expansion of write coverage within the codebase.

## R2 · Signed identity and local service recovery

**Owners and dependencies.** Registry owns signed operation implementations in its runtime and the versioned manager adapter after the pairing owner's exact commit. Manager owns the corresponding Access/Recovery screens after M2. Service control follows the Registry module's declared units. Activate guarded write screens after V1.

- [ ] Reuse the committed init and requester/approver/finish contracts. Add the remaining rotation, revocation, severance and recovery transitions with scope, predecessor, expiry and anti-replay checks. Expose separate local requester and approver screens; preserve pending state across disconnect and restart. Reject self-approval when separate authority is required.
- [ ] Add operator-managed bootstrap peer mutation to the local service controller, preserving immutable declarative entries. Add guarded per-unit restart, checkpoint creation and verification, restore preflight, confirmation bound to checkpoint and verified post-recovery identity/history. Fail closed for unknown service names, unsafe rollback or uncertain outcome.
- [ ] Extend `runtime/tests/test_manager_adapter.py` and `tests/two-node-convergence-vm.py` plus Manager PTY tests for two local consoles, wrong signer/scope, replay, recovery, peer changes, interruption and receipt generation. Check no acceptance follows a transport-only event. Hand off separate reviewed service and Manager commits.

## S1 · Complete OpenBao and provider-specific screens

**Owners and dependencies.** Manager owns `admin/bao_access.py`, `admin/bao_engines.py`, `admin/bao_system.py`, matching PTY tests and P1 coverage updates. One writer integrates the registry of actions and live shell. Use P1/B1/M1, tested backend operations and V1 before enabling further writes.

- [ ] Implement sessions and access families in reviewable batches. Deliver supported token, userpass, LDAP, JWT/OIDC and RADIUS flows, MFA, aliases/merges, groups, policies, token/lease management, namespaces and OIDC provider administration. Test namespace switching and denied fields/actions. Use isolated IdP and auth fixtures.
- [ ] Implement KV v1/v2, cubbyhole and generic handling, version metadata and guarded reveal/diff, deletion/undeletion/destruction, mounts/tuning, database, SSH, transit, PKI and Kubernetes typed operations. Include mount-only and capability-specific engines from P1. Passive visits to a dynamic credentials page issue zero leases; one authorized submit issues exactly one.
- [ ] Cover system/storage status, Raft snapshot save/restore, seal, wrapping and the tagged tools through explicit typed actions. Reuse a reviewed private custody helper for bootstrap, unseal, resume and root retirement, with only public state passed back to the terminal. Test unavailable helper, interruption, verified private outputs, retired initial root, and readiness gate on all entry points.
- [ ] Add R1/R2 and N1 drill-downs, freshness, preview and verified post-action receipt states into the existing shell. Every action uses the shared dispatcher. Scan terminal captures, helper outputs, stderr, audit and persistent files for sentinel leaks. Confirm each parity row against its test at the exact revision. Obtain operator disposition for remaining exceptions. Commit and independently review each family.

## I1 · Compose the node profile and integrate

**Owner and inputs.** Root integration owner on a fresh branch from the root implementation base, reconciled with later main. Start an opt-in composition and the minimal V1 fixture once the profile contract is stable. Production-facing input updates require immutable component revisions.

- [ ] Add `modules/node-admin.nix` and export the opt-in module via `modules/components.nix`. Install the packaged Manager and a root-owned public profile referencing configured node-local services. Keep custody and auth material out of Nix/store paths. Tie per-service authority to authenticated local peers and fixed operations. Use trusted unit/storage/membership evidence for Bao readiness and single-node eligibility.
- [ ] In disposable VMs, test verified standalone Bao, shared leader, local standby with native forwarding enabled, unknown topology, profile changes and a role transition between confirmation and submit. Check network captures for no off-node credential-bearing request. Validate the lifecycle through controlled private helpers on disposable storage.
- [ ] Integrate component SHAs in a temporary fixture or with scoped Nix input overrides until reviewed revisions are available at immutable sources. Then update only relevant root flake inputs, gitlinks, module exports and checks. Coordinate edits to `modules/checks.nix` with V1 and preserve newer unrelated entries.
- [ ] Run the packaged demo, snapshot, live and partial-outage PTY cases, V1, the two-node enrollment/recovery and OrbitDB cases, and the real private VPN lifecycle in the composed VM. Then run `nix fmt` for changed Nix files and `nix flake check` for each changed flake. Verify candidate and integration-base revision separately.
- [ ] Hand off one evidence packet per owner with branch/worktree, base/head, changed scope, commands and outcomes, independent reviewer and finding IDs, trust assumptions and next dependency. Release, production activation, migration or actual custody operations need separate human authorization. Preserve unmerged/outstanding work and report exact blockers for absent reviewed inputs, unavailable VM builders or unaccepted parity gaps.
