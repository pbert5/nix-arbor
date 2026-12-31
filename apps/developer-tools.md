# Gitea and Jenkins on R640

Gitea hosts repositories, issues, pull requests and project boards. Jenkins
runs and records builds that operators start. Each app is opt-in on
`r640-0` and uses its native sign-in and access controls.

| App | R640 loopback listeners | Persistent data | Source checkout |
| --- | --- | --- | --- |
| Gitea | HTTP 9480, Git SSH 9482 | `/var/lib/gitea` (includes SQLite, repositories and LFS) | `apps/pins/gitea` (v28.4.0) |
| Jenkins | HTTP and agent WebSocket 9481 | `/var/lib/jenkins` | `apps/pins/jenkins` (jenkins-2.580.3) |

The gitlinks provide optional upstream source checkouts. The services use
the packages in Nix Arbor's locked Nixpkgs and can build with both gitlinks
uninitialized. Initialize just the source you need with
`git submodule update --init --checkout apps/pins/gitea` or
`git submodule update --init --checkout apps/pins/jenkins`. When upgrading,
review upstream changes and advance the corresponding gitlink alongside the
package version. Keep live data and credentials outside these checkouts.

## Enable and connect

When authorized to deploy, add one or both options to
`config/machines/r640-0/configuration.nix`, review and commit the host change,
then follow the [R640 switch workflow](../docs/r640-switch.md).

```nix
arbor.apps.gitea.enable = true;
arbor.apps.jenkins.enable = true;
```

Use your existing authorized R640 SSH login. Run this on your workstation,
omitting any forward for a service you left disabled.

```sh
ssh -NT -o ExitOnForwardFailure=yes \
  -L 127.0.0.1:9480:127.0.0.1:9480 \
  -L 127.0.0.1:9481:127.0.0.1:9481 \
  -L 127.0.0.1:9482:127.0.0.1:9482 \
  ash@r640-0
```

Open <http://127.0.0.1:9480/> for Gitea or <http://127.0.0.1:9481/> for
Jenkins. Keep the tunnel running while you use the apps. Loopback is shared by
local processes on R640, so each app still requires authentication.

After activation, check each enabled unit with `systemctl status gitea` or
`systemctl status jenkins`. Use `ss -ltn` to confirm that the enabled ports
listen on R640's `127.0.0.1`. For startup errors use
`journalctl -u gitea -b` or `journalctl -u jenkins -b` locally. Treat bootstrap
output and logs that contain credentials as private.

## Set up Gitea

Once the service is active, create the first administrator on R640. Substitute
your username and email. The command prints a temporary password to your
terminal.

```sh
sudo -u gitea env GITEA_WORK_DIR=/var/lib/gitea GITEA_CUSTOM=/var/lib/gitea/custom \
  /run/current-system/sw/bin/gitea --config /var/lib/gitea/custom/conf/app.ini \
  admin user create --username arbor-admin --email admin@example.com \
  --admin --random-password --must-change-password=true
```

Sign in and change the temporary password. Use Site Administration to create
individual accounts, and give collaborators access through repository
permissions or organization teams. New repositories default to private.
Create a repository and use its Issues, Pull Requests and Projects tabs to
track work. Add a personal public key in Gitea to use its Git SSH clone URL
through the 9482 forward. Before accepting the first host key, compare the
fingerprint shown by the client with the public key fingerprint on R640.

## Set up Jenkins and run a first build

1. Read `/var/lib/jenkins/secrets/initialAdminPassword` on R640 with sudo in
   a private terminal. Use it in the setup wizard, create your own
   administrator and set the Jenkins URL to `http://127.0.0.1:9481/`.
   Install the Git, Pipeline, Folders and Matrix Authorization Strategy
   plugins. Before adding users, select **Project-based Matrix Authorization
   Strategy** under **Manage Jenkins → Security**. Keep Overall/Administer on
   your administrator account and leave self-signup off and anonymous
   permissions empty. Give collaborators Overall/Read and grant Job/Read and
   Job/Build where needed through the project or folder matrix.
2. Before adding jobs, set the built-in node's executor count to zero under
   **Manage Jenkins → Nodes**. Create an inbound WebSocket agent on a separate
   build machine or VM with Java, Git and any needed build tools. Use the
   command from the node's Jenkins page, substitute the forwarded loopback URL,
   and supply the agent secret using a protected file. Run the agent without
   administrative privileges, Docker socket access or access to personal files.
   For the build machine, forward ports 9480 and 9481 with the SSH command
   above using an authorized forwarding identity. Keep the SSH private key
   and the forwarding process under an account separate from the build agent.
3. Give a dedicated Gitea account read access to the target repository. Use a
   repository-read token with access to the private repo. Store the account
   name and token as a Jenkins **Username with password** credential in the
   job's folder, with the token in the password field.
4. Create a Jenkins Pipeline job with **Pipeline script from SCM**, choose
   Git, and use `http://127.0.0.1:9480/OWNER/REPO.git` with that credential.
   Select the intended branch and use the repo's `Jenkinsfile` with an
   explicit label for the separate agent. Leave build triggers empty. Choose
   **Build Now** and check that the build ran on the agent and checked out the
   expected Gitea revision.

These apps come up without preconfigured repositories, jobs, hooks or workers.
Keep agent secrets, tokens and user passwords in the appropriate credential
store. See [Gitea administration](https://docs.gitea.com/administration/command-line/)
and [Jenkins controller isolation](https://www.jenkins.io/doc/book/security/controller-isolation/).

## Back up and disable

Take a consistent backup of each enabled app's entire data directory, for
example with the service stopped. Protect the backup because the data
includes credentials and signing keys. Restore a backup with the matching
application version. A system rollback alone does not roll back app data.

To stop managing an app, turn its enable option off and follow the usual
authorized R640 switch workflow. The persistent data stays in place.
