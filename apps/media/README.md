# Arbor media on T320

The T320 NixOS switch runs `arbor-media-bootstrap.service` on boot and
activation, including a switch to the same revision. It uses the Git-pinned
Compose project, creates missing state, initializes each app and verifies the
isolated processes and their actual proxy sockets. Keep R640's Authentik
providers and T320's expanded certificate in place first.

From a clean, committed Arbor checkout on R640 run the standard deployment.
The controller verifies the active media revision is an ancestor before
authorizing the exact transition. Reconcile the separately selected web
release as ash on T320 from that same revision. A local
`tools/machines/t320-0/switch` runs this reconciliation automatically.

```sh
tools/machines/deploy --check t320-0
tools/machines/deploy t320-0
# On T320 in the matching committed checkout
tools/arbor/apps reconcile web
tools/arbor/apps status web
```

On T320 use `sudo systemctl restart arbor-media-bootstrap` for repair.
Check `systemctl status arbor-media-bootstrap` and
`journalctl -u arbor-media-bootstrap` for the failed phase. Never wipe a
database or rotate an existing account in order to retry a failed switch.

The standalone media release commands also run from R640. Use a host
switch for bootstrap, session issuer, proxy and socket changes.

```sh
apps/media/arbor-app build
apps/media/arbor-app status
apps/media/arbor-app deploy
apps/media/arbor-app verify
```

Build renders the working tree locally. Deploy archives a clean Git commit,
checks ancestry against the pending or current release, locks the dedicated
project, checks both ZFS mounts and caches the exact linux/amd64 manifests
in [images.json](images.json). The host pulls images. App processes have
no network beyond their own loopback by default, including Plex, Jellyfin
and metadata tools. Offline errors from update checks are expected.

A clean first deployment generates the protected Recyclarr API key and
password and initializes the local app accounts. Restore those credentials
alongside existing application state. Existing credentials and databases
remain in place. A collision with an unmanaged account requires review.
The release host builds the [pinned TRaSH definitions](recyclarr-guides.nix)
and stages them read-only with [offline settings](recyclarr-offline.yml).
Recyclarr starts without fetching updates or contacting the managers.

A release is selected under /var/lib/arbor-media/current only after the
image, process, networking and HTTP checks succeed. A failed upgrade may
leave running containers changed. Inspect status, commit a forward fix or
revert, and deploy again. Never remove persistent data to retry an upgrade.
The boot unit waits for Docker and ZFS and checks both pools. Bind mounts refuse to create missing sources.

## Where to put your files

