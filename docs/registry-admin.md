# Registry administration on R640

Start at **Manage Registry** on [Homepage](https://arbor.home.arpa/) or
open the [private console](https://arbor.home.arpa/registry-admin/).
Grafana's Registry and Coordination pages remain available for monitoring.

## Activate an existing R640

1. Use the primary checkout on R640. Set `REV` to the exact reviewed root
   SHA. Use the locked revisions in [the build checks](arbor-offline.md).
   Confirm the current rollback generation, a second management session,
   independent console access and a working passkey for each administrator.
   Verify the existing Registry identity and transport peer before touching either daemon.
2. Follow the [R640 deployment gate](arbor-canary.md#r640-deployment-gate)
   in order. If transport already runs as `arbor-registry-transport` with
   the isolated service profile, use `tools/r640/switch --expected-head "$REV"`.
   Continue with step 3. Only the old single-account layout needs a stopped
   migration. In that case freeze writers and stop both units before the cold backup.

   ```bash
   sudo systemctl stop arbor-registry.service arbor-registry-transport.service
   systemctl show arbor-registry{,-transport}.service -p ActiveState -p MainPID
   ```

   Require both inactive with PID zero. Preserve the canary directories,
   transport key, ownership records and public identity evidence. Leave
   historical directories untouched. Complete backup verification before
   running the guarded switch from the deployment gate. The switch can also
   reconcile other enabled applications. Keep eVolver unchanged during this step.
3. Compare the post-switch identities, permissions and record counts with
   the preflight. Verify the application releases and socket units.

   ```bash
   tools/arbor/apps status web
   systemctl is-active arbor-registry{,-transport}.service
   systemctl is-active arbor-registry-{web,broker,verify,health}.socket
   sudo arbor-bao-local health
   ```

   Each unit must be active. The HTTP worker starts on the first connection.
   Stop on any mismatch and use the [rollback procedure](arbor-canary.md).
   Never initialize a replacement Registry identity to repair an existing node.
4. A real switch automatically initializes, unseals and configures a new
   vault. Managed vaults reopen on restart. Verify `OpenBao ready.` in the
   switch output. Review [host custody and recovery](arbor-canary.md#automatic-openbao-setup)
   and complete the
   [local rotation rehearsal](arbor-canary.md#local-rotation-and-delivery-rehearsal)
   before adding a real issuer. No shares or bootstrap tokens go into a browser.
5. Sign in separately as `ash` and `akadmin`. Verify the node fingerprint
   in **Nodes**, compare **Records** with the CLI and review **Activity**.
   Verify an ordinary session cannot access the direct URL. Check the
   [application access matrix](portal.md#application-access-matrix) separately.

## Access and approvals

The two existing [web administrators](identity-enrollment.md#web-administrators)
receive the installed gateway groups during provisioning. There is no additional
Registry grant to request. Authentik checks the pinned internal user and active
session on each operation. Linux `ash` keeps full wheel sudo with normal sudo
authentication. A browser session gives no Linux shell.

Allow the verification popup on `auth.arbor.home.arpa`. Use a discoverable
passkey for the same account to open the console for ten minutes. Review the
target, fields, fingerprints and current revision before each change. Verify
again within two minutes. A stale preview requires a fresh review. After a
timeout use the request ID in **Activity → Check request outcome** and inspect
the target before retrying. Unconfirmed changes may have reached the service.

**Passkeys & users** opens native Authentik management. Add and test a second
passkey before retiring the first. For a lost device remove its authenticator,
revoke affected sessions, and follow [recovery and audit](identity-enrollment.md#recovery-revocation-and-audit).
Keep independent recovery access for each administrator. Verified addresses
and native application ownership remain necessary for OIDC. Check Grafana,
[Gitea and Jenkins](../apps/developer-tools.md) roles after login. Existing
RomM data and roles stay under [T320's local account controls](../config/machines/t320-0/README.md#romm-sign-in-through-authentik).

## Operations and limits

- **Records**, **Relationships** and **Services** publish signed changes.
  Inspect quarantine reasons and correct the source with a signed successor.
  Configuration intent alone does not change a machine.
- **Pairing** exchanges signed public objects with the other operator.
  Follow the [peer commands and trust checks](../apps/registry-admin/BROKER.md).
  The default private transport has empty listen and bootstrap lists. Pairing
  alone grants no service trust or delivery. Verify a pinned private route
  on both ends before testing delivery. The delivery profile supports one
  bilateral route per daemon, eight active published grants and a maximum
  grant lifetime of 24 hours.
- **Credentials** manages sources, imports, grants, rotation and revocation.
  Import values only in the protected field. R640 ships with a verifier for
  `arbor-proof`. Other services need their own issuer hooks and recipient slots.
  Verify old-value refusal at the issuer and withdrawal at the recipient.
  Rotate and reissue after withdrawal. Missing receipts leave the result unknown.
- **Recovery** handles managed identity generations. Fence the old copy first.
  Follow the [cold recovery procedure](arbor-offline.md#installation-and-custody).
  Keep `arbor-admin` and `arbor-explorer` available for outages.
