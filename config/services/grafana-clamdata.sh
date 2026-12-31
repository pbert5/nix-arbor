set -euo pipefail
export LC_ALL=C TZ=UTC
sample="$(mktemp "$RUNTIME_DIRECTORY/.clamav.XXXXXX")"
trap 'rm -f "$sample"' EXIT

gauge() {
  printf '# HELP arbor_clamav_%s %s\n# TYPE arbor_clamav_%s gauge\n' "$1" "$2" "$1"
}

operation() {
  local fields name value state= result= finished= start= end= timestamp success=0
  fields="$(systemctl show "$1.service" -p ActiveState -p Result -p ExecMainExitTimestamp \
    -p ExecMainStartTimestampMonotonic -p ExecMainExitTimestampMonotonic)" || return 0
  while IFS='=' read -r name value; do
    case "$name" in
      ActiveState) state="$value" ;;
      Result) result="$value" ;;
      ExecMainExitTimestamp) finished="$value" ;;
      ExecMainStartTimestampMonotonic) start="$value" ;;
      ExecMainExitTimestampMonotonic) end="$value" ;;
    esac
  done <<< "$fields"

  # An activating oneshot has no final result. Never infer a run from timer state.
  [[ "$state" == inactive || "$state" == failed ]] || return 0
  [[ -n "$finished" && -n "$result" ]] || return 0
  timestamp="$(date --date="$finished" +%s 2>/dev/null)" || return 0
  (( timestamp > 0 && timestamp <= now )) || return 0
  [[ "$result" == success ]] && success=1
  printf 'arbor_clamav_last_completion_timestamp_seconds{operation="%s"} %s\n' "$2" "$timestamp"
  printf 'arbor_clamav_last_success{operation="%s"} %s\n' "$2" "$success"
  if [[ "$start" =~ ^[1-9][0-9]{0,17}$ && "$end" =~ ^[1-9][0-9]{0,17}$ ]] && (( end >= start )); then
    printf 'arbor_clamav_last_duration_seconds{operation="%s"} %d.%06d\n' \
      "$2" "$(( (end-start)/1000000 ))" "$(( (end-start)%1000000 ))"
  fi
}

daily() {
  local file magic version built header
  # Both CVD and incremental CLD files have a 512-byte, colon-delimited header.
  # Skip ambiguous installations. Only fields 3 and 9 are exported.
  if [[ -e "$1/daily.cld" && -e "$1/daily.cvd" ]]; then return 0; fi
  for file in "$1/daily.cld" "$1/daily.cvd"; do
    [[ -f "$file" && ! -L "$file" ]] || continue
    IFS= read -r -N 512 header < <(head -c 512 "$file") || return 0
    IFS=: read -r magic _ version _ _ _ _ _ built <<< "$header"
    [[ "$magic" == ClamAV-VDB && "$version" =~ ^[1-9][0-9]{0,9}$ ]] || return 0
    [[ "$built" =~ ^([1-9][0-9]{0,9})[[:blank:]]*$ ]] || return 0
    built="${BASH_REMATCH[1]}"
    (( built <= now )) || return 0
    gauge daily_version 'Installed ClamAV daily database version.'
    printf 'arbor_clamav_daily_version %s\n' "$version"
    gauge daily_build_timestamp_seconds 'Unix time when the installed daily database was built.'
    printf 'arbor_clamav_daily_build_timestamp_seconds %s\n' "$built"
    return 0
  done
}

now="$(date +%s)"
{
  gauge last_completion_timestamp_seconds 'Unix time when the ClamAV operation finished.'
  gauge last_duration_seconds 'Elapsed monotonic seconds for the last ClamAV operation.'
  gauge last_success 'Whether the last ClamAV operation succeeded.'
  operation clamav-freshclam freshclam
  operation clamav-staging-scan staging_scan
  daily "$1"
} > "$sample"
chmod 0644 "$sample"
mv -f "$sample" "$RUNTIME_DIRECTORY/clamav.prom"
