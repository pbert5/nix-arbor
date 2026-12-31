#!/usr/bin/env bash
# Called before nginx or Authentik starts. Never replace an existing identity.
set -euo pipefail
umask 077
state=$1
host=$2
seed=$3
guide=$4
nginx_user=$5
die() { echo "Arbor HTTPS: $*" >&2; exit 1; }
[[ $host == r640-0 || $host == t320-0 ]] || die "Unexpected host"
[[ ! -L $state ]] || die "Unexpected state symlink"
mkdir -p -m 0755 "$state"
[[ $(stat -c '%u:%a' "$state") == "$EUID:755" ]] || die "Check state ownership and mode"
tmp=$(mktemp -d "$state/.bootstrap.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
if [[ -e $state/key.pem || -e $state/ca.pem || -e $state/fullchain.pem ]]; then
  for file in ca.pem fullchain.pem key.pem; do
    [[ -f $state/$file && ! -L $state/$file && -s $state/$file ]] || die "Restore incomplete TLS state"
  done
  source_dir=$state
else
  # Read only this host's leaf key and public certificates, never the signing key.
  read_seed() {
    if [[ $host == r640-0 && $EUID == 0 ]]; then
      runuser -u ash -- cat "$seed/$1"
    else
      cat "$seed/$1"
    fi
  }
  read_seed ca.pem | openssl x509 -out "$tmp/ca.pem"
  read_seed "$host/fullchain.pem" | openssl x509 -out "$tmp/fullchain.pem"
  read_seed "$host/key.pem" | openssl pkey -passin pass: -out "$tmp/key.pem"
  source_dir=$tmp
fi
for name in arbor.home.arpa home.arbor.home.arpa "$host.arbor.home.arpa" "${@:6}"; do
  openssl verify -CAfile "$source_dir/ca.pem" -purpose sslserver -verify_hostname "$name" "$source_dir/fullchain.pem"
done
if [[ $host == r640-0 ]]; then
  openssl verify -CAfile "$source_dir/ca.pem" -purpose sslserver -verify_hostname auth.arbor.home.arpa "$source_dir/fullchain.pem"
fi
openssl x509 -in "$source_dir/fullchain.pem" -pubkey -noout > "$tmp/expected"
openssl pkey -in "$source_dir/key.pem" -passin pass: -pubout > "$tmp/actual"
cmp "$tmp/expected" "$tmp/actual" || die "Wrong host key"
openssl x509 -in "$source_dir/ca.pem" -outform DER -out "$tmp/root.cer"
if [[ $host == r640-0 ]]; then
  python3 "$guide" "$tmp/root.cer" "$tmp/public" --sha256 "$(sha256sum "$tmp/root.cer" | cut -d' ' -f1)"
  install -d -m 0755 "$state/public"
  install -m 0644 "$tmp/public/Arbor-Home-CA.cer" "$tmp/public/arbor-home-ca.crt" "$state/public/"
  install -m 0644 "$tmp/public/index.html" "$state/public/index.html"
fi
if [[ $source_dir == "$tmp" ]]; then
  install -m 0644 "$tmp/ca.pem" "$tmp/fullchain.pem" "$state/"
  install -m 0400 -o "$nginx_user" "$tmp/key.pem" "$state/key.pem"
fi
[[ $host == r640-0 ]] || exit 0
auth=$state/authentik
if [[ -e $auth || -L $auth ]]; then
  [[ -d $auth && ! -L $auth && -s $auth/postgres.env && -s $auth/authentik.env && -f $auth/bootstrap.env ]] ||
    die "Existing Authentik state incomplete. Restore from backup."
  exit 0
fi
mkdir "$tmp/authentik"
cd "$tmp/authentik"
mkdir postgres data
if (( EUID == 0 )); then chown 1000:1000 data; fi
password=$(openssl rand -hex 32)
printf 'POSTGRES_PASSWORD=%s\n' "$password" >postgres.env
printf 'AUTHENTIK_POSTGRESQL__PASSWORD=%s\nAUTHENTIK_SECRET_KEY=%s\n' "$password" "$(openssl rand -hex 64)" >authentik.env
printf 'AUTHENTIK_BOOTSTRAP_PASSWORD=%s\n' "$(openssl rand -hex 32)" >bootstrap.env
touch first-install
cd "$state"
mv -T "$tmp/authentik" "$auth"
