# Gitea and Jenkins on R640

Gitea hosts repositories, issues, pull requests and project boards. Jenkins
runs and records builds that operators start. The `r640-0` configuration
enables both apps. Each uses its native sign-in and access controls.
Sign in to both apps with your verified personal Authentik account.

| App module | R640 loopback listeners | Persistent data |
| --- | --- | --- |
| [Gitea](gitea/gitea.nix) | HTTP 9480, Git SSH 9482 | `/var/lib/gitea` (includes SQLite, repositories and LFS) |
| [Jenkins](jenkins/jenkins.nix) | HTTP and agent WebSocket 9481 | `/var/lib/jenkins` |

The modules use the packages from Nix Arbor's locked Nixpkgs. Review both
upstream release notes when updating that input.

## Connect

The enable options are set in `config/machines/r640-0/configuration.nix`.
Deploy configuration changes through the [R640 switch workflow](../docs/r640-switch.md).

Use your existing authorized R640 SSH login. Run this on your workstation.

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

## First sign-in

On first activation, Authentik provisions a private application and access
group for each service. It adds the pinned `ash` and `akadmin` administrators.
Both accounts must have their own [verified addresses](../docs/identity-enrollment.md#approve-native-sign-in)
to sign in. Provisioning requires the original verified owner `ash` and can
proceed while `akadmin` awaits independent verification. Never approve a
placeholder address or link one person's existing account to someone else.
The services read their individual client
credentials from systemd. Trust the same Arbor HTTPS certificate on your
workstation that you use for the Authentik portal.

1. Open Gitea through the tunnel and sign in to Authentik as `ash`. Gitea
   grants administration to its first user. Its Authentik policy admits only
   the original verified account during this step.
2. Open Jenkins through the tunnel, select **Log in**, and sign in to
   Authentik as `ash`. Confirm access to **Manage Jenkins**. Its authorization
   rules retain the admin grant for the original Authentik subject.
3. Before opening Gitea to `akadmin` and collaborators, confirm the original `ash` user already
   appears as an administrator in Gitea. In Authentik edit the
   **Arbor developer OIDC gitea** policy to remove the final
   `and request.user.uid == …` condition, keeping the owner comment, verified
   mail check, and application bindings. Restart Gitea so it can confirm the
   initial administrator is present before admitting other accounts. Grant
   individually verified accounts access through the `arbor-gitea` group,
   then use repository permissions or organization teams in Gitea.
4. For later Jenkins collaborators, grant individually verified accounts
   access through the `arbor-jenkins` group. Use Jenkins's project-based
   authorization to grant project permissions. Jenkins identifies each
   person by their Authentik subject.

After each rollout, test both administrators in separate browser profiles.
Check **Site Administration** in Gitea and **Manage Jenkins** in Jenkins.
Also check a verified collaborator has only ordinary access and an ungranted
account cannot sign in. Both clients use the OIDC `arbor_developer_roles`
claim. Authentik emits `arbor-developer-admin` only for the pinned, active
administrators with verified addresses and current direct grants. A normal
group of the same name grants nothing. Gitea synchronizes site administration
from this claim at sign-in. Review existing site administrators before
migration. Keep repository, team and Jenkins project permissions in their
respective apps. Revoke app sessions, keys and tokens separately on departure.

## Use Gitea

New repositories default to private.
Create a repository and use its Issues, Pull Requests and Projects tabs to
track work. Add a personal public key in Gitea to use its Git SSH clone URL
through the 9482 forward. Before accepting the first host key, compare the
fingerprint shown by the client with the public key fingerprint on R640.

## Set up Jenkins and run a first build

1. Install the Git, Pipeline and Folders plugins. Keep anonymous permissions
   empty. Grant collaborators Job/Read and Job/Build through the project or
   folder matrix where needed.
2. Leave the built-in node's executor count at zero. Create an inbound
   WebSocket agent on a separate build machine or VM with Java, Git, OpenSSH
   and any needed build tools. Use the
   command from the node's Jenkins page, substitute the forwarded loopback URL,
   and supply the agent secret using a protected file. Run the agent without
   administrative privileges, Docker socket access or access to personal files.
   For the build machine, forward ports 9480 and 9481 with the SSH command
   above using an authorized forwarding identity. Keep the SSH private key
   and the forwarding process under an account separate from the build agent.
3. Add a read-only SSH deploy key in the target Gitea repository. Store its
   private key as a Jenkins **SSH Username with private key** credential in
   the job's folder. Under **Manage Jenkins → Security**, use the Git host key
   verification setting to provide Gitea's verified SSH host keys for
   `[127.0.0.1]:9482` on the controller and agent.
4. Create a Jenkins Pipeline job with **Pipeline script from SCM**, choose
   Git, and use the repository's SSH clone URL through the 9482 tunnel with
   that credential. Forward 9482 from the build machine as well.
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
