# Checkout-local Arbor tools

Run the examples from the checkout root. From another directory, invoke the
script by its path, for example `/path/to/nix-arbor/tools/test/fast`. Each script
that uses the checkout resolves it from its own location. Use `--help` on any
entry point for its arguments.

In VS Code, open that checkout and choose **Tasks: Run Task**. Look for
`Arbor: …` tasks and start with the check, status, list, or preview action.
Switches and deletions have their own tasks. VS Code needs the same tools on
its `PATH` as the command-line entry points.

## Download from cloud storage

Run `rclone-tui` in a terminal, or `nix run .#rclone-tui` from the checkout.
**Connect** opens rclone's configuration wizard or renews an existing login.
On a headless server, answer **n** at the browser prompt and run the displayed
authorization command on a computer with a browser. Paste the result directly
into rclone's token prompt. The tool uses your normal rclone configuration.

In **Browse & download**, type to filter, press Enter to open a folder or
select a file, and Esc to go back. The first row selects the current folder's
contents. Review the destination, preview changes, then choose **Download now**.
The default skips existing files. **Update changed files** can replace local
edits. **Verify local copy** checks source files against the destination and
ignores extra local files. Press Ctrl-C during a copy to stop and run it again
to pick up missing files.

## Portable guest connection

[Arbor Connect](yggdrasil/README.md) sets up the two Yggdrasil identities and
Arbor Registry pairing on Windows or Linux without Nix.

## Environment and tests

| Command | Effect |
| --- | --- |
| `tools/env/status` | Read-only checkout and tool preflight. Add `--json` for machine-readable output. |
| `tools/env/setup` | Initialize direct submodules at their recorded revisions and check the dev shell. |
| `tools/env/check` | Validate the dev shell without running its shell hook. |
| `tools/env/shell` | Enter the dev shell. Use `tools/env/run COMMAND ARG` to run a command in it. |
| `tools/test/fast` | Run fast, host-independent checkout tests. |
| `tools/test/flake` | Run the normal `nix flake check` with lock-file writes disabled. |

See the [checkout test guide](test/README.md) for prerequisites and opt-in
Docker, VM, and other checks.

## Registry identities

