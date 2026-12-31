# Arbor identity recovery

## Encrypted backups

R640's normal switch prepares local backup storage on `mypool` and enables
the backup and restore timers. The first backup creates a dedicated root-only
age key at `/var/lib/arbor-identity/backup-policy/drill.agekey`. It leaves
that key in place on later runs. It requires recovery of the original key
if it detects prior initialization or existing ciphertext without the key.
The archive directory is `/mypool/arbor-authentik-backup`. It contains
the encrypted PostgreSQL dump, Authentik's mounted `data/`, the original
database and application environment files, and the active image references.
The normal schedule runs daily at 02:30 local time and keeps 35 days of
successful local archives.

Configure off-host custody before relying on the backup for full host loss.

1. Mount independent storage at `/mnt/arbor-identity-backup`. Use storage
   recoverable when R640 is gone, with POSIX permissions and hard-link support.
   The service checks that this path is a mount point. As root, create its
   archive directory after mounting it.

   ```sh
   install -d -m 0700 -o root -g root /mnt/arbor-identity-backup/archives
   ```

2. On a trusted offline device, use `age-keygen -o arbor-identity-recovery.agekey`.
   Preserve the private key offline. Obtain the public recipient using
   `age-keygen -y arbor-identity-recovery.agekey`. Install that one public
   recipient as the root-owned mode 0600 file
   `/var/lib/arbor-identity/backup-policy/offline-recipient` on R640.
   Subsequent backups are encrypted to both identities and copied to the
   mounted off-host storage. Keep backup and TLS signing keys separate.
3. Run the two oneshots and verify both results before relying on the schedule.

   ```sh
   sudo systemctl start arbor-authentik-backup.service
   sudo systemctl start arbor-authentik-restore-drill.service
   sudo journalctl -u arbor-authentik-backup -u arbor-authentik-restore-drill -n 30
   ```

   The isolated drill replays the archive into a fresh PostgreSQL 16 database
   with a private Unix socket. It checks the Authentik administrator,
   authentication flow and application records, matches the two database
   passwords and checks the application secret. The weekly drill runs Sunday
   at 03:30 local time. Both timers also run shortly after activation and
   catch up after missed calendar runs. Allocate enough space in `/run` for
   the database replay and temporary plaintext files. Verify the first
   off-host archive with the offline key and arrange independent retention.

PostgreSQL provides a consistent database snapshot during normal writes.
For an upgrade or other planned maintenance, pause Authentik clients and
writes before taking the backup so filesystem assets and database references
stay consistent. Preserve the pre-change image references and a copy of the
successful archive. Backup ciphertext excludes CA material, leaf keys and
the first-install credential. Keep existing machine, app, and CA recovery
material in their established separate custody.

The Grafana **Sign-in and recovery** dashboard shows HTTPS readiness, backup
mount and age, off-host copy status, last successful isolated restore, and
private TLS expiry.
The alerting rules run in local Prometheus and Alertmanager. During an
Authentik outage, inspect monitoring and logs from your authorized SSH
session. Current local Alertmanager rules have no outbound receiver.

## Renew leaf certificates

Both hosts prepare a CSR and an extension file under
`/var/lib/arbor-identity/renewal/` 45 days before leaf expiry. The root
signing key stays offline. The scheduled service reports a failure on a
rejected certificate and retries hourly. Use
`sudo systemctl start arbor-identity-renew.service` to try a staged renewal
immediately.

1. Take each host's `request.pem` and `extensions.cnf` by the trusted
   operator channel. On the offline signer, use
   `openssl req -in request.pem -noout -verify -text` to inspect the CSR.
   Confirm the host and its current DNS names, verify the extension file
   contains that exact list, and use the Arbor CA already trusted by the
   clients. Confirm the issuer has more than 180 days remaining.

   ```sh
   openssl x509 -req -in request.pem -CA ca.pem -CAkey signing-key.pem \
     -passin file:signing-password -days 180 -sha256 \
     -extfile extensions.cnf -out signed.pem
   ```
2. Deliver the signed public leaf back to the corresponding host and stage
   it as root via a rename on the same filesystem.

   ```sh
   cd /var/lib/arbor-identity/renewal
   install -m 0600 /path/to/signed.pem signed.pem.new
   mv -T signed.pem.new signed.pem
   systemctl start arbor-identity-renew.service
   ```
3. The service verifies the existing CA, leaf key, names and new expiration
   before it atomically installs the certificate and reloads nginx. Verify
   from a tailnet client using its current Arbor trust configuration. Check
   the Authentik origin, the Homepage redirect, and RomM on T320. If nginx
   rejects the reload, the service restores the preceding certificate and
   leaves the signed candidate available for diagnosis. Schedule issuer
   renewal separately before the existing root expires. If a leaf key is
   compromised, replace the key and reissue through an authorized maintenance
   window.

## Emergency administrator access

Keep authorized R640 SSH access and an independent Authentik administrator
factor in separate custody. This emergency path applies when Authentik
serves HTTPS and its database is functioning but administrators cannot
complete normal sign-in.

1. At a private R640 terminal open an authorized SSH session. Identify the
   existing emergency administrator, ordinarily `akadmin`. Issue a
   ten-minute key using the installed worker.

   ```sh
   sudo docker exec -it arbor-authentik-worker ak create_recovery_key 10 akadmin
   ```
