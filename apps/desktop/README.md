# Desktop on R640

Choose **Desktop** in Homepage's Workspaces section. Starting a desktop
opens it in the same tab. Use Back to resume or stop your desktops. Each
option creates a separate disposable workspace per Authentik UID. Stopping a
desktop, disabling the option, an hour disconnected, or a service or host
restart discards its files. Save anything important before leaving.

- Members of `arbor-homepage` get three isolated options with two CPUs and
  3 GiB of RAM each. Docker networking is off, including internet access.
  Terminals, file managers and desktop applications run inside the container.
- Members who also have `authentik Admins` get three more options with six CPUs
  and 8 GiB each. An admin terminal can use `ssh -p 2222 USER@127.0.0.1` to
  reach R640 SSH over a fixed relay. Verify the host key and use an authorized
  account. No credentials, agent, home directory or Docker socket are shared.
- Admins can disable and re-enable each option independently. Disabling
  stops everyone using that option and discards their work after a warning.
  These settings persist across releases. The host allows 12 concurrent
  desktops including those starting up. Docker shares the host kernel.
  Use this for trusted Arbor users, not hostile tenants.

Xpra serves Xfce through its HTML5 client. Guacamole uses a separate
Tomcat and guacd network namespace, linked only to the session's TigerVNC
display. Selkies uses its native desktop and WebSocket streaming. Stay on
WebSocket mode. Direct WebRTC and WebTransport media ports cannot traverse
the isolated network. If a transport change disconnects the session, stop
and start that option. The proxies do not issue public sharing URLs.

## Deployment

On R640 as ash, initialize the three reviewed source pins in a fresh checkout.
Never run an update over a modified submodule. A clean release requires no
host activation on the existing web SSO installation.

```sh
git submodule update --init --depth 1 apps/pins/xpra-html5 apps/pins/selkies apps/pins/guacamole-client
tools/arbor/apps build desktop
tools/arbor/apps deploy desktop
tools/arbor/apps deploy homepage
tools/arbor/apps deploy nginx
tools/arbor/apps status desktop
tools/arbor/apps status web
```

Desktop is a separately selected user service. Its release checks ancestry,
builds browser assets from the Xpra and Selkies pins, checks published
image digests, runs Go tests and boots the three clients in disposable
namespaces. It checks a positive readiness response and rejects local
requests for application data. Only the nginx peer can supply outpost claims
through the Unix socket. Live sessions block upgrades. Let users save and
stop their desktops and retry. Use a forward revert for recovery.

Check the HTTPS login redirect without cookies. In separate signed-in
profiles, verify the regular and admin choices, launch and resume each
desktop, open a terminal with Ctrl+Alt+T, and confirm the second user
cannot see the first user's sessions. A browser periodically renews its
stream grant through the outpost. As with Homepage, revoke provider sessions
for prompt group removal and close tabs on shared devices.

Use `journalctl --user -u arbor-desktop.service` for broker failures.
The operator state is under `~/.local/state/arbor-desktop`. Container logs
can contain sensitive session information. Do not publish them.
