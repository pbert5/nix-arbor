# Pair two existing Registry roots in an isolated network

Use two independently initialized generation-one roots. Each operator needs a trusted local terminal, the existing Registry identity and its public fingerprint, and the expected identity, fingerprint and transport peer ID of the other operator. Exchange those public values over an independent authenticated channel. Keep the existing SSH management routes. Pairing creates one parent relationship and grants no service access.

## Installation contract for integration

Use the reviewed Registry input for both the service-contract module and the installed runtime. Install its `arbor-registry-runtime` package including `arbor-registry-manager-adapter` and `arbor-registry-pair` (package 0.1.0, adapter v1). The matching transport is `arbor-registry-transport` 0.1.0. Match the exact component revision because the package version alone does not identify the feature. The Registry and transport units use separate accounts under the `isolated-v1` profile.

Set `cluster.registry.runtime.transportRealmId` to the existing identity domain, keep epoch 1 and set `pairingRelayUrl` to the isolated mailbox WebSocket endpoint. Empty listen and bootstrap lists disable peer networking. A null realm allows an unbound local relationship only. The installed helper otherwise uses its standard relay when no mailbox is configured. For the offline gate, supply the isolated endpoint on **both** nodes.

For a synthetic migration, stop Registry and transport and verify the old process has exited. Preserve the two disjoint state directories and compare fingerprints and the transport key before and after the switch. The token unit migrates the default nonempty Registry-owned token from 0600 to 0640 with group arbor-registry. The state directories remain 0700 and the runtime directories become 0750. Never share a custom token silently. Check its group and mode before switching. A partial migration requires leaving both daemons stopped until the profile and ownership agree. Roll back by stopping both again, restoring the old service definitions, transport ownership and 0600 token, and checking both identities. Keep all committed pairing state for recovery. Reverting software does not revoke access or erase a relationship.

## Operator flow

1. Compare the existing identities with `identity/inspect`. Use `pairing/status` on both consoles with the same `parent` and `child` names. Confirm that the local name, generation, realm and public fingerprint are expected.
2. Use `pairing/offer` on the parent and `pairing/accept` on the child. Each uses that console's status revision as `expectedRevision`, plus an opaque `requestId` and both names. The installed adapter starts its fixed sibling helper. Read the transient code from the parent's private terminal to the other operator over a private channel and enter it at the child's hidden prompt. Never record that terminal or copy a code into arguments, messages, snapshots or logs.
3. Check the direction, both identities, generation, fingerprints and transport IDs on **both** terminals. Decline on any mismatch. Each operator must type `yes` locally. The helper owns the approvals. The JSON operation `pairing/confirm` checks the resulting paired revision and returns the public readback.
4. Compare both relationship digests. If interrupted, inspect both sides and repeat with a new code and the same endpoints. A pending approval reserves the original keys and direction. Never regenerate a key to clear a conflict.

All four operations use the Manager runtime-adapter v1 envelope. The public result adds `parent`, `child`, `paired`, `digest`, `revision`, `nodeId`, `generation`, `publicFingerprint` and `realm` to the standard response. A stale revision or invalid request exits unsuccessfully without a public result. The private code stays on the controlling terminal.

## Route and verification

In a disposable network, configure each side's private IPv4 TCP listen multiaddress and the opposite side's verified `/ip4/ADDRESS/tcp/PORT/p2p/PEER_ID` bootstrap address. Keep runtime-selected routes outside Git. The transport applies its configured peer ID list to encrypted connections. Bind delivery to authenticated local Registry IPC `pair/route` with `parent` and `child`. Require the expected digest, peer identity, domain, public key, generation and pinned peer ID, and check `connected` before claiming reachability. No route or observation authorizes a release. The `pair/probe` operation signs a receipt containing a random public nonce and the pair digest for reconciliation testing. It does not authorize other records from that signer.

Run `nix build --no-link .#checks.x86_64-linux.existing-root-pair` in Registry for the isolated mailbox, production daemons, mailbox-free signed probes, partition and reconnect. Use `registry-runtime-vm` for account migration and rollback. In root, `tests/arbor-registry/lifecycle.sh` checks the two host profiles using synthetic systemd and SSH responses. Live rollout and changes to management access require separate approval.
