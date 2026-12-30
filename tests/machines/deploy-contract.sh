#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$tmp:$PATH" calls="$tmp/calls"
cat > "$tmp/nix" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$calls"
exit "${NIX_RESULT:-0}"
MOCK
cat > "$tmp/ssh" <<'MOCK'
#!/usr/bin/env bash
echo "$*" >> "$calls"
case "$1" in
  root@root-evolver) echo eVolver ;;
  ash@t320-0) echo "${HOST_RESULT:-t320-0}" ;;
  r640-0) [[ $2 == *"--check"* ]] ;;
  *) exit 1 ;;
esac
MOCK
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
reject evolver t320-0 <<<no
"$deploy" --check evolver t320-0
[[ $(cat "$calls") == 'path-info --derivation .#deploy.nodes.eVolver.profiles.system.path .#deploy.nodes.t320-0.profiles.system.path' ]]
: > "$calls"
if HOST_RESULT=wrong "$deploy" t320-0 evolver <<<t320-0; then exit 1; fi
! grep -q '^run ' "$calls" || exit 1
: > "$calls"
result=0
NIX_RESULT=17 "$deploy" evolver t320-0 <<<t320-0 || result=$?
[[ $result == 17 && $(wc -l < "$calls") == 3 ]]
grep -Fx 'run .#deploy-rs -- --interactive --targets .#eVolver .#t320-0' "$calls"

git init -q
mkdir -p tools
cp -a "$root/tools/machines" tools/
git add tools
git -c user.name=Test -c user.email=test@example.org commit -qm fixture
ref="git+file://$PWD?rev=$(git rev-parse HEAD)"
: > "$calls"
tools/machines/deploy r640-0 evolver
grep -Fx "run .#deploy-rs -- --interactive --targets $ref#r640-0 $ref#eVolver" "$calls"
echo '# dirty' >> tools/machines/deploy
deploy=tools/machines/deploy
reject r640-0
