# Application checkouts and releases

On R640 use the following commands from Nix Arbor as the Docker operator.

```sh
tools/arbor/arbor apps status
tools/arbor/apps build depot
tools/arbor/apps deploy depot
tools/arbor/apps deploy munda
tools/arbor/apps reconcile
```

Warhammer is the default target. Munda includes the launcher. The shared
release checkout is /mypool/code/warhammer. The parent command there is
`./tools/arbor-app deploy depot`. From its vendor/depot or vendor/mundamanager
submodule use `./tools/arbor-app deploy`. These commands use the same
Compose projects and existing credentials without a NixOS rebuild or sudo.
Treat Docker access as host administration. No permissions are granted here.

The private apps/pins/warhammer submodule records a reviewed release and provides
a development checkout. It is excluded from automatic updates. With access
to the private repositories, initialize it explicitly in a fresh checkout
with `git submodule update --init --checkout --recursive apps/pins/warhammer`.
Never put live secrets or runtime data there. Changes in that development
checkout do not automatically reach the shared checkout. Commit and review
component changes, pin them in Warhammer, then stage the release in the
shared checkout. Publish children before parents when authorized. To promote
that release, advance apps/pins/warhammer to its commit and commit the gitlink.

The normal operator-run tools/r640/switch calls reconcile after activation
and verification. A dirty shared checkout produces a warning and leaves live images untouched. Check, dry-run, raw nixos-rebuild and root activation do
not deploy Docker applications. Reconcile requires the exact committed
Arbor pin in the shared checkout. A newer checkout is left alone. A missing,
older or unrelated checkout blocks the app step. The system can already be
active when this happens. Resolve the discrepancy and rerun reconcile.
Manual build/deploy accepts descendants of the pin. Neither path pulls,
resets, edits the shared checkout or pushes. Use status to compare the pin,
checkout and actual image revisions. The Warhammer guard checks both parent
and vendor ancestry and saved release records. Use forward reverts for
recovery. Direct Docker access and edits to bind mounts bypass this guard.

Homepage and RomM retain their NixOS lifecycle. Run `tools/arbor/apps build
homepage` for the dashboard service list or `tools/arbor/apps build romm`
for the T320 Podman unit. Use status with either target for host ownership
and local service state. Neither command updates a container image. Authentik,
credentials, proxy policy, widget services, storage and databases remain
host-managed.

### Shared paths

Open apps/warhammer, apps/depot or apps/mundamanager for routine work on
R640. These links share one physical tree at /mypool/code/arbor-warhammer.
The historical /mypool/code/warhammer, /mypool/code/depot and
/mypool/code/mundamanager paths resolve to the same files. This keeps old
Codex sessions, linked worktrees and Docker mounts usable. The shared tree
stays outside the private home directory on its original filesystem.
Other hosts can use the optional gitlink for development. The legacy
Homepage and RomM files under config are relative compatibility symlinks.

Run `tools/arbor/test-apps` as a regular user for pin selection tests and
`apps/warhammer/tools/test-release-guard` for isolated release tests.
Both use disposable Git histories and no live Compose commands.
