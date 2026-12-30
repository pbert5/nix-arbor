#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
# Model root ownership with the fixture user's uid and gid.
sed -e 's|/var/lib|./state|g' -e "s/0:0:/$(id -u):$(id -g):/g" \
  "$root/config/services/grafana-credentials.sh" > setup
mkdir -p state/grafana/data
reject() { if bash setup >output 2>&1; then exit 1; fi; }
dir=state/arbor-observability
for database in state/grafana/{data/,}grafana.db; do
  touch "$database"
  reject
  [[ ! -e $dir ]]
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
cp -r "$dir" saved
touch state/grafana/data/grafana.db
bash setup
diff -qr saved "$dir"
rm state/grafana/data/grafana.db
chmod 644 "$dir/grafana-secret-key"
reject
chmod 600 "$dir/grafana-secret-key"
rm "$dir/grafana-secret-key"
reject
[[ ! -e $dir/grafana-secret-key ]]
cmp saved/grafana-admin-password "$dir/grafana-admin-password"
rm "$dir/grafana-admin-password"
touch "$dir/homepage-grafana-token"
# A concurrent restore of the second file must survive a failed publication.
ln() {
  if [[ $3 == */grafana-secret-key ]]; then
    printf 'restored' > "$3"
    return 1
  fi
  command ln "$@"
}
export -f ln
reject
unset -f ln
[[ ! -e $dir/grafana-admin-password && $(<"$dir/grafana-secret-key") == restored ]]
rm "$dir/grafana-secret-key"
bash setup
[[ -f $dir/homepage-grafana-token && -s $dir/grafana-admin-password && -s $dir/grafana-secret-key ]]
