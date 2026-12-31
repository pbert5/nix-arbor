#!/usr/bin/env bash
# Isolate the root-only directory, ownership checks and worker in a fixture.
set -euo pipefail
mkdir -m 0700 stage
cd stage
sed -e '/^\[\[ $(hostname/d' -e '/^cd /d' \
    -e "s/0:0:/$(id -u):$(id -g):/g" "$1" > stage.sh
docker() { printf 'worker starting\nARBOR_SECRET=%s\n' "$fixture"; }
export -f docker
export fixture=0123456789abcdef0123456789abcdef
bash stage.sh >log
test "$(cat grafana-oidc-secret)" = "$fixture"
! grep -q "$fixture" log
before=$(stat -c %i grafana-oidc-secret)
bash stage.sh
test "$(stat -c %i grafana-oidc-secret)" = "$before"
export fixture=abcdef0123456789abcdef0123456789
if bash stage.sh; then exit 1; fi
test "$(cat grafana-oidc-secret)" = 0123456789abcdef0123456789abcdef
mv grafana-oidc-secret old
ln -s old grafana-oidc-secret
if bash stage.sh; then exit 1; fi
