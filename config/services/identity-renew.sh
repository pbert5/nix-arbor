#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
umask 077
state=$1 host=$2
shift 2
renew=$state/renewal
# Explicit offline application enrollment has a separate staging area. Scheduled
# renewals keep requiring exactly the names on the installed certificate.
if (( $# )); then
  if [[ $host == r640-0 && $# == 1 && $1 == homelable ]]; then
    renew=$state/homelable-enrollment
  elif [[ $host == t320-0 ]]; then
    renew=$state/media-enrollment
  else
    exit 1
  fi
fi
fail() { echo "Arbor TLS renewal: $*" >&2; exit 1; }
[[ ! -L $renew ]] || fail "Unexpected renewal directory symlink"
install -d -m 0700 "$renew"

[[ $(stat -c '%u:%a' "$renew") == "$EUID:700" ]] || fail "Unprotected renewal directory"
exec 9>"$state/renewal.lock"
flock 9
current=$state/fullchain.pem
incoming=$renew/signed.pem
subject="$host.arbor.home.arpa"
sans() { openssl x509 -in "$1" -noout -ext subjectAltName | sed -n '2s/^ *//p'; }
expiry() { date -u -d "$(openssl x509 -in "$1" -noout -enddate | cut -d= -f2-)" +%s; }
names=$(sans "$current")
[[ $names =~ ^DNS:[a-z0-9.-]+(,\ DNS:[a-z0-9.-]+)*$ ]] ||
  fail "Invalid installed DNS names"
for label in "$@"; do
  [[ $label =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail "Invalid media label"
  entry="DNS:$label.arbor.home.arpa"
  [[ ", $names, " == *", $entry, "* ]] || names+=", $entry"
done
work=$(mktemp -d "$renew/.renew.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT

if [[ -e $incoming || -L $incoming ]]; then
  [[ -f $incoming && ! -L $incoming && $(stat -c '%u:%a' "$incoming") == "$EUID:600" ]] ||
    fail "Install signed.pem as a root-owned mode 0600 regular file"
  openssl x509 -in "$incoming" -out "$work/replacement.pem"
  [[ $(sans "$work/replacement.pem") == "$names" ]] || fail "Signed DNS names changed"
  if cmp -s "$current" "$work/replacement.pem"; then
    # Retry reload after an interrupted run that already replaced the file.
    systemctl try-reload-or-restart nginx.service || fail "nginx reload did not complete"
  else
    openssl verify -CAfile "$state/ca.pem" -no-CApath -no-CAstore \
      -purpose sslserver -verify_hostname "$subject" "$work/replacement.pem"
    openssl x509 -in "$work/replacement.pem" -checkend $((30 * 86400)) -noout ||
      fail "Signed certificate expires within 30 days"
    (( $(expiry "$work/replacement.pem") > $(expiry "$current") )) ||
      fail "Signed certificate does not extend expiry"
    openssl x509 -in "$work/replacement.pem" -pubkey -noout > "$work/expected"
    openssl pkey -in "$state/key.pem" -passin pass: -pubout > "$work/actual"
    cmp -s "$work/expected" "$work/actual" || fail "Signed certificate has the wrong leaf key"

    cp -p -- "$current" "$work/previous.pem"
    chmod 0644 "$work/replacement.pem"
    mv -T -- "$work/replacement.pem" "$current"
    if ! systemctl try-reload-or-restart nginx.service; then
      mv -T -- "$work/previous.pem" "$current"
      systemctl try-reload-or-restart nginx.service || true
      fail "nginx reload failed. The previous leaf was restored."
    fi
  fi
  rm -f -- "$incoming" "$renew/request.pem" "$renew/extensions.cnf"
fi

if [[ $(sans "$current") != "$names" ]] || ! openssl x509 -in "$current" -checkend $((45 * 86400)) -noout >/dev/null; then
  openssl req -new -key "$state/key.pem" -passin pass: -subj "/CN=$subject" \
    -addext "subjectAltName=$names" -out "$work/request.pem"
  printf '%s\n' \
    'basicConstraints=critical,CA:FALSE' 'keyUsage=critical,digitalSignature' \
    'extendedKeyUsage=serverAuth' "subjectAltName=$names" > "$work/extensions.cnf"
  mv -T -- "$work/extensions.cnf" "$renew/extensions.cnf"
  mv -T -- "$work/request.pem" "$renew/request.pem"
  echo "Arbor TLS renewal requires offline signing for $host"
fi
