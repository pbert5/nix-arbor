# Arbor sign-in

Only R640 runs the identity provider. The [module](../config/services/authentik.nix)
pins Authentik 2026.11.1 and PostgreSQL 16 by image digest. The server binds
127.0.0.1:9000. PostgreSQL and the worker have no published ports. The embedded
outpost needs no Docker socket. Anyone controlling Docker can read container
environments and must already be a trusted system administrator.

## First install

Schedule a maintenance window. Keep SSH and an independent administrator
session available. Check private DNS, the TLS files and the app-specific
recovery plans. Verify the public root independently before trusting it on
a client. Never enter a password through a certificate warning. Restrict access to the operator during provisioning.
Do not invite users until each application has a verified group restriction.
Activation and account changes require explicit authorization.

The normal R640 switch starts `arbor-identity-bootstrap.service` before
nginx and the database. It creates random secrets in the root-only
`/var/lib/arbor-identity/authentik` directory on the first run. It refuses
to repair a partial installation by generating replacement secrets. Recover
the original files from backup in that case.

Retrieve the initial `akadmin` credential only in a private R640 terminal
with `sudo cat /var/lib/arbor-identity/authentik/bootstrap.env`. Do not
paste the output into logs or chat. Use the value after the equals sign.

The default web SSO switch runs `arbor-authentik-homepage.service`
to provision Homepage and a separate `arbor-web.yaml` batch. It validates
existing providers and preserves memberships. Check all seven required outpost
providers before inviting users. See [web application rollout](identity.md).

