# Homepage

Run `./arbor-app status` and `./arbor-app build` from this directory.
Edit homepage.nix and homepage.css here. Commit the intended changes to
Nix Arbor before using `./arbor-app deploy` on R640 as ash. This switches
only Homepage. Check `./arbor-app status` again and verify the front door.
Use a forward revert for intentional recovery. Preserve release links
and never bypass a failed history or health check. Run `./test-release`
for isolated tests. See [application releases](../README.md) for setup.

Keep host binding, allowed hosts, Authentik, widget credentials and
service hardening in NixOS. Changes to release.nix or those interfaces
require a system switch. Never put credentials into a Nix bundle.
