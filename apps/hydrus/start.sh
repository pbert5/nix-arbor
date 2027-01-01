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
# Keep the API inside this network namespace, including after service edits.
controller=/opt/hydrus/hydrus/client/ClientController.py
pattern='^        services = \[ self.services_manager.GetService( service_key ) for service_key in ( CC.CLIENT_API_SERVICE_KEY, ) \]$'
test "$(grep -c "$pattern" "$controller")" = 1
sed -i "/$pattern/c\        from hydrus.client.ArborHydrui import local_api\n        services = [local_api(self, self.services_manager.GetService(CC.CLIENT_API_SERVICE_KEY))]" "$controller"
cat >>/etc/supervisord.conf <<'EOF'

[program:hydrui]
command=/bin/sh /web.sh
user=hydrus
autorestart=true
EOF
exec /bin/sh /opt/hydrus/static/build_files/docker/client/entrypoint.sh
