#!/usr/bin/env bash
set -euo pipefail
umask 077
state=$1 archive=$2 offsite=$3 policy=$4 release=$5 current=$6
fail() { echo "Authentik backup: $*" >&2; exit 1; }
protected_directory() {
  [[ ! -L $1 && $(stat -c '%u:%a:%G' "$1") == 0:750:arbor-authentik-drill ]]
}

mountpoint -q "${archive%/*}" || fail "The local backup pool is not mounted"
protected_directory "$archive" || fail "Unexpected local archive permissions"
[[ ! -L $policy && $(stat -c '%u:%a' "$policy") == 0:700 ]] ||
  fail "Unexpected backup key custody permissions"
identity=$policy/drill.agekey
offline=$policy/offline-recipient
initialized=$policy/initialized

work=$(mktemp -d "$RUNTIME_DIRECTORY/backup.XXXXXXXX")
partial=
remote_partial=
key_tmp=
trap 'rm -rf -- "$work"; if [[ -n $key_tmp ]]; then rm -rf -- "$key_tmp"; fi; for file in "$partial" "$remote_partial"; do
  if [[ -n $file ]]; then rm -f -- "$file"; fi
done' EXIT
shopt -s nullglob
if [[ ! -e $identity && ! -L $identity ]]; then
  [[ ! -e $initialized && ! -L $initialized ]] ||
    fail "Recover the original drill identity after prior initialization"
  existing=("$archive"/authentik-*.tar.age)
  if mountpoint -q "$offsite"; then
    existing+=("$offsite"/archives/authentik-*.tar.age)
  fi
  (( ${#existing[@]} == 0 )) ||
    fail "Recover the original drill identity before backing up again"
  # age-keygen refuses pre-existing files. Lock the new key into place
  # without overwrite, and persist it before creating any ciphertext.
  key_tmp=$(mktemp -d "$policy/.key.XXXXXXXX")
  age-keygen -o "$key_tmp/key" 2>/dev/null
  chmod 0600 "$key_tmp/key"
  sync -f "$key_tmp/key"
  ln -T -- "$key_tmp/key" "$identity"
  rm -rf -- "$key_tmp"
  key_tmp=
  sync -f "$policy"
fi
[[ ! -L $identity && $(stat -c '%u:%a' "$identity") == 0:600 ]] ||
  fail "Recover the protected age drill identity"
age-keygen -y "$identity" > "$work/recipients"
if [[ ! -e $initialized && ! -L $initialized ]]; then
  install -m 0600 /dev/null "$initialized"
  sync -f "$policy"
fi
mirror=false
if [[ -e $offline || -L $offline ]]; then
  [[ ! -L $offline && $(stat -c '%u:%a' "$offline") == 0:600 ]] ||
    fail "Install the offline recipient in a root-owned mode 0600 file"
  mapfile -t recipients < "$offline"
  (( ${#recipients[@]} == 1 )) || fail "Provide exactly one offline recipient"
  [[ ${recipients[0]} =~ ^age1[0-9a-z]{58}$ && ${recipients[0]} != "$(< "$work/recipients")" ]] ||
    fail "Expected an independent native age X25519 offline recipient"
  printf '%s\n' "${recipients[0]}" >> "$work/recipients"
  if mountpoint -q "$offsite"; then mirror=true; fi
fi

if [[ -L $current ]]; then
  release=$(realpath -e "$current")
  [[ $release =~ ^/nix/store/[a-z0-9]{32}-arbor-authentik$ ]] || fail "Invalid selected Authentik release"
fi
read -r image < "$release/image"

cd "$state/authentik"
for file in postgres.env authentik.env; do
  [[ -s $file && ! -L $file && $(stat -c '%u:%a' "$file") == 0:600 ]] ||
    fail "Missing protected Authentik environment file"
done
[[ -d data && ! -L data ]] || fail "Missing Authentik data directory"

timestamp=$(date -u +%Y%m%dT%H%M%SZ)
name=authentik-$timestamp.tar.age
db_image=$(docker inspect --type container --format '{{.Config.Image}}' arbor-authentik-db)
[[ $db_image == docker.io/library/postgres:16-*@sha256:* ]] ||
  fail "Unexpected running PostgreSQL image"
image_id=$(docker image inspect --format '{{.Id}}' "$image")
for service in server worker; do
  [[ $(docker inspect --type container --format '{{.Image}}' "arbor-authentik-$service") == "$image_id" ]] ||
    fail "Running Authentik $service does not match the selected image"
done
printf '%s\n%s\n' "$image" "$db_image" > "$work/images"
docker exec arbor-authentik-db pg_dump -U authentik -Fc authentik > "$work/authentik.dump"
test -s "$work/authentik.dump"

partial=$(mktemp "$archive/.backup.XXXXXXXX")
# The database is a consistent PostgreSQL snapshot. If a filesystem asset
# changes during tar, fail and keep the previous ciphertext.
tar -cf - -C "$work" authentik.dump images -C "$state/authentik" postgres.env authentik.env data |
  age -R "$work/recipients" > "$partial"
chgrp arbor-authentik-drill "$partial"
chmod 0640 "$partial"
sync -f "$partial"
ln -T -- "$partial" "$archive/$name"
sync -f "$archive"
find "$archive" -maxdepth 1 -type f -name 'authentik-????????T??????Z.tar.age' -mtime +34 -delete

if "$mirror"; then
  remote=$offsite/archives
  [[ ! -L $remote && $(stat -c '%u:%a' "$remote") == 0:700 ]] ||
    fail "Local backup succeeded. Prepare a root-only archive directory on the off-host volume."
  remote_partial=$(mktemp "$remote/.backup.XXXXXXXX")
  cp -- "$archive/$name" "$remote_partial"
  cmp -s -- "$archive/$name" "$remote_partial"
  sync -f "$remote_partial"
  ln -T -- "$remote_partial" "$remote/$name"
  sync -f "$remote"
  find "$remote" -maxdepth 1 -type f -name 'authentik-????????T??????Z.tar.age' -mtime +34 -delete
else
  echo "Authentik backup is local. Off-host mirroring requires an offline recipient and mounted storage."
fi
