# Arbor applications

Use the canonical directories under apps. Keep legacy config symlinks pointing
here. For Homepage, Grafana, nginx, Authentik and RomM, run `./arbor-app status`
and `./arbor-app build` inside the app directory. Commit in Nix Arbor. Follow
the [default deployment rule](../AGENTS.md#deploy-requested-changes-by-default).
Unless the operator opts out or delays deployment, run `./arbor-app deploy`
as ash on the target host as soon as required checks and review pass.
Verify status and the affected route. Use `tools/arbor/apps reconcile web`
from the root after an authorized host activation. Check [README.md](README.md)
for host boundaries, image restrictions and recovery. Never move current by
hand or bypass history checks. Keep credentials out of builds and logs.

Run `apps/test-web`, `apps/homepage/test-release` and `tools/arbor/test-apps`
from the root when changing the workflow. For nginx run `apps/nginx/test-reload`
with the NixOS nginx binary as its argument. Check affected NixOS builds.

Warhammer, Depot and Munda have separate Git histories. Follow each checkout's
own guidance and use its `./tools/arbor-app`. Keep Docker Compose available.
