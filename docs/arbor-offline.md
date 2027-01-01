# Offline Arbor candidate

This opt-in profile installs the Registry runtime and transport, local Bao, the delivery broker, and Admin and Explorer. R640 opts in when both candidate inputs are available. Read the [attended migration and commissioning gates](arbor-canary.md) before switching. The root exposes `nixosModules.arborBaoDelivery` and `checks.x86_64-linux.arbor-offline` only with component inputs that include the new modules and installed interface. Check that the VM attribute exists explicitly. A passing check on the previous lock can omit this candidate.

## Build and reproduce

Run from the clean root checkout with KVM and enough space for both
host closures and four guests. Use the published revisions pinned in
`flake.lock`. No local component overrides are required.

```bash
set -euo pipefail
test -z "$(git status --porcelain)"
git rev-parse HEAD
jq -e '.nodes["arbor-registry"].locked.rev == "4729ef26f99c826e8c915217c9d2ae3ff279e72b" and
       .nodes["arbor-manager"].locked.rev == "5f7e3d87ae2d169fa04ed33bc555d97beb58dfb1"' flake.lock
nix eval --json .#nixosConfigurations.r640-0.config.cluster.baoDelivery.enable | jq -e '. == true'
nix build --no-link -L .#checks.x86_64-linux.{arbor-registry-admin,arbor-registry-web,arbor-r640-bao,arbor-installed-tuis,arbor-offline}
nix flake check --keep-going
nix build --no-link --print-out-paths .#nixosConfigurations.{r640-0,eVolver}.config.system.build.toplevel
```

See [Registry administration](registry-admin.md) for activation and acceptance checks.

Use `--rebuild` for fresh execution when the VM result is already cached. Run Registry's runtime, existing-root-pair and registry-runtime-vm checks separately for fresh enrollment, authenticated probe traffic, and account migration and reversal. Run both component flake checks. Record cache reuse, test failures and incompatible systems separately. The test VLAN has no uplink. Gamma is an unauthorized delivery peer and hosts the temporary mailbox. Stop it before recovery. An additional networkless guest, Omega, holds the recovery keys and independent watermark. Only public recipients and encrypted bundles traverse the trusted test exchange. The operator-code relay models a private channel between cooperating test operators. Never use this relay, the test clock witness or the test recovery exchange on live machines.

## Installation and custody

R640 uses [automatic switch commissioning](arbor-canary.md#automatic-openbao-setup).
Follow its host-key backup exclusions and recovery instructions. The
following manual commissioning instructions apply to the generic profile.

Import the profile explicitly on each participating node. Set the realm and a private commissioning mailbox on both sides, `cluster.baoLocal.slots` to local unit basenames, `cluster.baoDelivery.slots` to allowed issuers per slot and `clockWitness` to a root-controlled path in /run. Refresh that witness only while time is trusted within 30 seconds. Configure the issuer verifier and notify-capable consumers under Registry's modules/delivery.md. Only name services in notifySlots whose READY contract verifies the exact credential against the issuer. Set the public installed inventory, give approved operators the arbor-operators group and verify sudo prompts. Disable swap or use encrypted swap. Follow Registry's modules/bao-local.md for commissioning, protected descriptors and unseal. Keep independent custody away from both the instance and backup. Pair according to [the existing-root procedure](registry-root-pair.md). Pin the peer route to each confirmed identity before delivery.

For cold recovery, first freeze administrative actions, withdraw or fence consumers, stop refresh timers and jobs, Registry, transport, broker socket and instances, then Bao. Verify quiescence. Preserve numeric owners and modes for /var/lib/arbor-bao, arbor-bao-local, arbor-delivery-private, arbor-registry and arbor-registry-transport together, adjusting for explicit state directory settings. Encrypt the complete export for an independent custodian. Exclude /run, unlock shares and recovery private keys. Record the current authenticated bundle digest, configuration, signer generations, denials and version watermarks in separate trusted custody. Never infer freshness from the bundle itself.

Keep the original offline. Verify the latest authorized export before writing to empty isolated state. Use the same packages, node and Raft parameters, slot policy and UID layout. Keep delivery and consumers fenced. Explicitly unseal, reauthenticate, verify cluster identity, source versions and complete signing history, and reconcile later retirements and denials before restoring access. Recheck both fingerprints, peer ID and receipt history. Abort on missing or stale evidence, inconsistent history, unexpected permissions or duplicate identity. Preserve the stopped source and isolate the failed restore. Replacing a signer needs an authenticated lifecycle replacement, independent approval and rejection of all former positive authority. Never bootstrap a fresh identity over retained state.

## Release and rollback

Publish reviewed component commits first under separate authority. Verify independent fetches, NAR hashes and transitive inputs, including systemd-vaultd and nixpkgs. Align component URLs, root lock and gitlinks to fetchable revisions in one reviewed root change. Confirm the VM output is still present, rerun the same checks and both host closure builds from a clean clone without overrides, and gate on review and hosted CI before publication. Local overrides prove only their recorded tuple.

Before activation, rollback means dropping the candidate from composition. After isolated commissioning, withdraw bindings and verify stopped consumers and issuer invalidation. Quiesce as for recovery. Preserve the complete private state and revert matched packages, profiles, route settings and account ownership together. Follow the account reversal procedure in the pairing guide. Never start older binaries on incompatible state. Keep writers stopped and restore the independently verified compatible snapshot instead. A rollback cannot recall copied credentials.
