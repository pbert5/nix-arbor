# Homelable

Open [Workspaces → Monitoring](https://arbor.home.arpa/#monitoring), then
[Homelable](https://homelable.arbor.home.arpa/). The full editor runs on R640.
The `arbor-homelable` grant is for trusted operators who can change shared
inventory, see private service names and run scans from the host network.
Sign-in uses the Arbor gateway and native OIDC with MFA and verified email.
Grafana has a separate grant. A map link never signs anyone into a service.

## The managed canvas

**Arbor · Container networks** uses blue for R640 and violet for T320.
Each container appears once. Solid lines mark its first network in alphabetical
order and dashed lines show additional memberships. Open a card for details.
Green means running, orange means another engine state, and gray marks a stale
sample. Read the State property for the exact value. This is container state,
independent of the editor's online probe counters. Network addresses stay in
properties because separate bridges often reuse the same IP. Click a service
name to open its private HTTPS address. Only known ingress routes in
[links.nix](links.nix) become links. Edit that file when a service changes name.

Node Exporter transports a local sample every minute from Docker on both hosts
and system Podman on T320. After three minutes, stale data keeps its last
topology. The R640 timer reconciles changes every minute. Reload the canvas
to pick up changes. No engine API, environment, volume or arbitrary label is
shared with Homelable.

Keep freeform layouts in other designs. Added cards, notes and manual moves on
the managed canvas survive refreshes. Arbor owns network membership, state
and generated addresses. Removed containers leave the canvas unless edited.
Homelable retains inventory history separately. Arbor wraps the single backend
worker to reject a stale automated save if an editor wrote since the snapshot.
The native editor can still submit an older view. Pause `arbor-homelable-map.timer` and
wait for the matching service to finish before major edits. Back up both
`/var/lib/arbor-homelable` and `/var/lib/arbor-homelable-map` together with
the normal protected identity backup. Keep the SQLite database, uploads,
runtime secrets and writer state private. A missing design or lost state
with a matching name requires manual review.

## Rollout

Both [4.0.0](https://github.com/Pouzor/homelable/releases/tag/v4.0.0)
images and the two inventory units are selected through the NixOS release.
The existing nginx, Homepage, Grafana and Authentik web bundles still use
[Arbor releases](../README.md). The app binds only on loopback. The backend
runs without capabilities as UID 65532 and uses the host network to reach
the private issuer. No Docker socket is mounted.

The R640 switch starts `arbor-homelable-tls.service`. If the installed
Arbor certificate already covers `homelable.arbor.home.arpa`, the service
enables Homelable HTTPS. Otherwise it prepares an offline signing request
under `/var/lib/arbor-identity/homelable-enrollment`. The host switch and
other HTTPS sites continue while Homelable waits for enrollment.

Use the [offline signer](../../docs/identity-recovery.md#renew-leaf-certificates)
with the generated files. Retain all installed names and add Homelable. Stage
the signed leaf as root-owned `signed.pem`, mode 0600, in the enrollment
directory. The timer checks for it every five minutes. Run
`sudo systemctl start arbor-homelable-tls.service` to apply it immediately.

Run the normal guarded switches from the same clean commit on each host,
`tools/r640/switch` and `tools/machines/t320-0/switch`. Verify
`tools/arbor/apps status web` on both. On R640 run `apps/authentik/group-notes`
and verify **Directory → Groups → arbor-homelable**. Check the two timer logs
with `journalctl -u arbor-container-inventory -u arbor-homelable-map` and
query `arbor_container_count` in Prometheus. Compare each engine's count and
RomM's network with its local inventory. Test anonymous, ungranted and actual
akadmin sign-in, service URLs, a manual edit, and a subsequent refresh.
For local checks run `python3 -B apps/homelable/test_map.py` and
`nix build --no-link .#checks.x86_64-linux.arbor-identity`.
