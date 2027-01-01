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
release checkout is /mypool/code/arbor-warhammer. The parent command there is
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

### Homepage on R640

After one `tools/r640/switch` from a clean, committed Arbor checkout,
the new polkit rule grants ash passwordless restart of homepage-dashboard only.
The dashboard still runs as a sandboxed dynamic user. The activation
creates /var/lib/arbor-homepage and supplies the initial release.
Subsequent app releases need neither sudo nor a system rebuild.

```sh
tools/arbor/apps status homepage
tools/arbor/apps build homepage
tools/arbor/apps deploy homepage
tools/arbor/apps reconcile homepage
```

Use `./arbor-app` with the same verbs from apps/homepage. Build previews
the working tree. Deploy requires a clean commit and builds the Homepage
executable and all nine configuration files from that exact revision.
The release link in /var/lib/arbor-homepage selects a Nix store bundle.
The app resolves it once per start. A lock serializes releases. Unchanged
bundles need no restart. If the new service fails its health check the
tool selects the previous bundle and restarts it. Check status before
retrying. After an interrupted rollout, reconcile confirms a healthy
selection or restores the previous one and stops for inspection.
Keep the per-revision links in releases/ as Nix GC roots.

### Web services on R640 and T320

| Directory | Host | Standalone release |
| --- | --- | --- |
| apps/homepage | R640 | Dashboard executable and configuration |
| apps/grafana | R640 | Provisioning and dashboards from components/arbor-observability |
| apps/authentik | R640 | Docker server and worker together, same version only |
| apps/romm | T320 | Preloaded Podman image built from the same source revision |
| apps/nginx | Both | Generated nginx configuration, with the RomM SSO route required on T320 |

Use a clean Git checkout on the host. The initial authorized host switch
installs service wrappers, release storage and unit-specific polkit rules.
Run `tools/r640/switch` or `tools/machines/t320-0/switch` as ash with sudo
available for system activation. Follow the host's existing switch precautions.
Both wrappers reconcile enabled web apps after a clean switch. R640 then
reconciles Warhammer separately. After raw activation from an exact Git
revision, run reconciliation yourself. A path-only flake has no commit ID.

For routine releases as ash without sudo, replace nginx with any local target
or use web for the group. Inside each directory use the same verbs with
`./arbor-app`. Build previews the checkout. Deploy requires a clean commit.

```sh
tools/arbor/apps status web
tools/arbor/apps build nginx
tools/arbor/apps deploy nginx
tools/arbor/apps reconcile web
```

An explicit group deploy checks all apps under one lock before changing
selections. During a switch, reconciliation holds the same lock and checks
each app independently in /etc/arbor/web-apps order. It recovers interrupted
releases, continues after an app fails and reports incomplete apps at the end.
nginx tests the config in its service
sandbox before reloading and checks for new workers and the HTTPS login
redirect. Grafana checks dashboard JSON and database health. Verify affected
routes and rendered dashboards separately. On interruption, run
`tools/arbor/apps reconcile NAME` for the affected app before retrying the
group. Inspect status if recovery fails. Preserve the release links.

Deploy refuses older or unrelated commits. Reconcile keeps newer selections
and stops on unknown history. Use a forward revert commit to undo a change.
The guard applies within the installed host release version and checks
Git ancestry. Review pins for intentional content changes even on newer
commits. Direct container commands and older system generations without
these wrappers can bypass it.

Edit apps/authentik/image or apps/romm/image to pin a digest. Authentik
checks the OCI version. RomM checks the source label at container start and
never pulls. Confirm the digest is cached on T320 before deploying. A missing
image can interrupt RomM while the tool restores the old selection. Version
or source upgrades need a coordinated host change in apps/web-releases.nix,
database review and a new release history. System changes also include
listeners, firewall, certificates, credentials, identity provisioning,
database services, runtime packages and service permissions. Keep those
in the normal NixOS workflow. Old config/services paths remain symlinks.

### Desktop on R640

Open [Desktop](https://arbor.home.arpa/desktop/) from Homepage to try Xpra
HTML5, Selkies, or Apache Guacamole. See the [desktop release and access
guide](desktop/README.md) for the isolated and administrator profiles.

### Gitea and Jenkins on R640

[Set up private Git hosting, issue tracking and manual CI](developer-tools.md).
R640 enables both services through its NixOS configuration. Follow the R640
switch workflow for service configuration changes.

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

See [Arbor media on T320](media/README.md) for the independent, offline-by-default media release and recovery workflow.

### Homelable on R640

[Container networks and rollout](homelable/README.md) covers the Monitoring
workspace, private certificate enrollment, engine collectors and map updates.
