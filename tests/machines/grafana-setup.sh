#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
# Exercise the real generation and publication logic in an unprivileged fixture.
sed -e 's|/var/lib|./state|g' -e 's/\$EUID/0/' "$root/tools/r640/setup-grafana" > setup
mkdir -p state/grafana/data
hostname() { echo "${HOST:-r640-0}"; }
systemctl() { echo "$*" >> calls; }
curl() { echo '{"database":"ok"}'; }
export -f hostname systemctl curl
reject() { if bash setup >output 2>&1; then exit 1; fi; }
dir=state/arbor-observability
HOST=other reject
for database in state/grafana/{data/,}grafana.db; do
  touch "$database"
  reject
  [[ ! -e $dir && ! -e calls ]]
  rm "$database"
done
ln -s nowhere "$dir"
reject
unlink "$dir"
bash setup >output 2>&1
[[ $(stat -c %a "$dir") == 700 ]]
for file in "$dir"/grafana-{admin-password,secret-key}; do
  [[ $(stat -c %a "$file") == 600 && $(<"$file") =~ ^[0-9a-f]{64}$ ]]
  if grep -Fqf "$file" output; then exit 1; fi
done
[[ $(<"$dir/grafana-admin-password") != $(<"$dir/grafana-secret-key") ]]
[[ $(cat calls) == $'reset-failed grafana.service\nstart grafana.service' ]]
cp -r "$dir" saved
reject
diff -qr saved "$dir"
rm "$dir/grafana-secret-key"
reject
[[ ! -e $dir/grafana-secret-key && $(wc -l < calls) == 2 ]]
