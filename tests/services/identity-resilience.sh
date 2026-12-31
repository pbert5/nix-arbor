#!/usr/bin/env bash
set -euo pipefail
umask 077
renew=$1 restore=$2 check_rules=$3 dashboard=$4 backup=$5
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
cd "$root"
mkdir -p bin tls run source/data result

printf "#!%s\n" "$(command -v bash)" > bin/systemctl
cat >> bin/systemctl <<'MOCK'
set -eu
[[ $* == 'try-reload-or-restart nginx.service' ]]
test "${RELOAD_FAIL:-}" != 1
touch reloaded
MOCK
chmod +x bin/systemctl
export PATH="$root/bin:$PATH"
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
  -keyout ca.key -out tls/ca.pem -days 365 -subj /CN=Disposable \
  -addext 'basicConstraints=critical,CA:TRUE'
openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
  -keyout tls/key.pem -out leaf.csr -subj /CN=r640-0.arbor.home.arpa
printf '%s\n' 'basicConstraints=critical,CA:FALSE' 'keyUsage=critical,digitalSignature' \
  'extendedKeyUsage=serverAuth' 'subjectAltName=DNS:r640-0.arbor.home.arpa, DNS:auth.arbor.home.arpa' >leaf.ext
sign() {
  openssl x509 -req -in "$1" -CA tls/ca.pem -CAkey ca.key -days "$2" -extfile "$3" -out "$4"
}
sign leaf.csr 7 leaf.ext tls/fullchain.pem
cp tls/fullchain.pem original.pem
bash "$renew" tls r640-0
test -s tls/renewal/request.pem
test -s tls/renewal/extensions.cnf

sed 's/auth\.arbor\.home\.arpa/example.invalid/' leaf.ext >wrong.ext
sign tls/renewal/request.pem 180 wrong.ext tls/renewal/signed.pem
if bash "$renew" tls r640-0; then exit 1; fi
cmp tls/fullchain.pem original.pem

sign tls/renewal/request.pem 180 tls/renewal/extensions.cnf tls/renewal/signed.pem
if RELOAD_FAIL=1 bash "$renew" tls r640-0; then exit 1; fi
cmp tls/fullchain.pem original.pem
bash "$renew" tls r640-0
openssl x509 -in tls/fullchain.pem -checkend $((45 * 86400)) -noout
test -f reloaded
test ! -e tls/renewal/signed.pem

# Media enrollment explicitly expands the T320 leaf. No other host, name
# change or ordinary renewal may use this path.
mkdir t320
cp tls/ca.pem tls/key.pem t320/
sed 's/r640-0/t320-0/g;s/auth\./romm./g' leaf.ext >t320.ext
sign leaf.csr 90 t320.ext t320/fullchain.pem
if bash "$renew" tls r640-0 plex; then exit 1; fi
bash "$renew" t320 t320-0 plex whisparr
stage=t320/media-enrollment
grep -F 'DNS:romm.arbor.home.arpa, DNS:plex.arbor.home.arpa, DNS:whisparr.arbor.home.arpa' "$stage/extensions.cnf"
sign "$stage/request.pem" 180 t320.ext "$stage/signed.pem"
if bash "$renew" t320 t320-0 plex whisparr; then exit 1; fi
sign "$stage/request.pem" 180 "$stage/extensions.cnf" "$stage/signed.pem"
bash "$renew" t320 t320-0 plex whisparr
openssl verify -CAfile t320/ca.pem -verify_hostname whisparr.arbor.home.arpa t320/fullchain.pem
test ! -e "$stage/request.pem"
bash "$renew" t320 t320-0
test ! -e t320/renewal/request.pem

