#!/bin/sh
set -eu
# Keep the upstream client entrypoint and health check. The default image
# listens on all interfaces for X11 and passwordless VNC, even without -p.
echo '{"autoconnect":true,"resize":"scale"}' >/usr/share/novnc/defaults.json
echo '{"host":"","path":"websockify"}' >/usr/share/novnc/mandatory.json
sed -i '
  /^\[inet_http_server\]/,+1d
  /^\[program:hydrus\]/a priority=1100
  s/-listen tcp/-nolisten tcp/
  s/-SecurityTypes=None/-SecurityTypes=None -localhost/
  s|^command=sh /usr/bin/novnc_server .*|command=websockify --web=/usr/share/novnc --file-only --unix-listen=/gateway/desktop.sock --unix-listen-mode=0660 127.0.0.1:5900|
  /^\[program:fvwm\]/a user=hydrus
  /^\[program:hydrus\]/a stopwaitsecs=120
' /etc/supervisord.conf
exec /bin/sh /opt/hydrus/static/build_files/docker/client/entrypoint.sh