On T320, sign in as `ash` and open `/big/arbor-media/drop/` directly.
From another computer, bookmark **[Media drop on T320](sftp://ash@t320-0/big/arbor-media/drop/)** in
your file manager with the operator SSH account. Open a subfolder and copy
files into it. You can also browse from [the Homepage guide](https://arbor.home.arpa/#media-storage).
The index itself is read-only. Web sign-in grants no SSH access.

| Drop subfolder | Automatic placement |
| --- | --- |
| `inbox` | Loose `Show.Name.S01E02.mkv` goes into `tv/Show Name/Season 01/`. Other loose videos go into `movies/<filename stem>/`. |
| `movies` | One folder per loose title. Use `Title (Year).mkv` or copy a whole title folder. |
| `tv` | Use `S01E02` in loose filenames or copy a `Show/Season 01/` tree. Unmatched loose episodes wait for review. |
| `music`, `books`, `audiobooks`, `podcasts` | Keep artist/album, author/title or show folders together. Loose files get their own folder. |
| `roms/<platform>` | Choose an existing platform such as `gba`, `nes` or `psx`. Scan the platform in RomM after import. Loose games wait for a platform. |
| `private` | Whisparr videos only. This separate inbox is outside the household tree. The operator can upload without browsing the finished private library. |

Each minute, Arbor moves eligible files unchanged for at least 90 seconds
with no writer still attached. Keep the original until you verify the
result. For interrupted or multi-part transfers, use a hidden or `.partial`
folder and rename it when complete. Unsupported, empty, linked, still-writing
or conflicting files stay put. Rename or relocate a conflict to retry.
Subfolders are preserved. Empty source directories may remain. No existing
file is overwritten. A move between libraries is never inferred.

- Household shortcuts point to `/big/arbor-media/public/imports/<category>`.
  The library lives under `/big/arbor-media/public/library/<category>` on
  the mirrored pool. Jellyfin gets a local refresh after each successful
  household batch. Refresh other players and readers if needed. This works
  offline using folder names and filenames. It does not enroll new titles
  in Radarr, Sonarr, Lidarr or Whisparr or fetch internet metadata.
- The private receiver watches `/big/arbor-media/drop/private` and
  `/big/arbor-media/private/imports`. It moves supported videos into
  `/big/arbor-media/private/library` under its own access controls.
- The ROM shortcut points to `/fast/GameLibrary/incoming/manual`. Games
  move to `/fast/GameLibrary/roms/<platform>` on the striped fast pool.
  No Git-annex add or commit runs. Keep independent backups.
  `/big/GameLibrary` is a separate archive.

For terminal transfers the [optional helper](import) accepts
`apps/media/import stage inbox FILE` or
`apps/media/import publish movies FOLDER` from the Arbor checkout.
Publishing skips the inbox and its automatic refresh. The private helper
uses root SSH to receive as UID 34761. The file manager needs only ash.

Set `autoImport = false` in [settings.nix](settings.nix) and switch T320 to
pause all three timers without changing either VPN switch. For troubleshooting
check `systemctl list-timers 'arbor-media-import-*'` and
`journalctl -u 'arbor-media-import-*' -u arbor-media-refresh.service`.
The app-only release updates inbox permissions. Timer changes require a
T320 host switch.

## Add a disk or change placement

The destination path selects the pool. There is no cross-host spillover.
On the intended host check `lsblk -o NAME,SIZE,MODEL,SERIAL,FSTYPE,UUID,MOUNTPOINTS`,
`findmnt` and `df -h`. Check `zpool status` for ZFS layouts. Verify backups
before any changes. Use stable by-id and UUID references in the machine's
storage module. For an additional independent disk, choose a new mountpoint,
guard against missing or unexpected devices, build and switch, verify the
mounted source and available space, and test a small copy. Expanding a ZFS
pool requires its own redundancy and recovery plan. To relocate an active tree,
coordinate the host mounts, settings, Compose paths, release checks, import
helper and app library roots. Pause writers, copy with ACLs, verify contents
and playback, then retire old copies only after review.

R640's ST1200MM0088 (W401V77Y) already has ext4. Its optional local
collection is independent of T320. Inspect privately on R640 first.
Confirm the UUID is `31b7a73f-7a2a-4d50-87ad-ef7455035e70`, the filesystem
is clean and the device is unmounted. Stop on any discrepancy or error.

```sh
disk=/dev/disk/by-id/wwn-0x5000c500a17f241f-part1
sudo dumpe2fs -h "$disk"
review=$(sudo mktemp -d /run/arbor-review.XXXXXXXX)
sudo mkdir "$review/disk"
sudo mount -t ext4 -o ro,noload,nodev,nosuid,noexec "$disk" "$review/disk"
sudo ls -la "$review/disk"
# Check existing files and backups before accepting this disk.
sudo umount "$review/disk"
sudo rmdir "$review/disk" "$review"
```

After deploying [collections.nix](../../config/machines/r640-0/collections.nix)
and approving the contents, run `sudo systemctl start arbor-collections.service`.
Check `findmnt -M /srv/arbor-collections/st1200`. This creates new directories
under `/srv/arbor-collections/st1200/arbor-media/{imports,library}/<category>`.
Use the helper on R640 to copy selected titles to T320. The disk stays local.
To mount at boot after testing, set `startAtBoot = true` in that module,
commit and switch again. Never format this partition as part of the setup.

## What Git rebuilds

[compose.nix](compose.nix) defines every image, process, device, volume and
network. [settings.nix](settings.nix) selects networking. [ports.nix](ports.nix)
and [grants.nix](grants.nix) define the browser endpoints and group assignments.
The release creates these new paths without importing any existing game
or Jellyfin directories.

| Storage | Purpose |
| --- | --- |
| /big/arbor-media/public | Household library and downloads, mounted together as /data in the managers |
| /big/arbor-media/private | Separate Whisparr library and downloads, UID/GID 34761 |
| /fast/arbor-media | Per-application databases, settings and caches |
| /var/lib/arbor-media | Release records and protected Recyclarr credentials |
| /var/lib/arbor-media-identity | Generated native credentials and session ownership records |

T320 is the initial store. Leave `r640Library = false` until a dedicated
R640 household media filesystem is provisioned and mounted on T320 at
`/mnt/arbor-r640-media`. Verify its source and permissions with `findmnt`
before enabling it in settings.nix. Deploy checks that it is a mount point.
Plex, Jellyfin, Audiobookshelf, Kavita, Sonarr, Radarr, Lidarr, Bazarr and
Tdarr then see it at `/data/r640`. Those services require redeployment
after the filesystem is mounted on reboot. No private or queue container
receives this mount.

The two qBittorrent instances see different host directories at
/data/downloads. SABnzbd also uses the household download directory.
[queue-init.sh](queue-init.sh) converts image defaults to persistent paths
and adds the precise SABnzbd hostname. [kometa.yml](kometa.yml) seeds the
scheduler only on a fresh install. No indexers, media acquisitions,
Plex claims, library scans or provider tokens are configured by this release.
Capture portable web UI changes before switching. Back up mutable state before upgrades.

## Back up and restore preferences with Git

[preferences.json](bootstrap/preferences.json) contains the portable settings
Arbor owns. A T320 switch applies these after first-run setup and reads them
back before accepting the release. A switch also restores managed preferences
changed through a web UI. Capture changes you want to keep **before switching**.
Avoid concurrent UI edits during a capture or switch. Several native APIs
require replacing an entire settings document after a fresh read.

Run from the repository root on R640 with the normal SSH access to T320.

```sh
apps/media/arbor-app config-diff
apps/media/arbor-app config-capture
git diff -- apps/media/bootstrap/preferences.json
git add apps/media/bootstrap/preferences.json
git commit -m 'Save reviewed media preferences'
```

`config-diff` compares the checkout with T320. It exits 0 for a match and
1 for differences. Check stderr for SSH, health or validation failures.
`config-export` writes only validated JSON to stdout. `config-capture`
replaces the tracked file atomically, refusing staged or unstaged changes
to that file. It never stages, commits, pushes or deploys. Both sides
check exact keys and a closed set of types, values and ranges. Unknown
formats fail without dumping native responses. The release lock prevents
reading a partially applied switch. The server must already have a release
with the capture tool installed.

To change defaults, edit the file directly or commit a reviewed capture.
To restore an earlier configuration, start with a clean file, use
`git restore --source=<known-good-commit> -- apps/media/bootstrap/preferences.json`
and commit the change on the current branch. Use the guarded T320 deployment
above, then run `apps/media/arbor-app config-diff`. A new commit preserves
the release ancestry check. On the same release, restarting the bootstrap
unit reapplies the selected copy. Failed verification may leave some settings
applied. Correct the cause and retry without deleting application data.

| Services | Managed preferences |
| --- | --- |
| Sonarr, Radarr, Lidarr, Whisparr, Prowlarr | UI, naming and media handling where supported |
| Jellyfin, Audiobookshelf, Kavita, Seerr | Library presentation, playback and request visibility |
| Both qBittorrent queues, SABnzbd, Bazarr | Confirmation prompts, display and pagination |
| Plex, Tautulli, Tdarr, Kometa | Transcoding, dashboard, log limits and run order |
| Recyclarr | Direct Git sources in [recyclarr-offline.yml](recyclarr-offline.yml) and [recyclarr-guides.nix](recyclarr-guides.nix) |

Recyclarr's offline provider is mounted from Git unless a local override
exists. Its database, instance connections and sync schedules stay out of
the JSON. File edits can restart individual services. Keep Kometa's four
run steps and avoid YAML anchors and aliases when changing their order. Capture and
native preference restore use the current fully isolated deployment.
If either VPN mode is enabled, export refuses and bootstrap skips preference
reconciliation until shared-network authentication is implemented.

This is a selective configuration backup. Add new fields to the corresponding
`bootstrap/*_settings.py` schema and tests before including them. Never add
unrestricted text, keys, identities, provider URLs, indexers or job queues.
Neither the JSON nor the web tools change VPN settings, Plex claims or SSO.
Use the encrypted backup below for everything else, including app databases,
watch history, provider credentials and configuration outside the schema.

## Encrypted state backup

For a consistent encrypted backup of an already verified release, install
age locally and run `apps/media/backup-state RECIPIENTS /secure/path/media.age`
with a trusted age recipients file. This briefly stops the project, streams
the app state over SSH, and restarts it with the same network dependencies.
Run verify afterwards. Keep the library, VPN profiles and identity backups
separate. The archive excludes transcode scratch space. Never commit secrets
or decrypted archives.

To recover on clean replacement storage, decrypt with age into a protected
staging directory, inspect the saved media-revision file, then restore fast/arbor-media
alongside var/lib/arbor-media/recyclarr-secrets and var/lib/arbor-media-identity as root with numeric ownership preserved.
Restore the two library trees separately. Check out the recorded commit or
a reviewed successor with both network switches off. Deploy and verify before
restoring access. A fresh install without the archive starts with empty
databases and does not recover accounts, tokens, watch history or UI edits.

## Private HTTPS and sign-in

[Access](access.nix) is enabled for the expanded Arbor CA certificate.
For a new site without these names, set access to false in Git and install
the T320 module first. Run `sudo arbor-media-certificate` there to
stage a request under /var/lib/arbor-identity/media-enrollment. Follow the
[offline signer procedure](../../docs/identity-recovery.md#renew-leaf-certificates)
using this directory, preserving the current names and adding exactly the
labels from ports.nix under arbor.home.arpa. Return signed.pem as root mode
0600 to that same directory and rerun `sudo arbor-media-certificate`.
The command verifies the existing CA, key, expanded names and expiration.
The normal renewal timer still requires unchanged names.

Run `ssh -o BatchMode=yes -o StrictHostKeyChecking=yes root@t320-0 'cd /var/lib/arbor-media/current && bash -s' < apps/media/test-sockets`
to test actual backend responses with their routed Host headers. A Plex
401 requires native sign-in. Enable access in Git and apply the normal
guarded R640 and T320 switches from the same revision, R640 first.
The [Homepage](https://arbor.home.arpa/) and Authentik link to each
https://NAME.arbor.home.arpa gateway. Provisioning gives the existing
built-in `akadmin` account every application group. Other users need explicit
grants, including `arbor-homepage` for the dashboard. Sign out and back in
after changing grants.
Verify login redirects, denied users, authorized POSTs and logout before
granting household access. Use a trusted operator for first-run setup.

| Explicit Authentik group | Browser services |
| --- | --- |
| arbor-media | Plex, Jellyfin, Kavita, Audiobookshelf |
| arbor-media-requests | Seerr |
| arbor-media-admins | Sonarr, Radarr, Prowlarr, Bazarr, Lidarr, Recyclarr, qBittorrent, SABnzbd, Tautulli, Tdarr |
| arbor-whisparr | Whisparr and privatequeue only |

## How browser sign-in works

Authentik forward auth enforces the assigned group on every browser request.
The session service listens only on an nginx-owned Unix socket and has no
external network or Docker access. It uses the outpost's verified subject,
username and grants. Native user creation and role reconciliation happen on
access. Removing a grant closes the browser gateway once Authentik refreshes
the session. Revoke active sessions for immediate removal. Native records
remain for watch history. Preserve the identity state during recovery.

- Jellyfin, Audiobookshelf and Kavita initialize empty libraries and receive
  per-subject logins. A small same-origin script starts the native web client.
  Seerr creates individual local users. An administrator needs both
  `authentik Admins` and `arbor-media-admins` plus the relevant application
  group. Seerr's initial Jellyfin handshake uses a temporary loopback-only
  setup relay. Searches and continuing sync stay offline.
- The managers use their external-auth mode. qBittorrent accepts the proxy
  on isolated loopback. SABnzbd opens without the server wizard. Bazarr uses
  the existing gateway. Tdarr, Recyclarr and Tautulli use native operator
  sessions. These operator applications share administrative state within
  their assigned group. Preserve separately configured local logins.
- Plex needs its own account and online claim. Offline deployments report
  an unclaimed server. Tautulli can open its dashboard but needs an authorized
  Plex connection to monitor playback. Kometa is a scheduler that needs Plex
  and TMDb credentials before it can run jobs.

Plex native clients require Plex authentication and
a separately planned reachable playback endpoint. None is published here.

## VPN activation is a separate operation

Keep both booleans false until the VPN has been selected and tested.
The old Gluetun namespace pattern is implemented with two independent
domains. There is no direct internet setting. With separate approval,
provision root-owned mode 0600 custom WireGuard profiles using distinct
keys and numeric endpoints on T320.

| Switch | Required file | Scope |
| --- | --- | --- |
| downloads | /etc/arbor-media/gluetun.conf | Household apps and clients |
| privateDownloads | /etc/arbor-media/gluetun-private.conf | Whisparr and privatequeue |

Changing settings and deploying recreates network namespaces. Online apps
share only their own domain's Gluetun namespace. Only the gateway receives
NET_ADMIN and /dev/net/tun. Compose waits for gateway health. Docker's
autonomous restart is off in VPN mode, so rerun deploy after a reboot.
The shared loopback in each domain lets apps use one another's ports
from ports.nix with application API keys. Keep app authentication enabled.
Before adding sources, test tunnel exit IP, DNS, IPv6 and loss of tunnel
using controlled endpoints. Verify that neither direct nor cross-domain
connections succeed during failure. Return both switches to false and
redeploy to restore isolation. Never enable the other domain as a fallback.
