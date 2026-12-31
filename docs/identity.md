# Private HTTPS and sign-in

## Web application rollout

Run `tools/machines/deploy r640-0 t320-0` from the primary R640 checkout.
The normal switch starts HTTPS and Authentik automatically. The first
switch needs the existing private CA's public certificate and the two host
certificates and keys in the layout made by `scripts/arbor-identity-ca` at
`/home/ash/.arbor-identity`. The deployment tool stages only the T320 leaf
key, its certificate and the public CA in a root-only directory on T320 over
verified SSH. It switches R640 first and waits for the sign-in redirect.
Subsequent starts use the installed files under `/var/lib/arbor-identity`.
No Nix expression reads private keys. Keep the CA signing key offline.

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
credential, enrollment and recovery.

The default `arbor.services.identity.webSSO` profile puts Authentik in front of
Homepage, RomM, Grafana, Depot, Launcher and Munda. The switch provisions
providers and restricts each application to its group. Assign users explicitly
to `arbor-homepage`, `arbor-romm`, `arbor-grafana` and/or `arbor-warhammer`.
Existing application logins still apply. Depot profiles remain shared within
the permitted group. Review access before adding anyone. Munda's independent
Supabase endpoints are outside this web gateway.

The firewall blocks direct web ports including the LAN relay before container
port forwarding. Keep those rules active while the old Docker bindings exist.
Non-browser clients without an Authentik session may fail. Setting
`identity.homepageOnly = true` restores the earlier HTTP application routes
and direct access. Treat rollback as reopening access.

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

## Later native account migration

1. Preserve both current system generations, SSH access, service data, images
   and LAN relay state. Follow the Warhammer checkout's
   `docs/arbor-identity.md` for backups, profile ownership and loopback-only
   bindings. Audit Munda's independent Supabase endpoints and callbacks.
   Never assume a protected web page secures a separate database or API.
2. On R640, create the shared key once as root with
   `(umask 077; set -C; openssl rand -hex 32 > /var/lib/arbor-identity/depot-proxy-key)`.
   Prepare the files in [Authentik first install](authentik.md).
   Restrict access to the operator during enrollment. Keep Depot stopped
   until the new account bindings and gateway are ready.
3. Set both `arbor.services.identity.webSSO = false;` and `arbor.services.identity.homepageOnly = false;` in the R640 machine module.
   Evaluate and build the system before authorized activation. During the
   transition use R640 DNS exclusively on the test client. Complete the
   Authentik bootstrap, blueprint, application bindings and passkey steps.
   Check sign-in and recovery from separate sessions. Map only verified
   Authentik UIDs to the existing Depot profile UUIDs, then start the
   identity overlays. Verify the only web bindings are loopback 19099,
   19095 and 19097. Rotate the proxy key on both sides together and
   restart arbor-depot-key, nginx and the Depot API after rotation.
4. Follow [RomM preparation](../config/machines/t320-0/README.md#romm-sign-in-through-authentik)
   before setting the same options on T320. Restore dual DNS after both
   serve identical records. The old T320 dashboard redirects to Homepage
   on R640. Keep the T320 hostname in the R640 certificate for web SSO.
5. Test the apex, home, both machine names, apps and direct IPs from a
   tailnet device. Anonymous API requests must return 401 or 403. Browser
   navigation should redirect to sign-in. Check permitted and rejected
   groups, loss of Authentik, logout, profile isolation, backups and app
   recovery. Dashboard probes measure ingress availability, including
   redirects. Verify backend behavior separately. Revoke access before
   rollback because the previous deployments restore anonymous routes.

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
