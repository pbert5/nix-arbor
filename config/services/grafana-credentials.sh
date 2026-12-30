#!/usr/bin/env bash
set -euo pipefail
umask 077

fail() { printf 'Grafana credentials: %s\n' "$*" >&2; exit 1; }
directory=/var/lib/arbor-observability
files=(grafana-admin-password grafana-secret-key)
if [[ -d $directory && ! -L $directory ]]; then
  [[ $(stat -c %u:%g:%a "$directory") == 0:0:700 ]] ||
    fail "Expected $directory to be root:root with mode 0700."
  found=0
  for file in "${files[@]}"; do
    path=$directory/$file
    [[ -e $path || -L $path ]] || continue
    [[ -f $path && ! -L $path && -s $path && $(stat -c %u:%g:%a "$path") == 0:0:600 ]] ||
      fail "Expected a nonempty root:root file with mode 0600 at $path."
    ((found += 1))
  done
  if (( found == 2 )); then exit 0; fi
  (( found == 0 )) || fail 'Incomplete credentials. Restore the missing file from backup.'
elif [[ -e $directory || -L $directory ]]; then
  fail "Expected a private directory at $directory."
fi

for database in /var/lib/grafana/{data/,}grafana.db; do
  [[ ! -e $database && ! -L $database ]] ||
    fail "Existing database at $database. Restore its original encryption key and credentials from backup."
done

stage=$(mktemp -d /var/lib/.arbor-observability.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
for file in "${files[@]}"; do
  od -An -v -N32 -tx1 /dev/urandom | tr -d '[:space:]' > "$stage/$file"
  [[ $(stat -c %s "$stage/$file") == 64 ]] || fail 'Incomplete random value.'
done
if [[ -d $directory ]]; then
  # The Homepage widget may already have its own token here.
  rollback_links() {
    for file in "${files[@]}"; do
      if [[ ! -L $directory/$file && $stage/$file -ef $directory/$file ]]; then
        rm -- "$directory/$file"
      fi
    done
    rm -rf -- "$stage"
  }
  trap rollback_links EXIT
  for file in "${files[@]}"; do
    ln -T "$stage/$file" "$directory/$file"
  done
  trap 'rm -rf -- "$stage"' EXIT
else
  mv -Tn -- "$stage" "$directory"
  [[ ! -d $stage ]] || fail 'Credential directory appeared during setup.'
  trap - EXIT
fi
