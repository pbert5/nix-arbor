#!/bin/sh
set -eu
umask 077
while [ ! -s /dev/shm/hydrui-key ]; do sleep 1; done
openssl rand -hex 32 > /dev/shm/hydrui-session
rm -f /web/hydrui.sock
umask 007
exec /hydrui-server -nogui -server-mode -no-auth -secure -listen= \
  -socket=/web/hydrui.sock -hydrus-url=http://127.0.0.1:45869 \
  -hydrus-api-key-file=/dev/shm/hydrui-key -secret-file=/dev/shm/hydrui-session
