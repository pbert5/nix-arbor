#!/usr/bin/env bash
set -euo pipefail
umask 077
backup=$1 marker=$2 identity=$3
fail() { echo "Authentik restore drill: $*" >&2; exit 1; }
[[ -f $backup && ! -L $backup ]] || fail "No protected backup archive"
work=$(mktemp -d "$RUNTIME_DIRECTORY/drill.XXXXXXXX")
cleanup() {
  if [[ -f $work/db/postmaster.pid ]]; then pg_ctl -D "$work/db" -m immediate -w stop >/dev/null; fi
  rm -rf -- "$work"
}
trap cleanup EXIT
mkdir "$work/archive" "$work/socket"
# Authenticate the complete stream before PostgreSQL handles the dump.
age -d -i "$identity" "$backup" |
  tar --no-same-owner --no-same-permissions -xf - -C "$work/archive"
cd "$work/archive"
[[ -s authentik.dump && -d data && -s images ]] || fail "Incomplete archive"
grep -q '^AUTHENTIK_SECRET_KEY=.' authentik.env || fail "Missing Authentik secret key"
postgres_password=$(sed -n 's/^POSTGRES_PASSWORD=//p' postgres.env)
authentik_password=$(sed -n 's/^AUTHENTIK_POSTGRESQL__PASSWORD=//p' authentik.env)
[[ -n $postgres_password && $postgres_password == "$authentik_password" ]] || fail "Database credentials do not match"
unset postgres_password authentik_password

# This database uses only its private Unix socket and a fresh data directory.
# Preserve PostgreSQL diagnostics in the temporary private directory only.
if ! (
  export PGHOST=$work/socket PGUSER=authentik PGDATABASE=authentik
  unset PGPORT PGSERVICE PGSERVICEFILE
  initdb -D "$work/db" --username=authentik --auth=trust --encoding=UTF8 --no-locale &&
  pg_ctl -D "$work/db" -l "$work/postgres.log" -o "-c listen_addresses='' -k '$PGHOST'" -w start &&
  createdb &&
  pg_restore --exit-on-error --single-transaction --no-owner --dbname=authentik authentik.dump &&
  [[ $(psql -XAt -v ON_ERROR_STOP=1 -c "
    SELECT EXISTS (SELECT 1 FROM authentik_core_user WHERE username = 'akadmin' AND is_active)
       AND EXISTS (SELECT 1 FROM authentik_flows_flow WHERE designation = 'authentication')
       AND EXISTS (SELECT 1 FROM authentik_core_application);
  ") == t ]]
) >"$work/replay.log" 2>&1; then
  fail "PostgreSQL replay or Authentik integrity checks failed"
fi
pg_ctl -D "$work/db" -m fast -w stop >/dev/null
stamp=$(mktemp "${marker%/*}/.drill.XXXXXXXX")
date -u +%s > "$stamp"
chmod 0644 "$stamp"
mv -T -- "$stamp" "$marker"
echo "Authentik restore drill passed for ${backup##*/}"