With `arbor.services.identity.enable` and `arbor.services.identity.homepageOnly`
both enabled, the first install also starts `arbor-authentik-homepage.service`.
The switch waits for both Docker health checks and retries provisioning
while the default flows load. Allow several minutes on first boot. If the
bounded wait fails, systemd retries the service after 30 seconds. On a fresh instance it provisions just the two
Homepage applications with group policies, attaches them to the embedded
outpost, and adds **Trust Arbor on this device** to the sign-in footer.
The public guide lives at `https://auth.arbor.home.arpa/trust/`. Browsers
that do not trust the root yet can show a warning before rendering that
page. Use the [offline setup folder](identity.md#device-setup) or the instructions at
`http://auth.arbor.home.arpa/trust/`. Compare the certificate fingerprint
through an independent trusted channel before installing it.

Check for `/var/lib/arbor-identity/authentik/homepage-installed` before
retiring the first-install marker in this mode. If it does not appear,
inspect `journalctl -u arbor-authentik-homepage.service`. The installer
requires a matching HTTPS origin, validates both Homepage group restrictions,
preserves existing outpost attachments and footer links, and grants no
group memberships. Conflicting pre-existing records need operator review.
Assign approved ordinary users to `arbor-homepage` before testing access.

After activating R640, check the three `docker-arbor-authentik-{db,worker,server}`
units and `https://auth.arbor.home.arpa/-/health/ready/`. Sign in as
`akadmin` at that HTTPS origin. Change the password, configure a recovery
address, enroll a second factor and verify sign-in in a new browser session.
Then retire the one-use worker secret and restart the application containers.

```bash
cd /var/lib/arbor-identity/authentik && test -s postgres/PG_VERSION &&
  rm first-install && truncate -s 0 bootstrap.env &&
  systemctl restart docker-arbor-authentik-worker docker-arbor-authentik-server
```

## Applications and passkeys

For native account migration after disabling web SSO,
review any existing names beginning with `arbor-` before applying the
blueprint. It manages those application, provider and binding records.
Wait for the default flows to finish importing. Check the dry run before
applying and inspect the resulting records in the admin interface.

```bash
docker exec arbor-authentik-worker ak apply_blueprint --dry-run arbor.yaml
docker exec arbor-authentik-worker ak apply_blueprint arbor.yaml
```

* Check that the two Homepage entries require `arbor-homepage`. The
  `arbor-home` provider serves `https://arbor.home.arpa`, with a separate
  provider for `r640-0`. An existing `arbor-t320-0` provider is left in place
  on upgrades. The old T320 dashboard and `home` hostnames redirect
  to the apex. The Depot, launcher and Munda entries require
  `arbor-warhammer`. Each uses a separate single-application provider with
  no unauthenticated paths. Add all five to the embedded outpost, retaining
  existing entries. Set its Authentik host to `https://auth.arbor.home.arpa`.
* Create a confidential OAuth2/OIDC provider and application with slug
  `romm`, a signing key, openid, email and profile scopes, and only the
  strict redirect URI `https://romm.arbor.home.arpa/api/oauth/openid`.
  Require `arbor-romm` on the application. Transfer the client credentials
  to T320 through the operator's secret channel. Keep RomM's existing
  administrator until account ownership and saves have been verified.
* In the WebAuthn setup stage require resident keys and user verification.
  Enroll two independent authenticators from user settings and keep
  recovery codes offline. Test the imported `/if/flow/arbor-passkey/`
  in a signed-out browser. Set the identification stage's **Passwordless
  flow** to **Arbor passkey** and customize the brand title to **Arbor**.
  Keep the existing authentication flow available for recovery. Limit
  registration to operator-created accounts.
* Use ordinary users with and without each group. Verify anonymous requests
  cannot retrieve Homepage APIs or widgets, a permitted user gets SSO,
  a denied user sees no protected content, and session revocation takes
  effect. Check both hosts and verify the applications fail closed during
  an outpost outage. Confirm Depot profile mappings before granting access.

## Backup and recovery

Before upgrades or policy changes, pause application writes and use a
protected root session with `umask 077` in an encrypted backup directory.
Use `docker exec arbor-authentik-db pg_dump -U authentik -Fc authentik > authentik.dump`
and check the exit status. Verify the archive with
`docker exec -i arbor-authentik-db pg_restore --list < authentik.dump`.
Back up `data/`, both nonempty environment files and the empty
`bootstrap.env` together. Retain the pinned image references. Test a restore
on an isolated host before proceeding.

Restore files with their original permissions. Start only the database
against a fresh isolated PostgreSQL 16 instance, restore into an empty
`authentik` database with `pg_restore --exit-on-error --no-owner -U authentik -d authentik`
and validate ownership before starting the worker and server. Never generate
a replacement secret key or run first install over a failed database.
Roll back the database and image versions together. If identity is unavailable,
recover through SSH while keeping application ingress closed.

See the [upstream bootstrap options](https://docs.goauthentik.io/install-config/automated-install/),
[forward authentication](https://docs.goauthentik.io/add-secure-apps/providers/proxy/server_nginx)
and [passkey flow guidance](https://docs.goauthentik.io/add-secure-apps/flows-stages/stages/authenticator_validate).

## Switch and standalone bootstrap

Run `tools/r640/switch` from the primary checkout as ash. The default
web SSO profile waits for Authentik, provisions its application and account
configuration, and stages Grafana's local credential before Grafana starts.
The switch checks the provisioning unit even on an unchanged generation.
There is no separate sudo step.

To run the same Authentik provisioning independently on R640 as the Docker
operator, use `apps/authentik/bootstrap`. This needs no sudo and runs against
the installed worker and mounted blueprints. It cannot install root-owned
files or change system services. The older `apps/authentik/seed-users`
command calls the same program. Use the switch for new system configuration.

On first setup a single transaction seeds normal R640 users by username and
description, enables passkeys and administrator-issued recovery, and creates
the two confidential clients. New users receive only `arbor-homepage`.
Existing usernames, including disabled accounts, are skipped. Linux passwords,
SSH keys and system privileges stay local. The existing verified email scope
marks an initialized installation, including the earlier manual rollout.
Subsequent runs validate the clients without reseeding deleted or renamed
users, changing memberships, or replacing verified email claims. Restore
incomplete identity state from backup before retrying a failed check.

Manage accounts and additional group grants in **Directory → Users**.

Homepage displays the username returned by the authenticated nginx request
beside the Arbor heading. The label clears when the tab is hidden and
refreshes when you return. It stays hidden without a verified username.
Both the nginx configuration and Homepage bundle must be active.

## Household login and recovery

Use [My Account](https://auth.arbor.home.arpa/if/user/settings) for password
changes, passkeys and recovery codes. An administrator can open **Directory →
Users**, select an active user and create a short-lived, single-use recovery
link. Deliver it privately and have the recipient open it in a signed-out
browser on a trusted device. The link sets a password without revealing it
to the administrator. A direct visit without a token is denied. Configured
factors are checked and the flow neither creates users nor starts a session.
There is no public registration or automatic email delivery.

After first login, register two independent discoverable passkeys and save
recovery codes offline. Test each key from a signed-out browser before
retiring a device. Keep an independent administrator session open. Recovery
codes replace a second factor. They do not replace a forgotten password.

### External account verification

A fresh install starts with no verified email claims. Grafana and RomM need
a verified email for native sign-in. Only after verifying
Ash and Madeline's addresses against their existing RomM accounts and
entering them in Authentik, run the one-time binding from R640.

```sh
docker exec -i arbor-authentik-worker ak shell < apps/authentik/verify-emails.py
```

The binding requires an empty verification scope. It records confirmed
addresses against immutable UIDs. Changing an address or reusing a username
does not transfer verification. Existing verified installations skip this step.

## Staged application sign-in

Keep `webSSO` enabled. Native clients are separate from the existing proxy
providers. Each client allows authorization code only, has one strict
callback, and requires its application group. Keep local recovery logins.

* R640 enables `arbor.services.identity.grafanaOIDC` by default with the
  full web gateway. The switch installs the generated secret under
  `/var/lib/arbor-observability` and refuses to replace an existing mismatch.
  Keep the initial password login for recovery. The Grafana button signs users in
  as Viewer. Authentik administration does not grant Grafana administration.
  Check the redirect to /login/generic_oauth and verify dashboard permissions.
* On T320, follow [RomM preparation](../config/machines/t320-0/README.md#romm-sign-in-through-authentik)
  for backup, verification and the root-only client file. Enable
  `arbor.services.identity.rommOIDC` on T320 only after approval. Verify
  existing account IDs, roles and saves before inviting additional users.
* To withdraw a client, disable its individual option and switch that host.
  Keep the web gateway and local logins in place. Do not use the global
  native migration switch for either application.

Depot currently accepts client-selected profile IDs. Its API needs a trusted
subject-to-profile mapping and must reject mismatched selections before
granting private profile access. Munda requires a Supabase identity link
preserving existing user IDs and row-level security. Both remain behind the
gateway. Do not treat shared Depot profiles as private.

Linux accounts, PAM, sudo and SSH remain independent so an Authentik outage
does not prevent machine recovery. Additional application users need no host
account. Revisit a directory service if multiple hosts need centralized
interactive Linux login.