2. Use the resulting `/recovery/use-token/…/` path once at
   `https://auth.arbor.home.arpa` in a disposable private browser session
   that already trusts the Arbor CA. Keep the link in your custody. Authentik
   service logs may include its path and remain administrator-only.
3. Verify access to the administration interface. Repair the administrator
   password or factor. In a second browser session, test a verified passkey
   and the Authentik password with a second factor. End the emergency session. Review the
   Authentik event record. If the link was disclosed, use an existing
   administrator session to invalidate it or wait for expiration before
   proceeding and inspect issued sessions.

A rehearsal on a disposable Authentik 2026.11.1 instance authenticated
`akadmin` in a clean client. Replaying the same token from a separate clean
client returned HTTP 404 and the session check stayed unauthorized.

## Recover after R640 failure

1. Fence the failed R640. Recover or re-enroll its authorized SSH and
   Tailscale identity as appropriate, and restore the Arbor DNS and ingress
   addresses from reviewed configuration. Validate the old node is absent
   before reusing its addresses. Keep existing fail-closed gateways on T320
   and clients. If the address must change, coordinate inventory, DNS,
   firewall and outpost settings on both hosts.
2. Choose the last known good archive from independent storage and confirm
   its provenance. Recover the offline age key for decryption on the
   replacement machine. Recover the R640 leaf key, fullchain and public CA
   separately and verify them against the original CA fingerprint. Restore
   the original machine, Grafana and application state from their own
   backups as required. Identify the matching reviewed Arbor revision and
   acquire the archived image digests through the normal trusted registry
   path.
3. Prepare Authentik state before enabling identity services on the
   replacement. Use a protected root session and a scratch directory on a
   protected filesystem or tmpfs sized for the entire archive. Authenticate
   the archive before extracting it. Perform the initial database restore
   with no network or published ports.

   ```bash
   set -euo pipefail
   umask 077
   state=/var/lib/arbor-identity
   install -d -m 0755 "$state"
   test ! -e "$state/authentik" && test ! -L "$state/authentik"
   # Replace these paths with the protected recovery inputs.
   age -d -i /run/recovery/offline.agekey /mnt/recovery/authentik-backup.tar.age \
     > /run/recovery/authentik.tar
   staging=$(mktemp -d "$state/.restore.XXXXXXXX")
   install -d -m 0700 "$staging/authentik"
   tar --numeric-owner -xf /run/recovery/authentik.tar -C "$staging/authentik"
   cd "$staging/authentik"
   test -s postgres.env && test -s authentik.env && test -d data
   chmod 0600 postgres.env authentik.env
   install -m 0600 /dev/null bootstrap.env
   install -d -m 0700 postgres
   db_image=$(sed -n '2p' images)
   [[ $db_image =~ ^docker\.io/library/postgres:16-[a-z0-9.-]+@sha256:[a-f0-9]{64}$ ]]
   docker run --detach --network none --name arbor-authentik-recovery-db \
     --env-file "$PWD/postgres.env" --env POSTGRES_DB=authentik \
     --env POSTGRES_USER=authentik \
     --mount "type=bind,source=$PWD/postgres,target=/var/lib/postgresql/data" "$db_image"
   trap 'docker rm -f arbor-authentik-recovery-db >/dev/null' EXIT
   ready=false
   for _ in {1..60}; do
     if docker exec arbor-authentik-recovery-db pg_isready -h 127.0.0.1 -U authentik -d authentik; then
       ready=true
       break
     fi
     sleep 2
   done
   "$ready"
   docker exec -i arbor-authentik-recovery-db pg_restore \
     --exit-on-error --single-transaction --no-owner -U authentik -d authentik < authentik.dump
   docker exec arbor-authentik-recovery-db psql -XAt -v ON_ERROR_STOP=1 \
     -U authentik -d authentik \
     -c "SELECT username FROM authentik_core_user WHERE username = 'akadmin' AND is_active;" |
     grep -qx akadmin
   docker stop arbor-authentik-recovery-db
   docker rm arbor-authentik-recovery-db
   trap - EXIT
   rm -- authentik.dump images
   # Leave first-install absent. Publish only into an empty live location.
   mv --no-clobber -T "$staging/authentik" "$state/authentik"
   test ! -e "$staging/authentik"
   rmdir "$staging"
   rm -- /run/recovery/authentik.tar
   ```
4. Check the restored TLS files and database before the normal
   `tools/r640/switch`. Expect existing client secrets and account membership.
   Check Authentik readiness, signed-out redirects, allowed and denied
   groups, an administrator's normal MFA, Grafana sign-in, and RomM sign-in
   before returning access to users. Remove temporary recovery inputs from
   the replacement under the operator's credential handling procedures.
5. Configure the new backup mount and drill identity, keep the offline
   recovery recipient, and produce and verify a new backup. Record archive
   time, restore duration and the identity checks in the operator handoff.

See [Authentik backup and restore](https://docs.goauthentik.io/sys-mgmt/ops/backup-restore)
and [upstream administrator recovery](https://docs.goauthentik.io/troubleshooting/login).
