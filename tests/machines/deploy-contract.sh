#!/usr/bin/env bash
set -euo pipefail
# Machine selection must suffice without confirmation input.
exec </dev/null
root=$(cd "$(dirname "$0")/../.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" calls="$tmp/calls"
cat > "$tmp/nix" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$calls"
[[ $1 != build ]] || exit "${BUILD_RESULT:-0}"
exit "${NIX_RESULT:-0}"
MOCK
cat > "$tmp/ssh" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$calls"
case "$1" in
  -o)
    [[ $2 == BatchMode=yes && $4 == hostname && $5 == -s ]] || exit 1
    [[ $3 != "${ROOT_SSH_FAILURE:-}" ]] || exit 255
    case "$3" in
      root@root-evolver) echo eVolver ;;
      root@t320-0) echo "${HOST_RESULT:-t320-0}" ;;
      root@r640-0) echo r640-0 ;;
      *) exit 1 ;;
    esac
    ;;
  r640-0) [[ $2 == *"--check"* ]] ;;
  *) exit 1 ;;
esac
MOCK
cat > "$tmp/hostname" <<'MOCK'
#!/usr/bin/env bash
echo "${ORIGIN:-desktoptoodle}"
MOCK
chmod +x "$tmp/hostname"
chmod +x "$tmp/nix" "$tmp/ssh"
deploy="$root/tools/machines/deploy"
cd "$tmp"
reject() {
  : > "$calls"
  if "$deploy" "$@"; then exit 1; fi
  [[ ! -s $calls ]]
}
reject
reject evolver eVolver
reject evolver unknown
reject --targets
reject desktoptoodle
"$deploy" --check evolver t320-0
[[ $(cat "$calls") == 'path-info --derivation .#deploy.nodes.eVolver.profiles.system.path .#deploy.nodes.t320-0.profiles.system.path' ]]
: > "$calls"
if HOST_RESULT=wrong "$deploy" t320-0 evolver; then exit 1; fi
! grep -q '^run ' "$calls" || exit 1
: > "$calls"
result=0
NIX_RESULT=17 "$deploy" evolver t320-0 || result=$?
[[ $result == 17 && $(wc -l < "$calls") == 3 ]]
grep -Fx 'run .#deploy-rs -- --targets .#eVolver .#t320-0' "$calls"

git init -q
mkdir -p tools
cp -a "$root/tools/machines" tools/
cat > tools/machines/r640-0/switch <<'MOCK'
#!/usr/bin/env bash
echo "local $*" >> "$calls"
if [[ $* == *--check* ]]; then exit "${CHECK_RESULT:-0}"; fi
MOCK
git add tools
git -c user.name=Test -c user.email=test@example.org commit -qm fixture
ref="git+file://$PWD?rev=$(git rev-parse HEAD)"
: > "$calls"
tools/machines/deploy r640-0 evolver
grep -Fx -- '-o BatchMode=yes root@r640-0 hostname -s' "$calls"
grep -Fx "run .#deploy-rs -- --targets $ref#r640-0 $ref#eVolver" "$calls"
export ORIGIN=r640-0
revision=$(git rev-parse HEAD)
: > "$calls"
tools/machines/deploy r640-0 t320-0
grep -Fx "local --expected-head $revision --check" "$calls"
grep -Fx -- '-o BatchMode=yes root@t320-0 hostname -s' "$calls"
! grep -Eq '(^r640-0 |root@r640-0)' "$calls" || exit 1
grep -Fx "run .#deploy-rs -- --targets $ref#t320-0" "$calls"
grep -Fx "build --no-link $ref#nixosConfigurations.r640-0.config.system.build.toplevel" "$calls"
[[ $(wc -l < "$calls") == 5 && $(tail -1 "$calls") == "local --expected-head $revision" ]]
: > "$calls"
tools/machines/deploy r640-0
[[ $(wc -l < "$calls") == 2 && $(tail -1 "$calls") == "local --expected-head $revision" ]]
: > "$calls"
result=0
ROOT_SSH_FAILURE=root@t320-0 tools/machines/deploy r640-0 t320-0 || result=$?
[[ $result == 255 ]]
! grep -Eq '^(build|run) ' "$calls" || exit 1
! grep -Fxq "local --expected-head $revision" "$calls" || exit 1
for failure in CHECK_RESULT BUILD_RESULT NIX_RESULT; do
  : > "$calls"
  result=0
  env "$failure=23" tools/machines/deploy r640-0 evolver || result=$?
  [[ $result == 23 ]]
  if [[ $failure != NIX_RESULT ]] && grep -q "^run " "$calls"; then exit 1; fi
  if grep -Fxq "local --expected-head $revision" "$calls"; then exit 1; fi
done
: > "$calls"
echo '# dirty' >> tools/machines/deploy
deploy=tools/machines/deploy
reject r640-0
