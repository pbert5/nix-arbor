# Homepage

Run `./arbor-app status` and `./arbor-app build` from this directory.
Edit homepage.nix, account.js and homepage.css here. Commit the intended changes to
Nix Arbor before using `./arbor-app deploy` on R640 as ash. This switches
only Homepage. Check `./arbor-app status` again and verify the front door.
Use a forward revert for intentional recovery. Preserve release links
and never bypass a failed history or health check. Run `./test-release`
for isolated tests. See [application releases](../README.md) for setup.

Keep host binding, allowed hosts, Authentik, widget credentials and
service hardening in NixOS. Changes to release.nix or those interfaces
require a system switch. Never put credentials into a Nix bundle.

## Make Homepage easy to scan

Give each section and destination a distinctive, vibrant accent and a unique,
recognizable icon. Carry the accent through the icon, title, edge and subtle
gradient. Keep labels readable, keyboard focus visible and similar links
(such as the two Git-annex hosts) easy to tell apart without relying on color.

Check both the built-in Homepage services and the signed-in cards created by
account.js. When adding or renaming a card, update its icon, homepage.css
palette and the browser fixture in test-account.cjs together. Verify desktop
and narrow layouts with the [isolated browser test](../../docs/portal.md#release-and-checks).
Keep cards and widget requests limited to the current user's gateway grants.
