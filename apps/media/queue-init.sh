#!/usr/bin/env bash
# Run as the original image entrypoint's user before s6 launches the app.
# Only replace the image defaults. Preserve manual queue settings on upgrade.
set -eu
if test -f /defaults/qBittorrent.conf; then
  mkdir -p /config/qBittorrent
  file=/config/qBittorrent/qBittorrent.conf
  if ! test -f "$file"; then
    cp /defaults/qBittorrent.conf "$file"
    if test "${ARBOR_OFFLINE:-}" = 1; then
      printf '%s\n' 'WebUI\LocalHostAuth=false' >>"$file"
    fi
  fi
  sed -i -E 's|^(Downloads\\SavePath=)/downloads/?$|\1/data/downloads/|;s|^(Session\\DefaultSavePath=)/downloads/?$|\1/data/downloads/|;s@^((Session|Downloads)\\TempPath=)/downloads/incomplete/?$@\1/data/downloads/incomplete/@' "$file"
else
  file=/config/sabnzbd.ini
  if ! test -f "$file"; then
    printf '%s\n' '[misc]' 'local_ranges = 100.64.0.0/10,' 'host_whitelist = sabnzbd.arbor.home.arpa,' \
      'download_dir = /data/downloads/incomplete' 'complete_dir = /data/downloads/complete' >"$file"
  fi
  sed -i -E '/^host_whitelist = /{ /sabnzbd\.arbor\.home\.arpa/!s/^host_whitelist = /host_whitelist = sabnzbd.arbor.home.arpa, /; }
    s|^local_ranges = ,$|local_ranges = 100.64.0.0/10,|
    /^local_ranges = /{ /100\.64\.0\.0\/10/!s|^local_ranges = |local_ranges = 100.64.0.0/10, |; }
    s|^download_dir = Downloads/incomplete$|download_dir = /data/downloads/incomplete|
    s|^complete_dir = Downloads/complete$|complete_dir = /data/downloads/complete|' "$file"
fi
exec /init
