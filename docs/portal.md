# Using the Arbor dashboard

Open [Homepage](https://arbor.home.arpa/) on a trusted device. The account
menu shows the username verified by the gateway. **My Account** opens your
profile. **Security settings** opens credentials, where you can register
another factor and create recovery codes. **Active sessions** lets you
review signed-in devices.

For [Registry administration](registry-admin.md), choose **Manage Registry**.

## Give a person access

1. Find the existing person in Authentik under **Directory → Users**, or
   create an active internal account. Grant `arbor-homepage` and only the
   approved application groups below. A Linux account is unnecessary.
2. Open **Directory → Users → username → Overview**. Choose **Set password**
   or **Create recovery link**. The switch creates new household accounts
   without a usable password. Hand over the password or complete URL privately.
   See [first enrollment](identity-enrollment.md#household-first-use-on-r640)
   for both options and the [optional QR code](identity-enrollment.md#scan-a-private-enrollment-link).
3. The recipient opens a link in a signed-out browser, enrolls a factor and
   chooses a password. With an assigned password they enroll a factor on
   first sign-in. Use a [verified passkey](identity-enrollment.md#sign-in-with-a-passkey)
   for daily access. Save recovery codes offline and test another device.
4. For native Grafana and RomM sign-in, also complete the
   [account ownership checks](identity-enrollment.md#approve-native-sign-in).
   Opening a gateway alone cannot establish ownership inside an app.

Group changes need no dashboard rebuild. Sign out and back in to get fresh
claims. For immediate removal revoke sessions at the provider and within each
application, then verify access from existing and new browser sessions.
An outpost may retain earlier claims until its session expires or is revoked.

## Switch safely

Sign out inside each application and close its tabs. **Switch account**
ends the Homepage proxy session, checks that the current origin now denies
anonymous API requests, then opens Authentik sign-out with a return to the
login flow. **Sign out** omits that return. Finish the flow before handing
over a device. A failure leaves the dashboard cleared with a retry button.
If retry fails, keep the browser private and use [session recovery](identity-enrollment.md#recovery-revocation-and-audit).

Native sessions and cookies on other origins can survive. Use separate
browser profiles on shared devices or close every private window before
starting a new private session. Check the username inside each app before
opening personal data. See Authentik's [proxy logout behavior](https://docs.goauthentik.io/add-secure-apps/providers/single-logout/).

## Application access matrix

Run these checks after authorized rollout with separate browser profiles.
Use an ordinary user with Homepage and the listed group, another with
Homepage alone, and an administrator. Also test each direct URL. A missing
gateway session may redirect to Authentik before the policy allows or denies
access. Use explicit application grants for routine work. Authentik
superusers may bypass provider policies and cannot serve as denial fixtures.

| Surface | Anonymous | Allowed ordinary user | Missing grant | Administrator |
| --- | --- | --- | --- | --- |
| Homepage and R640 alias | Login redirect, API 401 | `arbor-homepage` opens account and certificate links | Without Homepage access both hosts deny entry | Check verified name on both hosts |
| Depot, launcher and Munda | Login required | `arbor-warhammer` shows all three, local rules still apply | No cards, all three gateways deny data | Cards require the same group, verify app-local permissions |
| Grafana, Registry and Coordination | Login required | `arbor-grafana` shows dashboards and aggregate counts, verify native Viewer login | No links, stats 403, direct gateway denied | Same card grant, check actual Grafana role |
| Manage Registry | Login required | No access | Direct requests denied | Pinned `ash` and `akadmin` verify a passkey at entry and for each write |
| Git-annex on R640 and T320 | Login required | `arbor-annex` shows both full webapps | No cards or webapp access | Same explicit group required |
| [Hydrui and Hydrus Network](../apps/hydrus/README.md) on R640 | Login required | Verified Ash with the dedicated grant opens the shared library in the web app and desktop | Neither card, no web app, API or desktop access | Exact `authentik Admins` group, including `akadmin` |
| Media and Requests | Login required | `arbor-media` shows the four libraries and `arbor-media-requests` shows Seerr independently | No corresponding cards or gateways | Both pinned administrators receive both groups |
| Media administration | Login required | `arbor-media-admins` shows ten tools | No cards or gateway access | Both pinned administrators receive this group |
| Private media | Login required | `arbor-whisparr` alone shows Whisparr and its separate queue | Household and media admin groups grant no private access | Both pinned administrators receive this separate grant |
| RomM on T320 | Login required | `arbor-romm` shows library link, verify correct user, saves and role after login | No card, gateway denied | Same card grant, check native role separately |
| Authentik administration, Hosts and CrowdSec | No cards, widget API 401 | Ordinary users have no admin tools | No links, alerts and bans 403 even for `arbor-administrators` alone | Exact `authentik Admins` membership shows tools and aggregate counts |

Verify a new user without app grants sees onboarding. Check both direct
and inherited group changes. In a private test session switch from an
administrator to the ordinary user. Check the apex and R640 alias, use Back,
then hide and restore the tab. Neither the old username nor privileged
cards or widget counts should reappear. Verify the pinned outpost clears
the session and Authentik requires a verified passkey or password plus MFA. Test interrupted
logout, retry and revoked access before relying on shared-device switching.

## Release and checks

The secure bundle keeps shared services limited to account and certificate
links. nginx filters cards on an authenticated `HEAD /` and checks each
fixed widget path independently. Homepage never receives restricted widget
configuration. A missing outpost identity or unavailable gateway leaves
personalized content blank. Keep the full web SSO profile enabled.

On a host with the [release wrappers](../apps/README.md) already installed,
the dashboard and nginx changes fit the existing guarded releases as ash
without sudo. Follow the [default deployment rule](../AGENTS.md#deploy-requested-changes-by-default)
and deploy Homepage first, then nginx from the
same clean revision. The intermediate dashboard has no restricted cards.
Use `tools/arbor/apps status web` and verify both routes. Changes to MFA,
identity provisioning or host units require the coordinated host workflow.

Run `nix build --no-link .#checks.x86_64-linux.arbor-identity` for rendered
nginx tests. With Node, Playwright and Chromium available, test an isolated
dashboard using a free loopback port. The browser test supplies synthetic
identity headers and intercepts all off-origin requests. It does not exercise
the actual Authentik invalidation flow.

```bash
bundle=$(apps/homepage/arbor-app build)
cache=$(mktemp -d)
HOSTNAME=127.0.0.1 PORT=27305 HOMEPAGE_ALLOWED_HOSTS=127.0.0.1:27305 \
  HOMEPAGE_CONFIG_DIR="$bundle/config" NIXPKGS_HOMEPAGE_CACHE_DIR="$cache" \
  LOG_TARGETS=stdout "$bundle/bin/homepage" &
pid=$!
# Once the disposable server reports ready
node apps/homepage/test-account.cjs http://127.0.0.1:27305
kill "$pid"
```
