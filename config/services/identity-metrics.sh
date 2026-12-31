#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
state=$1 host=$2 backup=$3 drill=$4 offsite=$5
tmp=$(mktemp "$RUNTIME_DIRECTORY/.metrics.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
shopt -s nullglob
last_archive() {
  local archives=("$1"/authentik-????????T??????Z.tar.age)
  if (( ${#archives[@]} )); then
    stat -c '%Y' "${archives[-1]}"
  else
    echo 0
  fi
}
{
  for certificate in leaf issuer; do
    file=fullchain.pem
    if [[ $certificate == issuer ]]; then file=ca.pem; fi
    if end=$(openssl x509 -in "$state/$file" -noout -enddate) &&
       timestamp=$(date -u -d "${end#notAfter=}" +%s); then
      printf 'arbor_identity_tls_not_after_timestamp_seconds{certificate="%s"} %s\n' "$certificate" "$timestamp"
    fi
  done
  if [[ $host == r640-0 ]]; then
    mounted=0
    timestamp=0
    if mountpoint -q "${backup%/*}"; then
      mounted=1
      timestamp=$(last_archive "$backup")
    fi
    printf 'arbor_authentik_backup_mount_ready %s\n' "$mounted"
    printf 'arbor_authentik_backup_timestamp_seconds %s\n' "$timestamp"
    offsite_ready=0
    timestamp=0
    if [[ -s $state/backup-policy/offline-recipient ]] && mountpoint -q "$offsite"; then
      offsite_ready=1
      timestamp=$(last_archive "$offsite/archives")
    fi
    printf 'arbor_authentik_offsite_ready %s\n' "$offsite_ready"
    printf 'arbor_authentik_offsite_timestamp_seconds %s\n' "$timestamp"
    timestamp=0
    if [[ -f $drill/last-success ]]; then read -r timestamp < "$drill/last-success"; fi
    [[ $timestamp =~ ^[0-9]+$ ]] || timestamp=0
    printf 'arbor_authentik_restore_drill_timestamp_seconds %s\n' "$timestamp"
  fi
} > "$tmp"
chmod 0644 "$tmp"
mv -T -- "$tmp" "$RUNTIME_DIRECTORY/identity.prom"
