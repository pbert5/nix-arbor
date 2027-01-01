# Attended Arbor canaries

These steps require separate live authorization, an agreed maintenance window, an operator at each affected host, a tested independent management route and a named recovery custodian. No step here grants deployment or credential authority. Keep #16 open for the resulting evidence.

1. **Before every change** confirm the published, independently fetchable revision tuple and approved closure. Record the currently running generation, service account ownership and prior rollback target. Test console access and a second management session. Compare the current realm, identity, generation, signing fingerprint and transport ID directly on each host with independent approved records. Stop on any mismatch. Take a quiescent encrypted backup and verify independent custody and rollback readiness using [the recovery procedure](arbor-offline.md).
2. **#11** uses desktoptoodle for a disposable local credential only. Commission and unseal under attended custody. Test the one allowlisted service, reject an unrelated unit, rotate, invalidate the old value at the disposable issuer, withdraw and verify removal. Check journal and command-line redaction without printing samples. Preserve existing management credentials throughout.
3. **#12 and #13** coordinate r640-0 and eVolver. Freeze writes, stop both service layouts before migrating users, and check state directory owners, socket modes, token continuity, identities and transport pins before resuming. Use the [paired-root checklist](registry-root-pair.md) with two independent approvals and a private mailbox. Verify one agreed digest and no grant, then stop the mailbox. Confirm both management sessions and signed bidirectional convergence. Use one short-lived disposable grant to the approved slot. Confirm service authentication and the signed receipt, then revoke and verify withdrawal, expiry and old-value refusal. Record any missing receipt as unknown.
4. **#15** rehearses recovery on an isolated target with the original fenced and no duplicate identity online. Reject stale or modified bundles, check latest signing and retirement history, explicitly unseal and reauthenticate, and verify clocks, source versions, service denials, approved access and peer fingerprints before reconnecting. Never reconnect the retired copy.
5. **Abort and rollback** on loss of management access, unexpected authority or membership, drift, missing custody, failed withdrawal or invalidation, exposure, unreliable time or an unverifiable receipt. Fence affected services and revoke and rotate at the issuer where authorized. Preserve diagnostic metadata only. Restore the matched prior units, permissions, routes and compatible state as described in the recovery procedure. Verify the original access paths, service status and both identities. Record residual exposure and leave the live gate open until an authorized operator verifies the postchecks.

## R640 deployment gate

The R640 profile is present when the selected components expose
`nixosModules.arborBaoDelivery`. A build using the old pins can still run
the legacy participant. Verify the exact candidate with the
[reproduction commands](arbor-offline.md) before any switch. Only R640
selects local Bao. A real switch commissions the new vault. Subsequent boots
reopen it automatically. No peer enrollment or service grant runs at boot. Ash keeps full wheel sudo and joins
`arbor-operators`. No other account gains adapter access from this profile.

Only the legacy single-account layout requires an attended migration.
Both daemons ran as `arbor-registry`, with runtime directories mode 0755
and a 0600 token. Both historical and canary state exist. Leave the
historical directories alone. The changed component also changes eVolver's
evaluated service contract. Do not activate it as part of this procedure.

From the primary checkout on R640, set `REV` to the reviewed, deployable
root commit. Confirm the approved pins and clean tree, then run in Bash.

```bash
set -euo pipefail
test "$(git rev-parse HEAD)" = "$REV"
test -z "$(git status --porcelain)"
tools/r640/switch --expected-head "$REV" --dry-run
test "$(nix eval --json .#nixosConfigurations.r640-0.config.cluster.baoDelivery.enable)" = true
tools/arbor/registry/status r640-0
tools/arbor/registry/inspect r640-0
tools/arbor/registry/summary r640-0
systemctl show arbor-registry{,-transport}.service -p User -p Group -p StateDirectory
sudo stat -c '%n %U:%G %a' /var/lib/arbor-registry{,-transport}-canary-v1 \
  /run/arbor-registry{,-transport} /run/arbor-registry/socket-token
test "$(wc -l < /proc/swaps)" = 1
```

