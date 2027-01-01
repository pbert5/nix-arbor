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
to provision Homepage, the `arbor-web.yaml` batch and the separate
`arbor-annex.yaml` T320 gateway. With [media](../apps/media/README.md)
enabled it also applies `arbor-media.yaml`. Provisioning preserves existing
memberships and grants every gateway to the [two existing web administrators](identity-enrollment.md#web-administrators).
Check all configured outpost providers before inviting users. See [web application rollout](identity.md).

Use the full web SSO profile for household accounts. The legacy
`homepageOnly` profile provisions only the two Homepage gateways and skips
the household MFA and native client setup. Do not use it for recovery.

The public guide lives at `https://auth.arbor.home.arpa/trust/`. On a new
device use the [offline setup folder](identity.md#device-setup) or the
instructions at `http://auth.arbor.home.arpa/trust/`. Verify the certificate
fingerprint through an independent trusted channel before installation.

After activating R640, check the three `docker-arbor-authentik-{db,worker,server}`
units and `https://auth.arbor.home.arpa/-/health/ready/`. Sign in as
`akadmin` at that HTTPS origin. Complete mandatory factor setup, change the
password and register a separate backup factor. Verify sign-in in a new
browser session. Keep the original administrator session available.
Then retire the one-use worker secret and restart the application containers.

```bash
cd /var/lib/arbor-identity/authentik && test -s postgres/PG_VERSION &&
  rm first-install && truncate -s 0 bootstrap.env &&
  systemctl restart docker-arbor-authentik-worker docker-arbor-authentik-server
```

## Household login and recovery

On a fresh web SSO installation, Ash and Madeline have active internal
accounts with no usable password. Existing accounts keep their credentials
and memberships. In [Authentik Admin](https://auth.arbor.home.arpa/if/admin/)
open **Directory → Users → username → Overview**. Choose **Set password**
to assign a password or **Create recovery link** to let the person enroll a
factor and set their own password. Verify the recipient and keep the handoff
private. No SMTP is required.

See [household first use](identity-enrollment.md#household-first-use-on-r640)
for full instructions and [optional terminal QR codes](identity-enrollment.md#scan-a-private-enrollment-link).
The UI may reuse a pending URL and change its lifetime.

Choose the passwordless link on the sign-in page to use a
[discoverable passkey](https://auth.arbor.home.arpa/if/flow/arbor-passkey/).
The device must verify the user with a PIN or biometrics. Password sign-in
still requires a second factor and prompts new users to enroll one before
opening a session. Keep another device and offline recovery codes. Existing
sessions survive bootstrap, so review them separately.

## Backup and recovery

See the [identity recovery runbook](identity-recovery.md) for scheduled
encrypted backups, certificate renewal, emergency access and recovery after
loss of R640.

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
users or replacing verified email claims. Provisioning restores gateway grants
for the two pinned web administrators. Other revoked grants stay revoked. Restore
incomplete identity state from backup before retrying a failed check.

Manage accounts and additional group grants in **Directory → Users**.

To read a group's purpose, open [Directory → Groups](https://auth.arbor.home.arpa/if/admin/identity/groups),
select the group by name, and look for **Notes**. After provisioning or changing
groups, run `apps/authentik/group-notes` on R640 as the Docker operator to
apply the descriptions to the directory.

The [application grants table](identity-enrollment.md#invite-a-person)
covers both Homepage hosts, the shared Warhammer gateway group and the
two applications with native clients. The family, friends, gaming and
administrators cohorts confer no default privileges. Assign an application
group as a parent of a cohort only after checking everyone who inherits it.

## External account verification

A fresh install starts with no verified email claims. Follow the
[ownership checks](identity-enrollment.md#approve-native-sign-in) before
running `apps/authentik/account verify-email USERNAME`. One approval covers
both clients and binds an exact address to an immutable UID. Review the
existing accounts in both services. Revoke the claim before reassigning an
address. Changing an address or reusing a username cannot transfer approval.

For RomM or Grafana, each user needs an independently verified address to
sign in through OIDC. Both pinned administrators can use the same verification
procedure. Never approve `akadmin`'s default placeholder address or assign it
someone else's address. Local password forms remain available behind the
gateway. A personal account with an existing verified UID and address retains
access if it also administers Authentik. Group grants still apply. Use the
[personal administrator procedure](identity-enrollment.md#first-enrollment-for-an-existing-personal-administrator)
only for first enrollment. Ordinary invitations remain unavailable for
superusers. If a browser already has an administrator session, keep it open
for recovery and open the application in a separate private window. Complete
personal account setup, confirm app membership, and verify the address using
the procedure above. Never assign the administrator a household address.

## Application sign-in

Keep `webSSO` enabled. Native clients are separate from the existing proxy
providers. Each client allows authorization code only, has one strict
callback, and requires its application group. Keep local recovery logins.

* R640 enables `arbor.services.identity.grafanaOIDC` by default with the
  full web gateway. The switch installs the generated secret under
  `/var/lib/arbor-observability` and refuses to replace an existing mismatch.
  Keep the initial password login for recovery. The Grafana profile includes
  `arbor_web_admin` for role mapping. Only the two pinned, verified administrators
  with current direct grants get a true value. Ordinary users remain Viewers.
  Check the redirect to /login/generic_oauth and verify dashboard permissions.
* T320 enables `arbor.services.identity.rommOIDC` by default with the full web
  gateway. For a fresh installation set it to `false` first. Follow [RomM preparation](../config/machines/t320-0/README.md#romm-sign-in-through-authentik)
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

## Linux login assessment

Keep Linux users, PAM, sudo and SSH independent. Household application access
requires no shell account. R640 must be recoverable even when Authentik,
DNS or the network is down. Retain tested local console credentials and
SSH keys on each host.

For a future shared Linux login pilot, an [Authentik LDAP provider](https://docs.goauthentik.io/add-secure-apps/providers/ldap/)
and separate LDAP outpost could serve [SSSD](https://integrations.goauthentik.io/infrastructure/sssd/).
SSSD would supply directory identities through NSS and authentication through
PAM. The LDAP bind cannot perform the browser passkey ceremony or first-login
enrollment. It needs a separate MFA bind flow and a supported pre-enrolled
code factor. Passkey-only users could be locked out. Cached credentials or
directory data could delay revocation.

Before considering activation, use a disposable VM with verified LDAPS,
a dedicated Linux access group, unique stable UID/GID ranges and no cached
offline login. Check existing file ownership and shared volumes. Test a
missing factor, denied user, revoked membership, directory outage and local
recovery. Keep sudo and SSH grants separate. No LDAP listener, directory
credentials or host login changes are part of this rollout.
