# Local Authentik enrollment and recovery

Use the private, trusted HTTPS origin `https://auth.arbor.home.arpa`. Keep a
working independent administrator session and a tested database restore before
changing the sign-in policy. The R640 web SSO switch and
`apps/authentik/bootstrap` apply the same transaction. The standalone command
uses the installed worker and mounted blueprints as a Docker operator.
It needs neither a container release nor sudo. It leaves existing sessions
intact and enforces MFA at the next sign-in. Examine old sessions and outstanding
reset links before a migration. Revoke suspicious access explicitly.

Every run checks the stock login and source guards, the direct
`arbor-passkey` URL, the administrator-issued recovery flow, providers and
verified email scope. Customizations outside the known migration stop the
transaction for review.

## Sign in with a passkey

On the sign-in page choose the passwordless link, or open
[Use your Arbor passkey](https://auth.arbor.home.arpa/if/flow/arbor-passkey/).
Select the enrolled passkey and verify with the device PIN or biometrics.
This works for ordinary users and `akadmin`. The device must support discoverable
credentials and user verification. Touch alone is insufficient. No machine
password or PAM integration is involved.

If the device does not offer the expected key, use your Authentik password
with a verified passkey, authenticator app code or single-use offline code.
Without a factor, password sign-in requires completing passkey or TOTP
enrollment before opening a session. In My Account, enroll an additional
discoverable passkey and test it from a signed-out browser before retiring
an old device.

## Household first use on R640

On first setup the R640 web SSO switch creates active internal accounts
for Ash and Madeline **without passwords**. A blank password cannot sign in.
The switch never imports a Linux password, issues a link or changes existing
credentials. If already enrolled, keep using your existing sign-in. The switch
leaves disabled, renamed and deleted users alone. Check
readiness with `arbor-enroll --status` or the summary after a switch or
standalone bootstrap.

For a **pending** person, verify their identity in person. In the
[Authentik admin interface](https://auth.arbor.home.arpa/if/admin/), open
**Directory → Users → username → Overview**. Choose one method.

* **Create recovery link → Token duration → Create link** lets the person
  set their own password. Choose a short duration such as ten minutes. Copy
  the complete URL privately into a signed-out browser on their trusted
  device. Never retype it, use text recognition or send it through chat.
  The person registers a passkey or authenticator app and sets a password.
  They then sign in separately. No email address, SMTP or public signup
  is required.
* **Set password → New Password → Set Password** assigns an independent
  Authentik password. Use a unique password and hand it over privately.
  Have the recipient sign in immediately, enroll a factor before accessing
  any application and change the password in My Account. The assigned
  password stays valid until changed.

**Enrolled** describes the credentials on the account. A recovery link can
still be outstanding. Do not issue another link for an enrolled person
unless they need recovery. If an expired link prevents creating a new one,
wait for Authentik to clean it up. Never delete credentials to retry.

**Password set** means the person can proceed to MFA enrollment.
**Operator review** means check the existing account, devices and pending
links before proceeding. Never remove credentials or recreate a user to
force a retry. The UI can reuse a pending link, including one issued from
the shell, and update its expiry. Creating another link in the UI does
not guarantee rotation. Cancel any unfinished browser flow and close the
private session before retrying. Treat an opened link as consumed.

### Optional terminal handoff

An R640 Docker operator can use `apps/authentik/account invite USERNAME`
for ordinary users. Use `apps/authentik/account enroll-admin USERNAME` only for
first enrollment of the verified personal administrator described below. A new
installation does not assign this role. For a preverified household account
with no prior enrollment, `arbor-enroll` also works from that person's own
private R640 terminal. It checks the real login UID. Never grant Docker
membership for this purpose because it gives host administrator access.

## Scan a private enrollment link

When issuing a link, `arbor-enroll`, `apps/authentik/account invite` and
`apps/authentik/account enroll-admin` display the same secret twice, as a
URL and a QR code generated locally. Use a private terminal at least 54
columns wide and 28 rows high. On mobile SSH, rotate to landscape or shrink
the font before issuing the link. Keep the entire white border visible.
Scan directly with the intended phone, verify `auth.arbor.home.arpa` and
open once in a signed-out private browser. Avoid screenshots, online QR
tools, previews and text recognition. If scanning is impractical, use the
exact URL in a private browser on the same trusted device. Clear terminal
scrollback and any clipboard copy afterward.

CLI links default to ten minutes. If an unused link is pending, check its
actual expiry before retrying. A consumed link cannot be reopened. Cancel any unfinished browser
flow and close its private session first.

## Invite a person

1. Use **Directory → Users** to find the existing account or create an active
   internal user in Authentik. No Linux account is necessary. Check the intended
   recipient independently. Never recreate an existing person to reset access.
2. Use [the administrator controls](#household-first-use-on-r640) above.
   For an ordinary user, the trusted R640 Docker operator can alternatively
   run the following in a private terminal.

   ```sh
   apps/authentik/account status USERNAME
   apps/authentik/account invite USERNAME
   ```

   Status shows only readiness flags. The invite command prints a ten-minute
   link directly to the terminal. Give it to the verified recipient in person.
   Do not paste it into chat, log it, or use a link preview. Opening the link
   consumes it. The ordinary CLI invite rotates the previous unused managed link. Treat an
   already-open browser as sensitive until the flow finishes or is canceled.
   No SMTP, temporary password or public registration is required.
3. The recipient opens the link in a signed-out browser. They register a
   passkey or authenticator app if needed, then set their own password.
   The link itself does not sign them in. Keep this independent
   Authentik password for fallback. A verified passkey alone suffices for
   subsequent sign-in.
4. In [My Account](https://auth.arbor.home.arpa/if/user/settings) register a
   second independent device and generate recovery codes. Store codes offline,
   separately from the password. Test each device from a clean browser.
   Ash and Madeline each complete these steps personally. Repeat the status
   check for each. Do not collect their passwords, passkeys or codes.
5. Grant only approved application memberships. The first import gives new
   local people Homepage access. Existing and later UI accounts keep their
   assigned permissions. Repeated bootstraps do not re-create deleted accounts.

| Group | Effect |
| --- | --- |
| `arbor-homepage` | Homepage and its R640 alias |
| `arbor-warhammer` | Depot, launcher and Munda gateway |
| `arbor-grafana` | Grafana gateway and native client |
| `arbor-romm` | RomM gateway and native client |
| `arbor-annex` | Private git-annex gateways on R640 and T320 |

Use `arbor-family`, `arbor-friends`, `arbor-gaming` and
`arbor-administrators` as empty cohorts. They have no default grants or
administrative roles. To share an approved application with a cohort, assign
the application group as a **parent** of the cohort. Check effective
memberships first. Keep application groups free of roles and further parents.
Test with both an allowed and a denied ordinary user before widening access.

## Web administrators

During web SSO provisioning, the existing active internal accounts `ash` and
`akadmin` receive all installed gateway groups when they belong directly to
`authentik Admins`. The bootstrap records each account's UID, UUID and initial
grants in the `arbor/web-admins` attribute of that group. A fresh household
account receives only Homepage access until an administrator independently
approves it. No additional opt-in group is required. A later bootstrap restores
missing gateway memberships for these two active administrators. For durable
revocation, remove the direct administrator role and gateway groups and end
their sessions. Preserve independent emergency access. A replacement account with the same name cannot take over a
recorded grant. On an identity mismatch, inspect the original directory entry,
membership and backups before proceeding. Do not delete the pins to force a retry.

Open [Manage users](https://auth.arbor.home.arpa/if/admin/identity/users)
to inspect an account's authenticators, sessions, group grants and recovery
options. The owner registers replacement devices in
[My Account](https://auth.arbor.home.arpa/if/user/settings) and tests each
in a fresh browser. For a lost passkey, remove its Authentik registration and
revoke the affected sessions separately. If uncertain, revoke all sessions
for the account and check each app's local sessions. Keep a second working
administrator and a separate recovery method available throughout.

Registry administration checks the current Authentik session and the pinned
account's direct administrator and Homepage grants. Account switching, expiry,
deactivation or removal of either grant denies the next verification. A
passkey challenge requires a verified assertion from a confirmed device for
that same account on `https://auth.arbor.home.arpa`. The caller must bind the
one-use challenge to the operation and current session.

## First enrollment for an existing personal administrator

For an independently verified personal administrator who already has an
approved UID and unique address, use the following **once** instead of
`invite`. Verify the recipient in person and keep an independent emergency
administrator session available. Run only in a private R640 terminal.

```sh
apps/authentik/account enroll-admin USERNAME
```

Use the same ten-minute private handoff and mandatory factor setup as above.
Never hand over a device with the link open. The command refuses `akadmin`,
ordinary users, inactive accounts, prior logins, authenticated sessions,
pending flow tokens, password records and even incomplete factors. It grants
no privileges. Supervise the entire enrollment. Opening a link consumes its
token, but the command cannot detect an unfinished flow in a signed-out
browser. Cancel any such flow and close that private session before retrying.
Never delete credentials or demote an account to force eligibility.
Use independent administrator recovery for an existing credential.

## Approve native sign-in

Independently confirm ownership of the address and the corresponding application
account, including its role and saves. RomM can link an existing administrator
by email. For a new user, ensure the username and address are unused in the
target application. Keep self-service address changes disabled. Only then run
`apps/authentik/account verify-email USERNAME` on R640. The command approves
the exact current address for the immutable Authentik UID, shared by **both**
native clients. It checks for duplicates within Authentik. It cannot verify
ownership or collisions in external applications. Check both before granting
either application. A changed address or reused username receives no email claim.
The same checks apply to both pinned web administrators. Never approve a
placeholder or another person's address for `akadmin`. Until independently
verified, use the application's local sign-in behind its gateway. Only the
verified pinned administrators with direct Grafana access receive a true
`arbor_web_admin` claim. Confirm local roles and existing data separately.
Run `apps/authentik/account revoke-email USERNAME` before reassigning an
address or deleting the account. Remove memberships and revoke sessions too.

## Recovery, revocation and audit

* For a lost factor, use a second device or an offline code with the existing
  password. Replace lost devices and regenerate codes immediately.
* For a forgotten password, verify identity independently and reissue
  `apps/authentik/account invite USERNAME`. An enrolled factor is required
  before the password can be reset. The command refuses inactive accounts
  and superusers.
* If **all** devices and codes are lost, verify identity in person. Deactivate
  the account, revoke access and outstanding reset links, and remove compromised
  devices. In a supervised private session, invalidate the existing password
  with an unshared random value, reactivate the account, issue a new link and
  supervise enrollment. Never disable MFA globally.
* Keep `akadmin` independent of household recovery. Retain its password,
  independent factors and offline recovery material securely. For emergency
  access only, the trusted R640 Docker operator can run
  `docker exec -it arbor-authentik-worker ak create_recovery_key 10 akadmin`.
  This upstream emergency link grants direct administrator access. Use only
  on a private console, open once on the trusted origin and protect logs.
  Restore the normal factors, test a fresh login, then revoke emergency sessions.
* For departure, deactivate in **Directory → Users**. The pinned version deletes
  Authentik sessions and OAuth tokens on deactivation. To end a single
  session, delete it in the user's session list. Remove group grants, revoke
  outstanding tokens and end application-local sessions separately. Verify
  a previously signed-in browser and a fresh browser both lose access.
* Review **Events → Logs** for model creation, updates, deletion, sign-ins and
  failed sign-ins. For membership changes through the group API, check the
  administrator, group and request path for add or remove. The event may
  omit the affected member. Shell approval and revocation of verified email
  claims record a scope mapping update by `authentik-shell`. Record the human
  operator, affected account, action and reason separately without passwords,
  links or tokens. Check effective memberships, sessions and recovery device
  readiness after each change.

Run `tests/services/authentik-mfa.sh` with Docker, Nix, jq and the pinned
images already cached to exercise isolated onboarding, MFA, recovery, verified
claims, selective session revocation, deactivation and audit events.
The test never mounts live data or publishes a port.
