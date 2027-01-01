# R640 NixOS switch operator

`./tools/r640/switch` activates only the `r640-0` output from this exact
checkout. Run it on `r640-0` using the operator's normal SSH and sudo access.
Follow the [default deployment rule](../AGENTS.md#deploy-requested-changes-by-default).
After activation, check the selected releases with `tools/arbor/apps status web`
and `tools/arbor/apps status`, then verify the affected routes.

Before any mode continues, the script requires the canonical primary checkout
at `/home/ash/documents/nix-arbor`, the matching NixOS hostname, the expected
flake output, mounted `/mypool`, the imported `mypool` ZFS pool, and the
existing Docker/build directories. Any branch or detached HEAD works. Local
commands use the working tree and warn when it is dirty. An explicit
`--expected-head` uses the matching committed revision.

```sh
./tools/r640/switch --check
./tools/r640/switch --dry-run
./tools/r640/switch
```

When the selected revision publishes Homelable, preflight verifies the installed
`/var/lib/arbor-identity/fullchain.pem` against the local `ca.pem` and the
configured Homelable hostname using that revision’s OpenSSL. A missing or
invalid certificate blocks both `--check` and activation before sudo. Follow
[the enrollment procedure](../apps/homelable/README.md) and rerun `--check`.
A dry run warns and still builds the system, including OpenSSL.

`--check` runs preflight only. `--dry-run` builds the exact system closure but
does not prompt for sudo or activate it. After checking the local hostname
and storage, activation uses a single sudo call if needed. The privileged
shell records the active, booted, and profile system paths, available system
generations, and rollback command under `/var/lib/nix-arbor-r640-switch/`,
then runs `nixos-rebuild switch`.

After activation, it reports the installed `codex --version`. To roll back,
use the exact command printed by the script, normally:

```sh
sudo nixos-rebuild switch --rollback --flake /home/ash/documents/nix-arbor#r640-0
```

The script also checks the `codex-switch` executable with its supported
read-only `--help` command and verifies it resolves to the pinned NixOS package
path/version. `codex-switch` does not provide a `--version` option.

The flake pins a separate Nixpkgs revision for Codex only, so this refresh does
not update unrelated host package inputs. Do not run `nix flake update` as part
of this operator step.
