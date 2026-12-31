#!/usr/bin/env bash
set -euo pipefail
mkdir -p enrollment-bin
export PATH="$PWD/enrollment-bin:$PATH"
printf '#!%s\necho r640-0\n' "$BASH" > enrollment-bin/hostname
cat > enrollment-bin/docker <<'MOCK'
#!/usr/bin/env bash
set -eu
touch called
[[ "$ARBOR_ACTION" == readiness && -z "$ARBOR_USERNAME" ]]
grep -qx fixture
echo 'noise'
echo 'ARBOR: readiness only'
MOCK
sed -i "1c#!$BASH" enrollment-bin/docker
chmod +x enrollment-bin/*
echo fixture > enrollment-worker
# Never trust caller-supplied action, target username or shell login environment.
export ARBOR_ACTION=invite ARBOR_USERNAME=ash USER=ash LOGNAME=ash
if bash "$1" enrollment-worker ash >/dev/null 2>&1; then exit 1; fi
if bash "$1" enrollment-worker </dev/null >/dev/null 2>&1; then exit 1; fi
test ! -e called
test "$(bash "$1" enrollment-worker --status)" = 'readiness only'
test -f called