Compare the public identity, realm, generation, transport peer and counts
with independent records. Inspect any existing Bao or delivery state before
the change. Confirm a private management session, independent console,
prior generation, current advisory review and disabled swap. The reviewed
x86_64 release pins [OpenBao 2.7.4](https://github.com/openbao/openbao/releases/tag/v2.7.4)
with Raft and mlock disabled. The private network namespace isolates its
unencrypted loopback API. Never join another service to that namespace.

If the transport already runs as `arbor-registry-transport` and both
runtime directories are 0750, skip the legacy migration. Run
`tools/r640/switch --expected-head "$REV"` and check
[automatic setup](#automatic-openbao-setup).

**Legacy layout only.** Freeze writers. With both service layouts accounted for, stop the running
Registry and transport, verify both are inactive and take a quiescent,
independently verified encrypted backup under [the recovery procedure](arbor-offline.md).
Do not proceed on a partial stop, unexpected owners, unverified backup or
access drift. The attended operator then runs
`tools/r640/switch --expected-head "$REV"`. The guarded switch may also
reconcile applications. Check its full output and saved rollback note.
Recheck status, inspect, summary and stat. Require unchanged identities and
counts, 0700 state directories, a separate `arbor-registry-transport` owner
for transport state and daemon, 0750 runtime directories and the default
0640 token with group `arbor-registry`. Both listen and bootstrap lists must
remain empty. On failure fence both daemons and follow
[the ownership reversal steps](registry-root-pair.md). Do not start old
binaries on migrated state or initialize an identity to fix an error.

## Automatic OpenBao setup

On R640, a real NixOS switch starts `arbor-bao-bootstrap.service` even
on an unchanged generation. No separate key generation, enrollment or
operator input is needed. A build, dry run, boot or ordinary service restart
cannot initialize a new vault. After successful setup, service restarts and
boots automatically unseal the same vault. Already commissioned manual
installations retain their existing custody. Unseal those with the existing
custodians before switching.

The switch checks for `ready` before application reconciliation. It initializes
only an empty instance, configures KV and scoped AppRoles and revokes the
initial root token. A new installation uses a 2-of-3 quorum. All three shares
are held in a single root-only envelope at
`/var/lib/arbor-bao-custody/vault.cred`, encrypted with the
[systemd host key](https://www.freedesktop.org/software/systemd/man/latest/systemd-creds.html).
The host has no usable TPM. Root access or a disk image containing the
envelope, machine identity and host key grants access to the quorum.
Treat these as sensitive. Keep swap disabled. No private material belongs
in Git, the Nix store, browser, service logs or command arguments.

### Recovery copies

Independently encrypted recovery shares allow recovery if the host key or
disk is lost. Export them before relying on cold recovery. This is optional
for switching. Three custodians each keep their own age identity off-host.
Supply their distinct public recipients from a trusted console.

```bash
sudo arbor-bao-export-custody "$SHARE1_PUBLIC" "$SHARE2_PUBLIC" "$SHARE3_PUBLIC"
```

Transfer each numbered file in the printed directory under `/run` to its
corresponding recipient. Each custodian should verify decryption off-host.
Exclude `/var/lib/systemd/credential.secret`, `/var/lib/arbor-bao-custody`
and `/run` from the normal encrypted data backup. Preserve the host-custody
marker alongside the backed-up local state. For recovery on a different host,
fence the original node and restore the matched cold backup offline. Have
two custodians unseal the restored instance via `arbor-bao-local unseal`.
Verify its identity and health before moving the old host-custody marker
out of the restored state under administrator control. This returns the
restored node to attended custody. Do not initialize a replacement vault.

### If setup stops

Check `systemctl status arbor-bao-bootstrap` and `sudo arbor-bao-local health`.
Never discard a marker, replace an envelope or rerun initialization to clear
an error. If initial encryption failed, keep the machine running. The response
is temporarily in `/run/arbor-bao-local/initial-response` on root-only tmpfs.
Fix the storage or host credential error and switch again. The service resumes
from that response or the encrypted envelope. A partially completed bootstrap
can retain the encrypted temporary token until successful revocation.
If the response was lost before encryption or revocation is uncertain, stop
and investigate. No automatic operation can recover an init response lost
between server commit and local receipt. Missing, mismatched or corrupt
custody on a managed node requires restoration from known good material.

## Attended Bao commissioning

This alternative is for manually managed installations. The normal R640
switch already handles commissioning. Never run the following initialization
commands against a switch-managed instance.

Use a private, unrecorded console. Check `sudo arbor-bao-local health`.
An existing or ambiguous installation requires recovery. Initialize only
after confirming the local Raft store is genuinely new and health is
`absent`. Before initialization, establish three independent custodians
and a separate temporary bootstrap operator. Each generates and keeps an
age identity on their own trusted device. Verify each public recipient
over an authenticated independent channel. Neither private keys nor
unsealed material belong in the checkout, dashboard, logs or backups.

Supply the four **public** age recipients in that order. The following
command verifies that /run is tmpfs and swap is disabled, then initializes
once. It temporarily holds the combined response in a root-only 0600 file
under /run/arbor-bao-custody while encrypting separate envelopes. After
all four envelopes are written, the helper unlinks the response. Restrict
root access throughout. Never capture /run in a backup or support bundle.
Each custodian must receive their envelope before reboot.

```bash
sudo arbor-bao-init-custody "$SHARE1_PUBLIC" "$SHARE2_PUBLIC" "$SHARE3_PUBLIC" "$BOOTSTRAP_PUBLIC"
sudo arbor-bao-local health
```

For an interrupted encryption pass, keep the system running and protect
the private directory. Verify the original public keys in `recipients` and
resolve the output error. Run `sudo arbor-bao-init-custody --resume`
to encrypt the same response to the original recipients. This mode never
calls init. The helper ignores HUP, INT and TERM while waiting for init.
It cannot guarantee recovery after SIGKILL, loss of power, reboot, a failed
write or loss of the response between server commit and local receipt.
If the response is missing or incomplete and all envelopes are not already
available, fence the installation and escalate to custodians. Never
initialize again.

Expect `sealed`. Transfer each of `share-1.age`, `share-2.age`,
`share-3.age` and `bootstrap.age` from `/run/arbor-bao-custody/` only to
its assigned recipient using the agreed private channel. Have each verify
decryption off-host, for example `age -d -i "$KEY" share-1.age >/dev/null`.
Do not upload identities to the host. Two custodians each run
`sudo arbor-bao-local unseal` on the trusted console and enter their own
share at the hidden prompt. Wait for health `initialized` and the Raft
leader. For bootstrap only, the temporary custodian runs this in a private
root Bash session after `sudo -i`, with no session recording or tracing.

```bash
set +x
ulimit -c 0
unset bootstrap_token
read -r -s -p 'Temporary bootstrap token: ' bootstrap_token
printf '\n'
printf '%s' "$bootstrap_token" | arbor-bao-local bootstrap 3<&0 </dev/null
unset bootstrap_token
arbor-bao-local health
```

Require `ready`. The helper checks AppRole operations and revokes the
bootstrap token. Destroy temporary bootstrap custody after confirming
success. If interrupted, verify identity and commissioning state with
custodians before resuming bootstrap. Never reinitialize. Future restarts
require only two unseal shares. Keep the shares outside the system and
recovery exports.

## Local proof slot

The independent clock check observes UTC with chronyd in query-only mode
against [Cloudflare](https://developers.cloudflare.com/time-services/nts/)
and [Netnod](https://www.netnod.se/netnod-time/how-to-use-nts). Verify
outbound NTS key exchange and NTP access. The check requires both samples
within five seconds and runs every five minutes. Failure removes the
witness and the component rejects one older than 900 seconds. Never touch
the witness manually.

The Registry daemon and local delivery broker on R640 share a small patch
against Registry `4729ef2`. Local credentials can be issued before pairing.
Publishing still requires an authorized route and signed grant. The
`arbor-proof` alias alone uses the local service verifier. It installs an
Argon2id verifier, authenticates the new value and checks that the previous
one fails before reporting verified. Preserve /var/lib/arbor-bao-proof
alongside the other protected state during cold backup and recovery.

For a real service, select a reviewed fixed executable in the host profile,
for example `arbor.bao.issuerHooks.example = myServiceIssuer;`. Implement
the Registry modules/delivery.md issuer contract including old-value
refusal, version checks, idempotent retries and no secret output. A missing
hook leaves rotation unverified. A failed hook remains pending. Neither
the proof service nor a manual confirmation establishes invalidation at
an unrelated issuer.

### Local rotation and delivery rehearsal

Only use this procedure for a previously unused proof alias and slot.
In Admin, generate a local credential named `arbor-proof`. Confirm version
one with no pending rotation. In a private root Bash session run the
following commands to project that exact version for five minutes.

```bash
set +x
set -euo pipefail
umask 077
ulimit -c 0
systemctl start arbor-clock
test -f /run/arbor-clock/trusted
record=/var/lib/arbor-bao-proof/verifier.json
source_id=$(jq -er .source "$record")
verifier=$(jq -er '.["arbor-proof"]' /etc/arbor-issuer-hooks.json)
read_proof() { arbor-bao-local read "$source_id" "$1" 3>&1 >/dev/null; }
deliver_proof() {
  read_proof "$1" | arbor-bao-local deliver arbor-bao-proof "$(($1-1))" \
    "send$1" "$(( $(date +%s) + 300 ))" 3<&0
  systemctl is-active arbor-bao-proof
}
deliver_proof 1
```

Use Admin to rotate the same credential. Confirm version two with no
pending rotation, then check both values, deliver the replacement and
withdraw the slot from the same private session.

```bash
read_proof 1 | "$verifier" check && exit 1
test "${PIPESTATUS[*]}" = "0 1"
read_proof 2 | "$verifier" check
deliver_proof 2
arbor-bao-local disable arbor-bao-proof 2 withdraw
test "$(systemctl is-active arbor-bao-proof)" = inactive
test ! -e /run/arbor-bao-local/live-arbor-bao-proof
```

Withdrawal stops the consumer. It does not erase the local source or its
verifier. On failure, fence the proof service and inspect
`arbor-bao-local binding arbor-bao-proof` before retrying withdrawal.
