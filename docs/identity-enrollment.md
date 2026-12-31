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

The web SSO switch installs `arbor-enroll` and checks Ash and Madeline's
readiness. The standalone `apps/authentik/bootstrap` prints the same summary.
Neither issues a link, imports a machine password, replaces an existing
credential or recreates a renamed or deleted user. Run `arbor-enroll --status`
to check again. An enrolled device still needs testing in a browser.

If your account shows **pending**, sign in to R640 under your own local
account. Run `arbor-enroll` with no arguments in a private, unrecorded
terminal. The command checks the actual login UID and requires existing
Docker operator access. Docker operators already have host administrator
access. Never grant Docker membership to enable enrollment. This helper
only issues a first-use link for an active,
independently approved household identity. Open the link immediately in a
signed-out browser, enroll a factor and choose an independent Authentik
password. Use the verified passkey for daily sign-in.

If the summary says **operator review**, check the account, approved address,
existing devices and pending links. Never remove credentials to force a retry.
If a link was opened, cancel any unfinished browser flow and close that private
session. For operator-assisted first enrollment, use
`apps/authentik/account enroll-admin ash` for the verified personal administrator
and `apps/authentik/account invite madeline` for the ordinary account. Follow
the identity checks and private handoff below. The operator commands also work
from the checkout before the package is installed.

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

If an unused first-use link is pending, wait ten minutes from issue before
retrying. A consumed link cannot be reopened. Cancel any unfinished browser
flow and close its private session first.

## Invite a person

1. Use **Directory → Users** to find the existing account or create an active
   internal user in Authentik. No Linux account is necessary. Check the intended
   recipient independently. Never recreate an existing person to reset access.
2. In a private, unrecorded interactive terminal on R640, replace `USERNAME`
   in the commands below. Run as the trusted Docker operator.

   ```sh
   apps/authentik/account status USERNAME
   apps/authentik/account invite USERNAME
   ```

   Status shows only readiness flags. The invite command prints a ten-minute
   link directly to the terminal. Give it to the verified recipient in person.
   Do not paste it into chat, log it, or use a link preview. Opening the link
   consumes it. Reissuing invalidates the previous unused link. Treat an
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

Use `arbor-family`, `arbor-friends`, `arbor-gaming` and
`arbor-administrators` as empty cohorts. They have no default grants or
administrative roles. To share an approved application with a cohort, assign
the application group as a **parent** of the cohort. Check effective
memberships first. Keep application groups free of roles and further parents.
Test with both an allowed and a denied ordinary user before widening access.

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
* Keep `akadmin` independent of all application cohorts. Retain its password,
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
  failed sign-ins. Shell changes are attributed to `authentik-shell`. Record
  the operator and reason separately without sensitive values. Check effective
  memberships, sessions and recovery device readiness after each change.

Run `tests/services/authentik-mfa.sh` with Docker, Nix, jq and the pinned
images already cached to exercise isolated onboarding, MFA, recovery, revocation
and verified claims. The test never mounts live data or publishes a port.
