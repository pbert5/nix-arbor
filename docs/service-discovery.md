# Arbor service discovery and rollout

See [private sign-in](identity.md) for the optional HTTPS configuration. The HTTP endpoints below describe the original profile.

**Activation and tailnet administration require separate approval.** Building these
systems changes neither server nor the Tailscale console. Leave the existing
resolvers alone until both authorities pass direct tests.

## Addresses and ownership

| Name under `arbor.home.arpa` | Tailscale IPv4 | Owner and fallback |
| --- | --- | --- |
| zone apex, `home` | both below | Homepage on both hosts, HTTP port 80 |
| `r640-0` | 100.110.27.100 | [R640 dashboard](http://100.110.27.100) |
| `t320-0` | 100.97.17.20 | [T320 dashboard](http://100.97.17.20) |
| `romm` | 100.97.17.20 | [RomM](http://100.97.17.20:8095), retained Podman service |
| `depot` | 100.110.27.100 | [Warhammer Depot](http://100.110.27.100:19096), Compose |
| `munda` | 100.110.27.100 | [Munda Manager](http://100.110.27.100:19097), Compose |
| direct only | 100.110.27.100 | [Warhammer launcher](http://100.110.27.100:19095), separate project endpoint |

R640's live Tailscale Self address and T320's online peer matched the historical
inventory. Ignore stale similarly named R640 nodes. Confirm `tailscale ip -4`
locally on each server before switching. A change requires updating both copies
of the inventory and the console after revalidation. R640's existing
`/mypool/code/warhammer` checkout at `5c09bbc5ccb2dc9c53cbbf29069c4059d569536e`
and published endpoints confirmed all three Warhammer assignments.

[The inventory](../config/services/inventory.nix) feeds a validated immutable
[snapshot](../config/services/snapshot.nix). No runtime Registry, live lookup,
application credential or Docker socket is needed for discovery. Both servers
load the full authoritative zone from the Nix store with a 60-second TTL.
CoreDNS refuses other zones. Fixed IPv4 listeners and restart retries tolerate
late address assignment. The hosts retain DNS acceptance off. Homepage uses
direct IP health checks and fallback links. Status dots describe reachability
from the dashboard host, not a client's permissions or a successful login.
The two apex A records provide choices without health-based failover. Use a
surviving IP if a browser sticks to the failed host.

The Gaming card reads [RomM statistics](https://gethomepage.dev/widgets/services/romm/)
from the direct Tailscale endpoint. The installed API permits anonymous stats.
Before upgrading to RomM 5.5 or later, plan for authenticated widget access.

Each [CrowdSec widget](https://gethomepage.dev/widgets/services/crowdsec/)
shows the named dashboard host’s own alerts over 24 hours and active bans.
The two dashboards can show different counts. The loopback-only
`arbor-homepage-crowdsec-widget.service` uses the existing machine credential
through systemd and returns arrays of nulls so Homepage can count entries
without receiving addresses, alert details or the CrowdSec token.

Each Nginx serves only its own applications. Unrecognized names return 404.
The private HTTP endpoint carries traffic through Tailscale, but browsers
still treat it as an insecure origin. Secure cookies, passkeys, service workers
and some clipboard APIs may fail. Port 443 stays reserved and closed. A later
trusted HTTPS rollout needs a domain you control, validated certificates,
matching origins and a separate listener and access review. No private CA or
client certificate installation is required now.

The NixOS module exposes separate `arbor.services.{dns,proxy,homepage,firewall}.enable`
switches via [participant.nix](../config/services/participant.nix). Homepage
includes its own Nginx virtual host, even with application proxying disabled.
Its backend binds loopback port 3080 only. The initial network view permits
Tailscale, preserves SSH, Mosh and existing LAN policy, and adds no Yggdrasil
or internet listeners. A dedicated nftables table filters incoming traffic to
local Tailscale and loopback service ports **before container DNAT**. It leaves
the independent LAN relay's address alone. Keep the current NixOS iptables
firewall backend and its start hook. A backend change requires porting that hook.
The snapshot accepts future `lan` and `privateYgg` memberships. Separate address
maps, AAAA handling for IPv6, network listeners, source policies and tests are
required before enabling those views. There is no public view.

RomM retains its database, existing images, mounts, secrets and Podman network.
It publishes only to loopback. A separate systemd FreeBind TCP socket on
100.97.17.20:8095 relays bytes to loopback without DNS or Nginx. This preserves
the authorized IPv4 endpoint while allowing standalone startup before Tailscale
and preventing a wildcard Podman publication. Direct connections now reach
RomM with a local forwarding source. Never authorize them as trusted users
based on source address. The HTTP proxy sets the real client headers and uses
`ROMM_BASE_URL=http://romm.arbor.home.arpa`. The standalone module keeps
fallback defaults. No application or data extraction is included.

## Register an independent application

1. Run `tools/arbor/services ports`. Inspect `ss -lntup` and the owner's
   published container ports on the intended host. Choose one unused stable
   port. Disabled entries retain their reservations across the cluster.
2. Add one entry to `services` in the inventory. Reuse `project` for sibling
   endpoints. For example, after verifying the example port is free:

   ```nix
   example = {
     enable = true;
     project = "independent";
     host = "t320-0";
     port = 18123;
     networks = [ "tailscale" ];
     direct = true;
     upstream = "127.0.0.1";
     healthPath = "/health";
     dns.enable = true;
     proxy = {
       enable = true;
       websockets = true;
       uploadMiB = 256;
       timeoutSeconds = 300;
     };
     homepage = {
       enable = true;
       name = "Example";
       group = "Tools";
       icon = "mdi-wrench";
       description = "Independent project";
     };
   };
   ```

3. Deploy the project independently with standalone defaults. Publish loopback
   for local proxying and the intended Tailscale IP for a direct link. A
   `direct` declaration only authorizes the port. Arbor does not publish it for
   an external project. Avoid wildcard container publications. Keep health
   endpoints read-only and free of credentials. Register the canonical URL
   with the project's own origin policy before enabling writes.
4. Optionally copy `/etc/arbor/services/example.env` or consume
   `/etc/arbor/services/inventory.json`. A direct-only entry has a blank
   `ARBOR_SERVICE_FQDN`. A shell launcher can read an optional copy once:

   ```sh
   if test -r ./arbor.env; then . ./arbor.env; fi
   export APP_PORT="${APP_PORT:-${ARBOR_SERVICE_PORT:-18123}}"
   exec ./my-app
   ```

   A deployment may keep the file absent. No Nix or Arbor call belongs on
   the application's startup path. Never put credentials in the inventory.
5. Validate, review and rebuild both participants to distribute DNS and
   Homepage changes. Application updates and restarts remain with the owner.

## Operator commands and release gates

From this checkout, use `tools/arbor/services` or `tools/arbor/arbor services`.
The commands use the checked-out revision and locked inputs. Compare its
snapshot to the running system before diagnosing differences.

```sh
tools/arbor/services list
tools/arbor/services ports
tools/arbor/services resolve romm
tools/arbor/services check
tools/arbor/services status
nix eval --json .#lib.serviceInventory
nix build --no-link --print-out-paths .#checks.x86_64-linux.arbor-services
tests/services/firewall.sh
nix build --no-link --print-out-paths .#nixosConfigurations.r640-0.config.system.build.toplevel .#nixosConfigurations.t320-0.config.system.build.toplevel
nix flake check
```

The sandbox runs real CoreDNS, Nginx and Homepage with loopback listeners
and fixture application servers. The separate Linux network-namespace check
needs user namespaces, `ip`, `nsenter`, Nix and curl. It checks a routed
Tailscale destination versus an independent LAN endpoint and device rename.
Live Docker rules, Tailscale grants and physical clients need the checks below.

**Before activation**, record existing console settings and client DNS results.
Verify the authorized audience for **TCP 80 on each host is allowed every
proxied application there**. A Tailscale grant for port 80 covers every
hostname on that address. If audiences differ, keep port 80 closed until the
policy or application authentication is resolved. Check existing broad rules
as well. Restrict TCP and UDP 53 to intended DNS clients, preserve authorized
direct ports and administrative access, and verify server-to-server health
probe permissions. No tailnet policy edits are automated.

Keep Depot's normal Tailscale endpoint on loopback port 19096 and the
independent LAN relay on its existing private address. The relay's switch
controls LAN access. Never point a LAN proxy at Depot's loopback or main web
listener. The existing control allowlist recognizes the direct IP, and a
read-only `GET /api/depot-lan-access` returned 200 there and 404 with the new
Host. Use the direct link for control. To support the DNS name for control,
the independent project owner must separately approve and append exactly
`http://depot.arbor.home.arpa` to `DEPOT_LAN_CONTROL_ORIGINS`, retaining
all existing entries, and recreate the relay using the existing Compose
project, overlays and volumes. Verify matching Host and Origin and rejection
of unrelated origins. Never rewrite Origin, use a wildcard, or bypass the
relay. Revert that independent change by restoring the prior list and
recreating the same relay. Preserve the original switch state.

## Staged rollout after approval

Use the same reviewed commit in clean primary checkouts on both hosts.
Confirm out-of-band recovery, backups, existing SSH sessions and the
[T320 migration prerequisites](../config/machines/t320-0/README.md), including
storage, EFI fallback, NFS/annex consumers, image cache and secrets. Confirm
the new listener addresses and ports are available. Record the old profile on
**each host** and keep its generation until acceptance:

```sh
hostname -s
tailscale ip -4
git rev-parse HEAD
git status --short
readlink -f /nix/var/nix/profiles/system
sudo nix-env --profile /nix/var/nix/profiles/system --list-generations
sudo ss -lntup
```

1. On R640 in `/home/ash/documents/nix-arbor`, set `rev=$(git rev-parse HEAD)`
   after verifying the SHA. Run `./tools/machines/r640-0/switch --expected-head "$rev" --dry-run`,
   then `./tools/machines/r640-0/switch --expected-head "$rev"`.
2. Keep the prior SSH session open. Confirm a new SSH session, check
   `systemctl is-active coredns nginx homepage-dashboard firewall`,
   `sudo ss -lntup`, and `curl -f http://100.110.27.100/`.
   Test `curl -f --resolve depot.arbor.home.arpa:80:100.110.27.100 http://depot.arbor.home.arpa/`
   and the corresponding Munda URL. Ensure ordinary LAN traffic cannot
   reach the new DNS/HTTP listeners, including traffic routed to the tail IP.
   Confirm the relay matches its original state. Stop on any discrepancy.
3. On T320 from its verified clean checkout run `./tools/machines/t320-0/switch`.
   Expect a RomM container restart. Confirm SSH, the same four units, and
   `systemctl is-active podman-romm podman-romm-db romm-direct.socket`.
   Test `curl -f http://100.97.17.20:8095/api/heartbeat` and
   `curl -f --resolve romm.arbor.home.arpa:80:100.97.17.20 http://romm.arbor.home.arpa/api/heartbeat`.
   Confirm the direct socket works after restart and no wildcard publication remains.
4. From an authorized Tailscale client run `tools/arbor/services dns-test`
   for **both full zones over TCP and UDP** and `tools/arbor/services status`.
   Confirm both dashboards via IP, the fallback cards, unknown Host 404,
   unrelated DNS query refusal, existing internet DNS, and the original LAN
   resolver. Test unauthorized peers, LAN and Yggdrasil separately.
   Only then proceed to the console.

## Tailscale console, manual only

1. Open [DNS in the admin console](https://login.tailscale.com/admin/dns).
   Record MagicDNS, global Google resolvers, search domains and the global
   **Override DNS servers** setting. The inspected R640 client had DNS
   acceptance off and reported MagicDNS disabled. Verify actual console state
   before any change. Preserve it and keep global override **off**. Stop and
   reconcile any unexpected global settings with the administrator.
2. Under **Nameservers**, select **Add nameserver → Custom**. Enter
   **100.110.27.100**. Enable **Restrict to domain** and enter
   **arbor.home.arpa** with no wildcard, scheme or trailing slash.
   If exit-node clients must use this zone, enable **Use with exit node**.
   Save only once the restriction is visible.
3. Repeat with **100.97.17.20**, identical restriction and exit-node choice.
   Confirm both are restricted to that one domain. Add no global resolver,
   search suffix, MagicDNS change or override. See the
   [Tailscale DNS reference](https://tailscale.com/docs/reference/dns-in-tailscale).
4. Client devices need **Use Tailscale DNS settings** enabled. Linux clients
   can use `tailscale set --accept-dns=true` with the appropriate privileges.
   Keep both Arbor servers on `--accept-dns=false`. For clients that must
   decline DNS, use direct IP links or an administrator-managed conditional
   resolver. Exit nodes normally supply their own resolver. Test with the exit
   node enabled and disabled. If restricted resolution fails, verify the
   per-resolver exit-node setting and reachability before changing anything else.

On unmanaged Windows, compare the same local LAN, internet and existing
MagicDNS names before and after. Use the OS resolver without an explicit
server for the split-DNS test:

```powershell
Resolve-DnsName arbor.home.arpa
Resolve-DnsName home.arbor.home.arpa
Resolve-DnsName romm.arbor.home.arpa
Resolve-DnsName depot.arbor.home.arpa
Resolve-DnsName munda.arbor.home.arpa
Resolve-DnsName www.google.com
```

Open both dashboard names over explicit HTTP in a browser or on a phone.
Exercise login, credentialed API calls, a permitted download and WebSocket
connections in RomM. Check Depot and Munda origin-sensitive actions. With
separate authorization for disruption, test the relay switch both ways and
restore its original state. Stop one CoreDNS at a time with
`sudo systemctl stop coredns`, wait past the TTL, repeat lookups from the
client, and immediately restore it with `sudo systemctl start coredns` before
testing the other. Verify the surviving dashboard IP and other host's apps
during an approved single-host outage. Use direct links with DNS disabled.
An offline application's own URL cannot fail over to another machine.

## Rollback

If console changes were made, remove only the two new restricted entries
before withdrawing the last authority. Verify prior DNS settings and wait
past the TTL. Keep recovery access open. Roll back changed hosts individually
in reverse order, using each recorded generation number in place of `N`:

```sh
sudo nix-env --profile /nix/var/nix/profiles/system --switch-generation N
sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch
readlink -f /run/current-system
systemctl --failed
sudo ss -lntup
```

Verify the recorded system path, new SSH access, network bootstrap, original
direct applications and relay state. Confirm `inet arbor_services` is absent
when reverting to a generation without the guard. If it remains, inspect it
and remove only that obsolete table with `sudo nft destroy table inet arbor_services`
using the nftables package. Never flush the ruleset. Restore any independently
changed project origins separately. Do not delete, migrate or recreate data
volumes as part of rollback.
