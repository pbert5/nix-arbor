# Private HTTPS and sign-in

## Web application rollout

For a fresh install, first read the [administrator setup](authentik.md#first-install)
and [native client prerequisites](authentik.md#application-sign-in).
Keep RomM OIDC disabled on T320 until the backup, account checks and
root-only client file are ready. Follow the
[default deployment rule](../AGENTS.md#deploy-requested-changes-by-default) and run
`tools/machines/deploy r640-0 t320-0` from the primary R640 checkout.
The normal switch starts HTTPS and Authentik automatically. The first
switch needs the existing private CA's public certificate and the two host
certificates and keys in the layout made by `scripts/arbor-identity-ca` at
`/home/ash/.arbor-identity`. The deployment tool stages only the T320 leaf
key, its certificate and the public CA in a root-only directory on T320 over
verified SSH. It switches R640 first and reports whether the sign-in redirect is ready.
Subsequent starts use the installed files under `/var/lib/arbor-identity`.
Routine Homelable commissioning uses the existing certificate for
`home.arbor.home.arpa` on tailnet port 3443. Keep the CA signing key offline.

Only R640 runs Homepage. Both DNS servers return R640 for the apex and
`home`. The old T320 dashboard URL redirects to the apex. T320 still serves
RomM through its own Nginx and uses R640 for Authentik. During an R640
outage T320 can answer DNS, but Homepage and authenticated RomM web
access are unavailable. Keep the T320 certificate name for the outpost relay.

Open `https://arbor.home.arpa/`. HTTP and the old `home` alias redirect
there. Signed-out browsers go through the outpost to Authentik. A device
that does not trust Arbor yet can use `http://auth.arbor.home.arpa/trust/`
or the offline guide below. The authentication host serves the guide and
its public certificate files over plain HTTP. Verify the root fingerprint
independently.
See [first sign-in](authentik.md#first-install) for the administrator
credential. Use [local invitations](identity-enrollment.md) for onboarding
and resets. Each person sets up MFA before their first session. For a lost
administrator or R640 outage, use the [recovery runbook](identity-recovery.md).

The default `arbor.services.identity.webSSO` profile puts Authentik in front of
Homepage, the Git-annex webapps, RomM, Grafana, Depot, Launcher, Munda
and the [media stack](../apps/media/README.md#private-https-and-sign-in). The switch provisions
providers and restricts each application to its group. Assign users explicitly
to `arbor-homepage`, `arbor-annex`, `arbor-romm`, `arbor-grafana` and/or `arbor-warhammer`.
Grafana and RomM also support native Arbor sign-in with a verified address.
Both retain local login behind the gateway. Other application logins still apply. Depot profiles remain shared within
the permitted group. Review access before adding anyone. Munda's independent
Supabase endpoints are outside this web gateway.

The firewall blocks direct web ports including the LAN relay before container
port forwarding. Keep those rules active while the old Docker bindings exist.
Non-browser clients without an Authentik session may fail. Setting
`identity.homepageOnly = true` restores the earlier HTTP application routes
and direct access. Treat rollback as reopening access.

## Git-annex webapps

Switch R640 first to provision the T320 Authentik provider, then T320.
On hosts that previously served Homepage from T320, the bootstrap moves
the original T320 proxy binding to a new `arbor-annex` group. It preserves
Homepage membership and stops on conflicting group or policy state.
Give only trusted operators `arbor-annex`. The pinned administrators `ash` and
`akadmin` receive all gateway groups during provisioning. No other
administrators receive automatic membership. Members also need
`arbor-homepage` to use Homepage and its R640 host alias. The cards open
[R640](https://r640-0.arbor.home.arpa/annex/) and
[T320](https://t320-0.arbor.home.arpa/annex/). Sign in again after a
membership change. Members share full control of the listed repositories,
including changing remotes, scheduling transfers and deleting data.

The [inventory](../config/services/annex-inventory.nix) is explicit.
R640 creates an empty, unpaired annex under
`/var/lib/arbor-annex-local/archive` on first authorized open. It does
not import the NAS archive. T320 opens the existing `/big/GameLibrary`
and `/fast/GameLibrary` trees as their owner. Both mounts, repository
formats and UUIDs must match. The service namespace exposes only the disk
trees and private state for persistent writes. It excludes nested mounts,
Ash's other files, tape lab, LTFS helper, IBM library devices and container
socket. The app excludes LTFS remotes by type, name and UUID and rejects actions
that would change their settings. Existing tape configuration stays intact.

Each app uses the [patched Git-annex webapp](../config/services/annex-webapp.patch)
on an nginx-only socket. The dashboard and configuration work immediately.
Automatic scans, the working tree watcher and schedules start only after
**Start background automation**. This affects all users of that repository
until the process stops. Closing the browser does not stop it. Use the
webapp shutdown control to end the session. A restart or repository switch
returns to the host menu and the next session starts paused. Additional
local repositories belong in that instance's private home directory.

The default `present` rule keeps files where they are. R640 sets it in
the new repository. The webapp applies it in memory for the managed disk
UUIDs, preserving saved preferences including the SSD's custom rule.
Required content still applies. **Use saved placement rules** opts back
into the repositories' own preferences when starting automation. This
can download or drop files. Even with `present`, starting automation can
add files, merge changes, run jobs and sync peers. Explicit actions take
effect immediately. For example, **Sync Now** can transfer content even
while automation is paused. Leave automation paused for initial inspection.

When automation is active, the watcher checks for open writers using Linux
read leases as well as Git-annex's normal process check. It skips automatic
adds if it cannot verify an inode, including files owned by another user or
on a filesystem without lease support. This keeps host writers protected
across the service's private process namespace.

## Trust and files

For a new installation only, run `scripts/arbor-identity-ca NEW_PRIVATE_DIRECTORY`
outside version control on a trusted machine with Bash and OpenSSL. It refuses
to replace an existing CA. Move the encrypted signing key and its generated
password to separate offline custody before trusting this root. Verify the
SHA-256 fingerprint over a trusted channel. Only distribute `Arbor-Home-CA.cer`
to personal devices. Trust it for websites on the clients that will use
Arbor. Do not assume every client enforces DNS constraints on a trust anchor.

Stage only `ca.pem` and that host's `fullchain.pem` and `key.pem` over a
trusted admin channel. Never send the CA signing key to the servers.
On each host from its private staging directory, as root, run these commands
after verifying the names and fingerprint. The public CA must be readable
by RomM and the monitoring service. Only nginx needs the leaf key.

```bash
set -eu
dest=/var/lib/arbor-identity
install -d -m 0755 -o root -g root "$dest"
openssl verify -CAfile ca.pem -purpose sslserver -verify_hostname "$(hostname -s).arbor.home.arpa" fullchain.pem
install -m 0644 ca.pem fullchain.pem "$dest/"
install -m 0400 -o nginx key.pem "$dest/key.pem"
```

Use the [certificate renewal runbook](identity-recovery.md#renew-leaf-certificates)
for both hosts. The timer prepares requests before expiry and applies the
signed certificates after they are staged. A new CA requires another client
trust rollout.

## Homepage and account switching

Open the [Homepage account menu](portal.md) for security settings and active
sessions. The shared Homepage configuration contains only Authentik account
and certificate links. Nginx uses the outpost's authenticated username and
groups to select additional links.
`arbor-homepage` alone opens no other application. The `authentik Admins`
group controls the administration links and CrowdSec counts. The similarly
named `arbor-administrators` cohort grants neither. An app's gateway still
checks each request. A visible card cannot establish account ownership.
The two existing [web administrators](identity-enrollment.md#web-administrators)
receive direct application grants once. Keep their native client ownership
checks and independent recovery methods in place.

Before switching, sign out of individual apps and close their tabs.
Use **Switch account** for a different Arbor login or **Sign out** to end
the Homepage and Authentik sessions. Neither can guarantee other apps have
cleared their own cookies. On shared devices use a separate browser profile
or a fresh private session per person. Close all private windows at handoff.
If sign-out fails, keep the browser private and revoke sessions separately.

## Switching Depot profiles

After signing in with Arbor, open [Depot settings](https://depot.arbor.home.arpa/settings).
Under **Profile**, choose **Main** and select your existing profile. Check
**Current profile** again after reloading. A fresh browser can start on
Local because Depot remembers the selection in a browser cookie. Switching
profiles leaves saved work with its original profile. Authentik controls
group access and does not assign ownership of a Depot profile.

If selection returns 403, check that the HTTPS gateway uses the loopback
listener on port 19099. Warhammer's HTTP listener on 19096 reports an HTTP
origin to the API, which rejects HTTPS writes even when reads work.
Preserve the browser's Origin header and keep both direct ports closed.

## Access verification

Keep the full web gateway enabled. Do not switch to the separate native
migration profile to enable Grafana or RomM. The Warhammer pin has its own
release process. Before any future migration, verify trusted subject ownership
for each Depot profile, explicit sharing, Munda user UUIDs and database row
policies. Keep direct upstream ports closed and test unauthorized API calls.

Build the R640 system first so the Authentik blueprints are in the Nix store.
Run `tests/services/authentik-mfa.sh` with the pinned images cached to check
the actual Authentik policies for all configured gateway applications and both
OIDC clients. It uses disposable containers and synthetic accounts. It checks
single-group grants, unrelated groups, inherited access and its removal.
It also checks the embedded outpost's session and subject, authenticated
passkey enrollment and removal, switched or revoked sessions and verified
Grafana administrator claims. It does not exercise live browser callbacks
or application-local roles.

After an authorized switch, use separate browser sessions with ordinary
allowed and denied users for each app. Check direct URLs and APIs as well
as Homepage links. Confirm the expected Grafana Viewer permissions and
existing RomM account ID, role and saves. Revoke grants and sessions in
both systems, then verify access is gone. Check fail-closed behavior in an
isolated environment. A healthy redirect alone cannot prove authorization.

Run `nix build --no-link .#checks.x86_64-linux.arbor-identity` for a disposable
two-host nginx test. It uses test certificates, synthetic auth responses and
mock upstreams. Never issue a production certificate from the test CA.

## Device setup

After securing the signing material, create an offline enrollment folder
from the public DER certificate. Obtain the expected SHA-256 fingerprint
directly from the CA operator through an independent channel. Use hex with
or without colons. On a host with Python 3 and OpenSSL 3, run the following
from the checkout, substituting the confirmed fingerprint.

```sh
tools/arbor/trust-ca ~/Downloads/Arbor-Home-CA.cer ~/Downloads/Arbor-Trust \
  --sha256 'EXPECTED_FINGERPRINT'
```

If those programs are missing, prefix the command with
`nix shell nixpkgs#python3 nixpkgs#openssl -c`. An existing directory is never
replaced. For a CA rotation, create a fresh folder and redistribute the
new fingerprint separately.

Transfer the generated folder over a trusted channel. Open `index.html`
locally in a browser. It links to the adjacent .cer and .crt, checks selected
files offline and offers device-specific installation and removal steps.
Both files contain the same public root. On iPhone or iPad, open the hosted
guide in Safari and use the **Open certificate in Safari** link under the
device instructions. Never share the original CA working directory.
A matching file confirms consistency with that guide. Confirm the displayed
fingerprint independently before trusting any certificate.
