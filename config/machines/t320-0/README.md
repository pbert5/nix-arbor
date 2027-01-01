# T320 thin host

The original reconstruction on `agent/codex/t320-thin` from origin/main
`2a8a55451d27a9383ba39dd1022612454951519c` was preparation only. It excluded
merging, deployment, remote connections, secrets and disk operations.
Current rollouts follow the [deployment rule](../../../AGENTS.md#deploy-requested-changes-by-default)
and the preflight checks below.

The eVolver machine descriptor is the thin template. The shared server/CLI
profiles supply headless tools (including devcontainer), with host Docker.
Registry and private-overlay enrollment are not prerequisites. Historical
configuration is inspected at flake-devbox
`c9aec10d5610a86473324812737bab05510ee521`; no runtime imports use references.

The old draft `29a0746357075357204c956ea052c18b39c92e44` was absent from the
local object database, and no existing Work attachment retrieval tool was
available. This is reconstructed source, not that exact patch; byte-for-byte
and behavioral differences from that unavailable draft cannot be established.

## Retained infrastructure

System and Home Manager state versions remain `25.11`. Root and EFI use `nixos-root` and `NIXBOOT` labels; there is no installer or
partitioning configuration. ZFS retains host ID `21f0da5a`, imports `big` and
`fast`, and leaves historically faulted `small` alone. The existing safeguard
marks replicated LXD backup descendants `canmount=noauto` at service startup;
it is carried over, not executed by preparation. LVM scanning stays disabled.
The historical eno1/eno2 NetworkManager bridge is retained because Desktop
traffic passes through it. Confirm it still matches the physical wiring.

The historical override sets EFI variable writes to true, but its comment and
`docs/cluster-ops/deployment/fleet-rollout.md` explicitly describe full NVRAM
and fallback boot with false. This host uses false; operator confirmation of
fallback boot remains necessary before switching.

Tape drivers and persistent changer/dual-drive identifiers are retained in
`/etc/t320-0/tape-devices.json`, with Ash in the tape group. No LTFS package,
backup jobs, automatic tape commands or Docker-in-Docker are included.

RomM retains Podman service names, the `romm` network, MariaDB `romm` database
and `romm-user`, `/var/lib/romm` bind mounts, both existing secret env files,
`/fast/GameLibrary`, port 8095 (firewall allowance on Tailscale only), and ten scan workers. Nothing initializes
secrets, changes library ownership, or initiates a scan. A prerequisite fails
if the existing database, paths, or env files are absent, or `/fast` is not
mounted. Images use the historical tags with `pull = "never"` to prevent
an accidental application/database upgrade. The operator must verify the
existing root Podman image cache and image versions before switching.
No runtime state or image cache was inspected during preparation.

## RomM sign-in through Authentik

With identity enabled, setting `arbor.services.identity.homepageOnly = false` removes the direct RomM listener and
sets the browser origin to `https://romm.arbor.home.arpa`. The web gateway uses
Authentik before the existing RomM login. Native OIDC is enabled by default on T320. For a fresh install, explicitly set `arbor.services.identity.rommOIDC = false;` until account
ownership is verified. Keep the gateway enabled and set `arbor.services.identity.rommOIDC = true;` for
native OIDC after completing the following preparation.

1. Verify a restorable MariaDB backup and preserve the existing RomM state and
   image IDs. Confirm the cached image supports
   [OIDC with a private CA](https://docs.romm.app/5.5.0/administration/oidc/).
   Audit local accounts and existing env files for authentication overrides.
   Password login remains available to **all** existing password accounts
   during migration. Keep a tested local recovery admin.
2. Register a confidential [Authentik application](https://docs.romm.app/5.5.0/administration/oidc/authentik/)
   with slug `romm`, a group restriction, and the exact redirect
   `https://romm.arbor.home.arpa/api/oauth/openid`. Supply the OpenID, profile
   and verified email claims. Only assert verification for addresses the
   operator or provider has verified. Check for password-account email
   conflicts before inviting users. The observed [4.9.2 account lookup](https://github.com/rommapp/romm/blob/4.9.2/backend/handler/auth/base_handler.py#L437) uses email. Restrict address edits, verify each mapping and keep the recovery admin on a separate address. Do not assume a newer version has the same linking behavior.
3. Provision the public signing CA at `/var/lib/arbor-identity/ca.pem`, readable
   by the container. Create `/var/lib/romm/secrets/oidc.env` as root:root,
   mode 0600, with exactly two unquoted, nonempty `KEY=value` lines for
   `OIDC_CLIENT_ID` and `OIDC_CLIENT_SECRET`. Never put credentials in Nix or
   in the shared MariaDB env file. Restart `podman-romm.service` after rotation.
4. After switching, confirm that tailnet port 8095 is closed and HTTPS works.
   Test a permitted login, a denied account and local recovery in separate
   browser sessions. Check saved games and account ownership before widening
   access. If sign-in fails, use the recovery admin and revert to the previous
   known-good generation. Reverting to the web gateway keeps direct access closed and leaves any
   newly created database accounts in place.

### RomM migration checks

Run from a clean, reviewed checkout on R640 as Ash. Use strict root SSH.
Keep the resulting backup path private. Pause play, scans and account edits
during the checks. The database archive includes private account data.
Back up the game files and assets separately.

```sh
apps/romm/check-claims
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes root@t320-0 'bash -s -- backup' < apps/romm/migration
# Substitute the protected directory printed by backup for the placeholder.
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes root@t320-0 'bash -s -- restore-test /root/romm-before-oidc.XXXXXXXX' < apps/romm/migration
ssh -o BatchMode=yes -o StrictHostKeyChecking=yes root@t320-0 'bash -s -- verify /root/romm-before-oidc.XXXXXXXX' < apps/romm/migration
```

The claim check compares the staged client credential and both enabled local
accounts against approved Authentik UIDs, exact verified addresses and group
membership. It prints no addresses or credentials. The restore test uses a
network-isolated throwaway database in memory with the live image and checks
ownership against the pre-migration snapshot. Stop on any failure.

Keep the gateway and password login enabled. Confirm administrator recovery
in a separate session. For a reviewed revision with `rommOIDC` enabled, run
`tools/machines/deploy --check t320-0` then `tools/machines/deploy t320-0`
from R640. Check the selected app revision and reconcile web as Ash on T320
from that same committed checkout. Verify the gateway rejects unauthenticated
API requests. Test both household logins through MFA and RomM's Authentik button.
The [pinned handler](https://github.com/rommapp/romm/blob/3e629ba6998ac8badf6cadd71ae8b46c9c85b17f/backend/handler/auth/base_handler.py)
matches by email at each sign-in. With role mapping off, it preserves existing
roles and creates new users as Viewer. Repeat `verify` before any new account
or game activity. Open existing saves and favorites as their owners. Then test
a separately approved new account with a unique address and username. Confirm
Viewer access and no private data from either household account. Confirm
unverified and out-of-group identities cannot sign in. Never reuse another
account's address. To withdraw OIDC, set `rommOIDC = false` in a forward
commit and redeploy with the gateway enabled. Keep the backup protected.

## SSH and unresolved migration dependencies

The static catalog uses the historical bootstrap Tailscale address
`100.97.17.20`, without Registry or invented host fingerprints. From R640 use
`t320-0` with `/home/ash/.ssh/arbor-r640-evolver-deployer`. From Desktop use
`t320-0-desktop` with `/home/ash/.ssh/cluster-leader-ed25519`.
T320 grants Ash the operator, deployment and R640 public keys.
Private identities remain on the source machines. Use `ssh ash@t320-0`
from R640 for operator access. The T320 configuration also grants the R640
hybrid ML-DSA/Ed25519 public key to root for `tools/machines/deploy`. Apply
the configuration once through the existing local T320 switch, then follow
the [R640 root SSH check](../../../docs/ssh.md#t320-static-access) before
using batch deployment.
No verified Laptop Toodle identity or routing was found; access from it
remains blocked pending an operator-verified public key and source route.
Do not assume canoodle or an unrelated operator key identifies that laptop.

Historical `/big/GameLibrary` NFS is separate from RomM's fast library. The
pinned inventory names R640 and Desktop as clients using `.ygg` names; the
media guide uses `-ygg` aliases. Current Arbor sources contain no such mount,
but that does not prove the live clients have stopped using it. The thin
host does not recreate the old private Ygg/NFS/annex stack. **Do not switch
until the operator establishes whether that export or annex listener is still
needed.** If active, preserve the legacy configuration until a scoped follow-up
retains verified peer addresses, the private interface, exact export allowlist
and mount routing. Do not replace the allowlist with `*` or open NFS globally.

## Operator action after review and integration

From a clean checkout of the reviewed integration revision on T320, run

```sh
./tools/machines/t320-0/switch
```

The script checks the local hostname and requires a clean Git checkout.
Run as ash. It switches to the exact committed revision with sudo, then
runs `tools/arbor/apps reconcile web` as the operator. See the
[app guide](../../../apps/README.md) for image requirements and recovery.
For a remote rollout, run `tools/machines/deploy t320-0` from a clean checkout
of the reviewed revision on R640. Reconcile and verify the web apps as ash
on T320 at the same revision.
Review backups, runtime image/state availability,
NFS/annex usage, network wiring, EFI fallback, and laptop access before any
activation. A configuration evaluation does not validate those live facts.

## Preparation review

Scoped self-review only: no independent reviewer/worker was launched, as
requested. The diff retains the root flake lock and every component pin.
NixOS assertions and selected storage/container/SSH/CLI values evaluated
offline with available locked inputs. Nix syntax, formatting, Bash syntax
and whitespace checks are the bounded checks; no system build, broad test suite,
flake check, activation or live-host validation is claimed.

## T320 disk Git-annex toolkit

The tools below are available to normal T320 users after rebuilding. They do
not add sudo, a Docker group, tape helpers, or a background network listener.

| Task | Tools |
| --- | --- |
| Core and inspection | Git, Git-annex, Git LFS, `ga` shortcuts for info, status, whereis, lookupkey, find, metadata, and the built-in webapp |
| Disk and web | Local directory remotes, OpenSSH, rsync, curl, aria2 for BitTorrent, and yt-dlp |
| Cloud remotes | rclone and the rclone special-remote helper; remote credentials are never installed by this module |
| Peers | `ga peer` / `annex-peer`, Tor, the Iroh helper, dumbpipe, Magic Wormhole, and GnuPG |
| Dataset workflows | DataLad; Archivist (datalad-next) is separate and not installed globally |

Use `ga h` and `ga peer h` for shortcuts. `ga peer list` shows the
configured remote names and types without printing their addresses.
Pairing, listeners, and transfers are started only by explicit commands.
For an existing Tor peer, use a local Tor SOCKS service; `ga peer tor-client`
can start a loopback-only client if one is not already running. An incoming
onion service is a separate Tor configuration. Git-annex Browser and Control
Center remain optional tools in the separate annex lab.

Natalie can use these tools in her own clones without elevation. Direct
GameLibrary file permissions are separate from permission to change the
shared clones' Git metadata, remotes, and credentials.