export PGUSER=authentik PGDATABASE=authentik PGHOST="$root/run"
initdb -D source-db --username=authentik --auth=trust --encoding=UTF8 --no-locale
pg_ctl -D source-db -l source-db.log -o "-c listen_addresses='' -k '$PGHOST'" -w start
trap 'pg_ctl -D source-db -m immediate -w stop >/dev/null || true; rm -rf -- "$root"' EXIT
createdb
psql -Xv ON_ERROR_STOP=1 <<'SQL'
CREATE TABLE authentik_core_user (username text PRIMARY KEY, is_active boolean NOT NULL);
CREATE TABLE authentik_flows_flow (designation text NOT NULL);
CREATE TABLE authentik_core_application (slug text NOT NULL);
INSERT INTO authentik_core_user VALUES ('akadmin', true);
INSERT INTO authentik_flows_flow VALUES ('authentication');
INSERT INTO authentik_core_application VALUES ('arbor-home');
SQL
pg_dump -Fc > source/authentik.dump
printf 'POSTGRES_PASSWORD=%s\n' test-password > source/postgres.env
printf 'AUTHENTIK_POSTGRESQL__PASSWORD=%s\nAUTHENTIK_SECRET_KEY=%s\n' test-password test-secret > source/authentik.env
printf 'Fixture images\n' >source/images
age-keygen -o id 2>/dev/null
age-keygen -y id > recipients
tar -cf - -C source . | age -R recipients > backup.age
export RUNTIME_DIRECTORY="$root/run"
bash "$restore" backup.age "$root/result/last-success" id
test -s result/last-success
test "$(psql -XAt -c 'SELECT username FROM authentik_core_user')" = akadmin
cp result/last-success saved
truncate -s -50 backup.age
if bash "$restore" backup.age "$root/result/last-success" id; then exit 1; fi
cmp result/last-success saved
test "$(psql -XAt -c 'SELECT username FROM authentik_core_user')" = akadmin

# Exercise initial automatic key custody and optional separate recovery
# recipients against the actual backup producer. Simulate privileged
# owner and mount metadata while keeping all data in the build sandbox.
export REAL_STAT
REAL_STAT=$(command -v stat)
new_stub() {
  {
    printf '#!%s
' "$(command -v bash)"
    cat
  } > "bin/$1"
  chmod +x "bin/$1"
}
new_stub stat <<'MOCK'
set -euo pipefail
value=$("$REAL_STAT" "$@")
case "$2" in
  %u:%a) printf '0:%s
' "${value#*:}" ;;
  %u:%a:%G) [[ $value == *:750:* ]]; printf '0:750:arbor-authentik-drill
' ;;
  *) printf '%s
' "$value" ;;
esac
MOCK
new_stub mountpoint <<'MOCK'
set -eu
[[ $2 == */pool || ( $2 == */remote && ${REMOTE_MOUNTED:-} == yes ) ]]
MOCK
new_stub chgrp <<'MOCK'
set -eu
[[ $1 == arbor-authentik-drill && -f $2 ]]
MOCK
new_stub docker <<'MOCK'
set -euo pipefail
case "$*" in
  *Config.Image*) echo "docker.io/library/postgres:16-alpine@sha256:disposable" ;;
  exec*) shift 2; exec "$@" ;;
  *Image*|*Id*) echo "sha256:disposable" ;;
  *) exit 1 ;;
esac
MOCK
mkdir -m 0750 -p pool/archives
mkdir -p remote/archives release state/authentik/data policy
chmod 0750 pool/archives
install -m 0600 source/{postgres.env,authentik.env} state/authentik/
printf '%s
' "auth-image" > release/image
bash "$backup" "$root/state" "$root/pool/archives" "$root/remote" "$root/policy" "$root/release" "$root/no-current"
shopt -s nullglob
archives=(pool/archives/*.tar.age)
test "${#archives[@]}" = 1
age -d -i policy/drill.agekey "${archives[0]}" | tar -tf - > members
bash "$restore" "${archives[0]}" "$root/result/last-success" policy/drill.agekey
grep -qx authentik.dump members
mv policy/drill.agekey saved-drill
if bash "$backup" "$root/state" "$root/pool/archives" "$root/remote" "$root/policy" "$root/release" "$root/no-current"; then
  exit 1
fi
test ! -e policy/drill.agekey
mv saved-drill policy/drill.agekey
age-keygen -y id > policy/offline-recipient
sleep 1
REMOTE_MOUNTED=yes bash "$backup" "$root/state" "$root/pool/archives" "$root/remote" "$root/policy" "$root/release" "$root/no-current"
remote_archives=(remote/archives/*.tar.age)
test "${#remote_archives[@]}" = 1
age -d -i id "${remote_archives[0]}" | tar -tf - > members
grep -qx authentik.dump members
pg_ctl -D source-db -m fast -w stop >/dev/null
trap 'rm -rf -- "$root"' EXIT

promtool check rules --lint-fatal "$check_rules"
jq -e '.uid == "arbor-identity" and (.panels | length) == 8' "$dashboard"
