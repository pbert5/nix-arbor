# Registry administration broker

Run the opted-in daemon and its clients with the host's selected Registry runtime
source and `runtime.patch` applied, including any existing local issuer patch.
The daemon checks this at startup. The web process uses a private Unix socket.
Only the Registry service account can issue the additional daemon requests.
Keep the socket token and key directory inaccessible to the web process.
The web gateway must check authenticated identity, current groups, origin and
fresh approval. A username in the local message is for attribution only.

## Receipts and interrupted requests

Query `registry/outcome` with `{"requestId":"<original ID>"}` on the same node.
The daemon reserves IDs before writes under the Registry lock. A completed
response includes the saved public receipt when available. A missing ID means
the node has no evidence of this request. An unconfirmed response means the
caller must check the target before retrying. A service may have received a
write before its acknowledgement was lost. Never interpret an unknown outcome
as proof of failure. An accepted grant or rotation still needs independent
recipient or issuer evidence.

Private imports use a separate byte body after the newline-delimited request.
The actor and request ID go into the local journal. The import body never
goes there. An interrupted import may leave a pending source write. Check
credential status and the issuer before issuing a new request.

## Pairing and service verification

On a peer without the web portal, use the installed local command as the
Registry service account, for example

```sh
sudo -u arbor-registry arbor-pair-peer accept r640-0 eVolver
sudo -u arbor-registry arbor-pair-peer finish r640-0 eVolver
sudo -u arbor-registry arbor-pair-peer status r640-0 eVolver
```

The parent offers, the child accepts, the parent approves, the child finishes
and the parent confirms. Transfer each signed public object to the next
operator over an authenticated channel. Verify both identities, realm,
fingerprints and transport IDs independently. Compare final digests. The
child must sign before expiry. If confirmation was interrupted, get the
certificate from child status and confirm on the parent. Even an expired
approval removed from the pending view can match a timely certificate.
A signed approval cannot be revoked by closing a tab.

To admit service and endpoint metadata from the paired root, grant trust
on the receiving node. This verifies only records in the paired issuer's
service and endpoint namespaces, with its pinned key and matching realm.
It gives no graph authority, credentials, service login or network access.

```sh
sudo -u arbor-registry arbor-pair-peer trust-services r640-0 eVolver
sudo -u arbor-registry arbor-pair-peer resolve portal
sudo -u arbor-registry arbor-pair-peer withdraw-services r640-0 eVolver
```

The `suspend`, `resume` and `sever` actions take the same two identity arguments.
Each writes a signed decision on this node. Suspension disables service
admission, route requests, probes and credential delivery for the pair.
Resuming reinstates existing trust and valid grants. Severance is permanent
for the local certificate. Its history and reservation remain intact. These
operations leave transport configuration and the other node's policy in
place. Apply controls on both nodes for bilateral denial. Revoke outstanding
grants, invalidate old values at the issuer and check withdrawal receipts.
An unreachable peer or failed consumer stop can leave withdrawal unconfirmed.
Do not revert to an older daemon lacking these controls while relying on them.

## Lifecycle and expiry

The configured issuing bootstrap authority can revoke its own enrollment
approval or managed generation. Recovery requires the original approval,
a signed revocation and an independently authorized replacement. Stage the
new key on the intended node. Exchange only the public proposal and approvals,
synchronize the signed history, then activate there and check the fingerprint
and generation. Never use recovery to overwrite a local genesis or bring
two copies online.

A capability can include a UTC expiry. Reconciliation removes expired grants
from delegation and remembers the denial across local clock rollback.
Use synchronized clocks and the matching runtime on every participant.
Machine facts and configuration intent have separate signed wire families.
Older nodes may quarantine unsupported records. Intent publication does
not actuate a host.