Run `tools/arbor/registry/status` or `tools/arbor/registry/inspect eVolver`
from either host’s checkout for that host, or select eVolver remotely from r640-0. The [local Registry runbook](arbor/README.md#local-registry)
covers service checks, self-initialization, summaries and restart verification.

## GitHub runners

Run per-repository actions from `tools/github/runners/`. See the [runner guide](../docs/github-runners.md) for enrollment and operations.

## Deploy several machines

From the checkout, give one or more names separated by spaces.

```sh
tools/machines/deploy --check evolver t320-0
tools/machines/deploy evolver r640-0
```

`--check` evaluates the selected activation derivations without contacting
the machines. The live command verifies hosts and deploys the named machines
without asking for confirmation. The pinned deploy-rs builds remote targets
in parallel and activates them in order with rollback enabled. The hosts
need working root SSH and remote Nix builds. The root SSH preflight uses keys
already available to the invoking SSH client and fails before activation if
authentication fails. eVolver uses `root-evolver` and T320 uses `root@t320-0`
with R640's deployment key. The first T320 rollout needs to install that key
through the existing local switch. Desktop uses a separate
`t320-0-desktop` alias that this command does not select. Before including
T320, complete the [T320 operator checks](../config/machines/t320-0/README.md#operator-action-after-review-and-integration).
Deploy T320 only once the legacy NFS export and annex listener are no longer needed.

Including `r640-0` requires clean tracked files. The whole batch uses the
current commit. From another machine, R640’s primary checkout must match
that commit and allow the caller's key for `root@r640-0` activation. From
R640 itself, run in the primary checkout. The script checks the local
hostname and storage and builds R640 locally before starting remote
deployments. After the remote machines succeed, the local switch saves
rollback details and activates R640 in one sudo call if needed. Remote
machines may already be active if the local switch fails.
When deploying R640 and T320 together from R640 with private Homepage
enabled, the [identity bootstrap](../docs/identity.md) reverses that order.
It stages the T320 TLS files, switches R640 locally and checks the
sign-in redirect before activating the remote machines. If a remote fails,
R640 may already be active. Desktop recovery and canary configurations are excluded.

## Machine rebuilds

Run `check` on the target host or `remote-check` over SSH. For a build
without activation use `dry-run` or `remote-dry-run`. Use `switch` or
`remote-switch` to activate.

| Machine | Local entry point | Remote entry point |
| --- | --- | --- |
| `r640-0` | `tools/machines/r640-0/switch` | `tools/machines/r640-0/remote-switch` |
| `eVolver` | `tools/machines/evolver/switch` | `tools/machines/evolver/remote-switch` |

On `r640-0`, the switch guard requires the primary checkout and
its expected storage mounts. A dirty checkout triggers a warning, and local
switches use the working tree, including changes to tracked files. The remote
command uses SSH alias `r640-0` and requires the remote primary checkout to match
the invoking checkout's committed HEAD. It uses that committed revision and
its dry run builds on `r640-0`.

The eVolver remote command uses `root-evolver` and the invoking checkout's
flake. Its dry run builds the closure locally. Both remote commands rely on
the normal OpenSSH host-key checks when connecting.

## Windows private Yggdrasil guest

See the [Windows guest guide](yggdrasil/README.md) for identity, pinned peer,
peer status, SSH, and host authorization steps.

## SSH public grants and keypairs

```sh
tools/ssh/keys/list
tools/ssh/keys/find -- QUERY
tools/ssh/keys/preview-remove --host HOST --user USER --fingerprint SHA256:FINGERPRINT
```

The SSH commands use Python 3 and OpenSSH. The `keys/` commands use the
checkout's locked Nixpkgs for Python if it is missing from `PATH`.
`tools/ssh/add-key` needs Python on `PATH`. Listing and searching also use
Nix to evaluate the named sets. The inventory shows named public-key sets from
`config/access/default.nix` and extra public grants by host and user from
`config/access/extra-keys.json`.
Host configuration controls where named sets are granted. `tools/ssh/add-key`
adds public keys to the extra grants after review in the terminal. Removal
edits only the extra grants. Run `tools/ssh/keys/remove` in a terminal to
select and confirm interactively. To confirm an exact host, user, and full
fingerprint, pass those values to `tools/ssh/keys/remove` with `--yes`.

Use `tools/ssh/keys/generate --output PATH` in a terminal to create a local
Ed25519 keypair in an existing directory outside Git checkouts. OpenSSH prompts
for the passphrase and the tool refuses to overwrite either output file. Use
only the `.pub` file for grants. Bootstrap access with an already authorized
identity or console access to deploy the reviewed declaration. Verify the new
login from a separate session before retiring the old access. See the
[SSH operator guide](../docs/ssh.md) for aliases and identity provisioning.

## Codex and VS Code pins

```sh
tools/software/update/codex/preview --host r640-0
tools/software/update/vscode/preview --host desktoptoodle
```

Within either folder, `update --host HOST --revision NIXPKGS_SHA` takes a full
40-character upstream Nixpkgs commit and checks the resulting package version
before updating the checkout. Review and commit the flake diff before any
separate switch. The eVolver Codex update also requires `--allow-host-nixpkgs`
because it can change other packages and configurations that use the shared pin.

On `r640-0`, run `./tools/software/update/codex/auto` to find the latest Codex
package revision on Nixpkgs master and update the dedicated pin if the
package version is newer. After
review and commit, run `tools/software/update/codex/switch --host r640-0`
separately on `r640-0` from the canonical clean `main` checkout. For eVolver,
the same `switch --host eVolver` action invokes the local guarded system switch.

The VS Code update changes the nested AshDesktopApps unstable Nixpkgs input
shared by the optional editor and other unstable desktop apps. Desktop core
omits the editor. The Remote-SSH module on `r640-0` and `eVolver` supplies
compatibility libraries, and the desktop client supplies the remote runtime.
Run `tools/software/update/vscode/switch --host HOST` on the selected host to
build or refresh `result-vscode/bin/code` in the invoking checkout. Launch that
binary to use the selected pin with your existing profiles.

## Cleanup

- `tools/worktrees/preview` lists linked worktrees and explains what keeps
  them ineligible. Confirm a worktree is inactive before passing its exact
  path to `tools/worktrees/remove PATH`. Preview shell-escapes paths
  for Bash. In the VS Code prompt, enter the literal absolute path with its
  spaces, such as `/path/to/my worktree`. Apply rechecks eligibility and
  preserves branch refs. With a remote configured, the commit must be present
  in both local `main` and cached `origin/main`.
- `tools/store/list` lists registered Nix store paths, with likely smoke,
  test, and VM outputs first. Liveness is unknown. `tools/store/delete
  /nix/store/HASH-NAME` requests deletion of the exact path. The local Nix
  daemon checks roots and referrers at deletion time. If you pass multiple
  explicit paths on the command line, deletion can partially succeed. Deletion
  can also trigger daemon housekeeping of reserved GC space, stale root records,
  and unused store links.
