# Depot LAN web protection

On r640-0 the existing Depot relay still owns the only LAN publication and
the saved Settings switch. With the overlay enabled, the relay sends a TCP4
PROXY header to nginx over a private Unix socket.
Only the relay and its inspection container mount the socket volume.
nginx forwards to the LAN-only web listener on port 81. It denies the switch
API and replaces client-supplied forwarding headers. No new host ports,
Tailscale changes, TLS termination or public access are involved.

The first rollout runs ModSecurity with the packaged OWASP Core Rule Set in
detection mode. nginx records requests exceeding 30 requests per second per
client with a burst allowance of 100 in dry-run mode. Neither detection
triggers bans. Normal nginx limits still apply, including a 16 MiB request
body ceiling. HTTP upgrade requests are inspected. Subsequent WebSocket
frames are outside the scope of these HTTP checks.

CrowdSec reads combined access records from the tagged Docker journal on
r640-0. The access format omits query strings and referrers. Treat the journal
as sensitive because diagnostics may contain request data. WAF findings and
rate warnings are separate from CrowdSec alerts. Verify source addresses on
the real network before considering enforcement, especially with NAT.

## Test without a deployment

Build both artifacts from the same Nix Arbor revision. The smoke test requires
a local node:24-bookworm-slim image, Docker Compose and the updated Warhammer
relay. It uses an internal network, a disposable switch state and a test origin.

```sh
image=$(nix build --no-link --print-out-paths .#depot-protection)
overlay=$(nix build --no-link --print-out-paths .#depot-protection-compose)
docker load -i "$image"
tests/web-protection/smoke.sh /mypool/code/warhammer/integration/depot-lan/server.mjs "$overlay"
```

## Coordinated rollout

Follow the [default deployment rule](../AGENTS.md#deploy-requested-changes-by-default)
and coordinate the LAN interruption with the relay operator.

1. Activate the matching Arbor configuration on r640-0. Verify CrowdSec setup,
   nginx collection availability and the generated overlay at
   `/etc/arbor/services/depot-protection.yaml`. Load the image as above.
2. In the Warhammer checkout confirm the relay supports
   `DEPOT_LAN_INSPECTION_SOCKET`. Record the old image IDs, overlay, current
   switch setting and existing published addresses. Keep the exact control
   origins, state volumes and HTTPS configuration. Schedule a short LAN
   interruption.
3. Install a copy of the generated overlay at
   `runtime/live/depot-protection.yaml` in that checkout. Run
   `./tools/live-depot.sh config --quiet`, then
   `./tools/live-depot.sh up -d --build --no-deps --wait depot-lan depot-protection`.
   Recreate both together whenever replacing the relay. The overlay pins the
   local image by its Nix-generated tag. Refresh the copy and image together.
4. Verify the existing switch state and normal Tailscale access. With LAN
   access enabled by the operator, check a normal page from a second device,
   the 404 on the switch API, and the device address in
   `journalctl CONTAINER_TAG=arbor-depot-protection PRIORITY=6 -o cat`.
   Check `sudo cscli metrics` for parsed events and unexpected whitelisting.
   Inspect `./tools/live-depot.sh logs depot-protection` for WAF diagnostics.
   With LAN access disabled, confirm that the app is unreachable and active
   connections close. Restore the original setting.
5. To roll back, stop and remove only the inspection container while the
   overlay is present. Move the overlay aside, restore the previous relay
   image and recreate only depot-lan without rebuilding. Verify the saved
   switch state, reachability and control restrictions again. Never remove
   state volumes or redirect LAN traffic to the main or HTTPS listener.

Reuse `config/services/web-protection.nix` for another HTTP service by
providing its own trusted relay, listener, origin and tagged log acquisition.
Keep enforcement disabled until legitimate traffic has been evaluated.
