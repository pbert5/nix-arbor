# Hydrus Network on R640

On Homepage, open **Media Management → Image libraries**. Choose
[Hydrui](https://r640-0.arbor.home.arpa/hydrui/) for the web app or
[Hydrus Network](https://r640-0.arbor.home.arpa/hydrus/) for the desktop.
Both control the same library. Changes made in either are immediately shared.
One full Hydrus client
v700 runs in Docker. Ash and members of `authentik Admins` share its screen,
files and controls. Close the browser tab to disconnect. Using File → Exit
stops the client inside the desktop. To reopen it after exiting, run
`sudo systemctl restart docker-arbor-hydrus` on R640.

The existing R640 Homepage outpost handles sign-in and MFA. The host verifies
Ash's immutable UID against the existing email approval and verifies the built-in
administrator before provisioning `arbor-hydrus`. nginx checks the outpost's
exact administrator group or both the dedicated grant and Ash's username.
`arbor-administrators` and media groups alone do not qualify. Existing signed-in
users may need to sign out and back in to refresh claims. Close open desktop
connections before revoking access. Restart the service to disconnect everyone.

## How Hydrui connects

The switch installs [Hydrui v0.9.0](https://github.com/hydrui/hydrui/tree/v0.9.0)
beside the desktop in the same container. After the client opens a library,
including any password prompt on the desktop, the v700 startup integration
uses its API manager to create or reuse the full-access **Arbor Hydrui**
permission. Other keys and the saved listener settings are unchanged.
Each library has its own key. The running client listens only on container
loopback at port 45869. The web server reads its key from a private file in
container memory. There is no key to paste into a browser.

Hydrui runs in server mode behind the same Authentik grant as the desktop.
Its Unix socket is private to the gateway. A duplicate or limited permission
named **Arbor Hydrui** needs operator review in Hydrus before web access can
start. Deleting the managed permission causes it to be recreated at startup.
Revoke user access in Authentik instead. Exiting the desktop client also
disconnects Hydrui until the client restarts.

Only **Open in Photopea** sends selected files to the external editor via
[Live Messaging](https://www.photopea.com/api/live). Allow popups to use
that action. The editor never receives a gateway session or API key.

## Select a library

The default library persists in `/var/lib/arbor-hydrus/db`. It starts empty.
The container sees one directory at `/opt/hydrus/db`. Switching back restores
the original selection without copying data.

1. Close Hydrus on the source machine. Stop the R640 instance with
   `sudo systemctl stop docker-arbor-hydrus`. Keep an offline backup of the
   **whole database directory** and every external file store. Check the
   [migration guide](https://hydrusnetwork.github.io/hydrus/database_migration.html)
   and version compatibility before opening a copy. Hydrus can upgrade older
   databases on first open. Never open a newer database with an older client.
2. Mount a local disk at a stable path by UUID, with working SQLite locks.
   Use a complete library with its companion databases and `client_files`.
   Restore any relocated storage to the default layout first. Check read and
   write access for numeric UID/GID `1000:1000` without changing the originals.
   Never run two clients against one library.
3. Set the following in `config/machines/r640-0/configuration.nix`, using
   the actual mount point and directory. Choose the folder containing
   `client.db`, not the file. Use canonical paths without symlinks.

   ```nix
   arbor.apps.hydrus.library = {
     mount = "/mnt/hydrus";
     directory = "/mnt/hydrus/library-a/db";
   };
   ```

4. Build, review and commit the change. From the primary checkout on R640 run
   `tools/r640/switch --expected-head "$(git rev-parse HEAD)"`. A missing
   mount or missing database components stop startup. Once the disk is ready,
   run `sudo systemctl start docker-arbor-hydrus`. Check the expected library
   and a known file before importing anything. To switch again stop the service
   first, then select a different directory or remove the setting for the default.

## Verify a rollout

Check `tools/arbor/apps status web`, `systemctl status arbor-hydrus-grants docker-arbor-hydrus`
and `docker inspect -f '{{.Config.Image}} {{.State.Health.Status}} {{json .HostConfig.PortBindings}}' arbor-hydrus`.
Compare the image digest with `default.nix` and expect healthy with no published
ports. Confirm `docker exec arbor-hydrus supervisorctl status` shows both
`hydrui` and `hydrus` running. Run `apps/authentik/group-notes` and verify the
two notes in Authentik under **Directory → Groups**. Check both cards,
the Hydrui library, the desktop and its WebSocket in separate signed-in Ash and
`akadmin` profiles. Verify an ordinary Homepage user has neither card and receives
403 on both apps and their API or WebSocket requests. Anonymous visitors should reach sign-in.
