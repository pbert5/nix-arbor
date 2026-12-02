# On-node Arbor Manager

Import `nixosModules.arborNodeAdmin` and enable `services.arbor-node-admin.enable` in the node configuration. With a Manager revision that implements profile version 1, this installs `arbor-manager` and a root-owned public profile in `/etc/arbor-manager/node-admin.json`. Run `arbor-manager tui` in a terminal on that machine. The home screen shows the local node and its configured services. Press `:` to search for an action. `arbor-manager tui --demo` opens the fictional snapshot viewer.

For a Registry or Network Manager operator socket, set `services.arbor-node-admin.services.registry` or `.network` to an attribute set containing the absolute `socket` under `/run` and the expected numeric `peerUid`. Configure operator grants and Unix permissions on the serving component. The console checks the actual socket peer before use.

## Dedicated local OpenBao

`standaloneOpenBao.enable` starts a dedicated server with its own state at `/var/lib/arbor-node-openbao`. Set `standaloneOpenBao.uid` to a dedicated static service UID. Grant appropriate local operators membership in `arbor-node-openbao` to let them connect to the Unix socket. Each operator also needs a scoped Bao credential. The initial server is uninitialized. Commissioning, unsealing, custody and initial-root retirement are private operator procedures.

After commissioning, a trusted custody operator supplies these two root-owned, regular mode-0600 files under the mode-0700 directory `/var/lib/arbor-node-custody`.

- `observer.token` holds a separate runtime credential scoped to read `sys/storage/raft/configuration`.
- `retirement.json` records the commissioned `nodeId` and actual `clusterId`, with `initialRootRetired` and `exclusiveLocalStorage` both true. The custody operator verifies retirement and exclusive local backing before recording these facts.

The authority observer checks the dedicated service's process, UID, network namespace, loopback-only interfaces, local state directory, live health and single voting leader. Its short-lived public observation in `/run/arbor-node-admin/authority.json` binds the cluster to the current process. Without fresh evidence, credential-bearing terminal operations stay unavailable.

## Local consumer delivery

Configure a public `services.arbor-node-admin.bindings.<id>` with `consumer`, `mount`, the logical KV v2 `path` and `field`. Use `providerReceipt` and `consumerReceipt` for the corresponding local evidence files. Set `consumerUid` to the UID that owns the application's receipt. The provider's `receiptGroup` option grants selected local operators read access to the public retrieval evidence at `/run/arbor-provider-receipts/<id>/receipt.json`. The application must use its version-bound credential and publish its own evidence after successfully authenticating. A missing receipt appears as unknown.

The disposable `node-admin-consumer-vm` check uses a local test service, a separate verifier, private generated tokens and an unprivileged terminal operator. It checks the three independent observations, including restoration of an earlier value under a new version. Run it with the matching immutable Manager and Registry revisions selected as flake inputs.
