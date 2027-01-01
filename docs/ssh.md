# Arbor SSH operator guide

Arbor's transitional public SSH host catalog lives in
`config/env.nix`, under `arbor.environment.public.sshHosts`. Home Manager
projects that catalog into Ash's and Madeline's SSH configuration on managed
hosts. Ash also receives Home Manager's native `ssh-agent` user service on
`r640-0` and `desktoptoodle`; shell/session initialization exports
`SSH_AUTH_SOCK` for that service. The catalog contains routing facts, remote
users, and explicit identity-file paths; it does not contain private key
contents.

Public keys accepted by managed machines live in `config/access/default.nix`.
A machine opts into named public grants through
`arbor.access.authorizedKeySets`, or uses a narrowly scoped explicit grant
when the target account is outside the shared user module. eVolver explicitly
authorizes the r640 machine key for both `ash` and `root`; desktoptoodle
authorizes it for `ash`.

To add a public key interactively, enter the Arbor development shell and run:

```sh
./tools/ssh/add-key
```

Paste one public key, then press Enter to select all listed users or machines,
or enter comma-separated numbers to select specific ones. The tool shows the
key fingerprint and grants before asking to save. It records grants in
`config/access/extra-keys.json`; review and commit that file, then deploy the
configuration to each selected machine. Root is not included in the user menu.
Never paste a private key.

These are three separate pieces:

* the destination's `authorized_keys` contains a public key;
* the source user's runtime environment supplies the matching private identity;
* the SSH `Host` alias selects the endpoint, user, and identity.

The seven aliases in the current matrix are an explicit allowlist. Every entry
uses `IdentitiesOnly yes`, `IdentityAgent $SSH_AUTH_SOCK`,
`AddKeysToAgent no`, `ForwardAgent no`, and one exact path from the checked-in
allowlist under `/home/ash/.ssh/`; host assertions verify the catalog paths.
R640's Ash account also has a user-specific identity for `root@t320-0`,
described below. The agent service does not provision or load identities. Its
private runtime directory is managed by systemd. Before each start, the
service removes the configured socket pathname so a stale socket cannot prevent a
restart. Explicitly loaded keys expire after eight hours, and the lingering
user service is restarted every twelve hours. An operator or the runtime
identity owner must make the matching private key available and load it with
`ssh-add`.

The current source-side private identity paths are:

* `/home/ash/.ssh/deploy_rsa` for the operator/deployment identity;
* `/home/ash/.ssh/r640-0` for the dedicated r640 machine identity;
* `/home/ash/.ssh/arbor-r640-evolver-deployer` for T320 and eVolver from R640;
* `/home/ash/.ssh/arbor-r640-evolver-deployer-mldsa44` for T320 root from R640;
* `/home/ash/.ssh/cluster-leader-ed25519` for the desktoptoodle leader identity;
* `/home/ash/.ssh/bal-lab-glbrc-ed25519` for BAL Lab.

The first path is present on the current operator workstation. The other
paths must be provisioned by the runtime identity/secrets owner with owner-only
permissions; none is generated or committed by this repository. In
particular, BAL Lab remains the historical manually enrolled
`bal-lab-glbrc-org-access` identity from Flake Devbox.

Inspect effective routing and identity selection with:

```sh
ssh -G <alias>
```

For a bounded local diagnostic (it never connects), run:

```sh
arbor-ssh-diagnose <alias>
```

It reports the session socket, agent listing, and selected public
configuration fields. It does not print key contents or provision credentials.

This should show the intended `hostname`, `user`, `identityfile`,
`identitiesonly`, `addkeystoagent no`, and `forwardagent false`. Do not disable
host-key verification. No stable host fingerprints are currently recorded in
the declarative catalog, so Arbor retains OpenSSH's default known-hosts
verification rather than inventing fingerprints. Recording verified
fingerprints remains security debt for a future operator-led enrollment.
To add an alias,
first establish its stable endpoint and target-side public-key grant, then add
one catalog entry with an explicit identity where needed and add the matching
runtime provisioning record. Registry endpoint metadata may replace the
transitional static addresses later; it must not silently broaden grants.

## Mosh on r640-0

Mosh is available on `r640-0` for mobile clients such as Termius. Use SSH to
bootstrap and authenticate as `ash`, for example
`ash@<r640-0 Tailscale address>`; Mosh traffic then uses UDP ports `60000-61000`
on `tailscale0` only. Keep `tmux` available above Mosh when processes or shell
work should persist independently of the client connection.

### Manage tmux with `mox`

In Ash's shell on `r640-0`, run `mox` to attach to or create the `main`
session. Run `mox -h` for the full command list.

- `mox reset` reloads the tmux configuration and redraws attached terminals.
  Running programs and panes stay open. Changes to Zsh startup files take
  effect when you open a fresh shell.
- `mox refresh` redraws the terminals when the display looks wrong.
- `mox list` shows sessions. `mox open work` opens a named session.
- `mox clients` shows the attached terminals. Run `mox detach /dev/pts/12`
  with the terminal you want to disconnect. Its session keeps running.

You can also run `./tools/mox -h` directly from the checkout.

## T320 static access

The `t320-0` alias selects historical Tailscale endpoint `100.97.17.20` and
the R640 Ed25519 key `/home/ash/.ssh/arbor-r640-evolver-deployer`.
Desktop uses `t320-0-desktop` with `/home/ash/.ssh/cluster-leader-ed25519`.
T320 authorizes both public keys for Ash.
From Ash's shell on R640, `root@t320-0` selects
`/home/ash/.ssh/arbor-r640-evolver-deployer-mldsa44` for hybrid
ML-DSA/Ed25519 authentication and requires ML-KEM/X25519 key exchange.
T320's root grant already includes the matching public key.
Activate the T320 configuration locally before relying on root SSH for
deployment. Run the following from R640 as Ash after activating both hosts.

```sh
ssh -v -o BatchMode=yes -o StrictHostKeyChecking=yes root@t320-0 id -un
```

The command should print `root`. The debug output should show
`mlkem768x25519-sha256` as the key exchange and `ssh-mldsa44-ed25519`
as the accepted user key type.

These routes use the shared static catalog without Registry. Source identities
and Tailscale reachability must already exist.
Laptop Toodle has no verified source identity/route in the inspected sources.
See [the T320 migration notes](../config/machines/t320-0/README.md) for the
unresolved laptop and historical NFS dependencies before activation.
