sample="$(mktemp "$RUNTIME_DIRECTORY/.audits.XXXXXX")"
trap 'rm -f "$sample"' EXIT
for scanner in lynis vulnix; do
  directory="/var/lib/arbor-$scanner"
  [[ ! -e "$directory/incomplete" && ! -L "$directory/incomplete" ]] || continue
  [[ ! -L "$directory/report" && -f "$directory/report" ]] || continue
  [[ ! -L "$directory/count" && -f "$directory/count" ]] || continue
  # Vulnix runs as a dynamic user. Never open its report as root.
  timestamp="$(stat -c %Y "$directory/report")" || continue
  [[ "$timestamp" =~ ^[0-9]{1,10}$ ]] || continue
  summary="$(dd if="$directory/count" iflag=nofollow,nonblock bs=128 count=1 status=none)" || continue
  [[ ! -e "$directory/incomplete" && ! -L "$directory/incomplete" ]] || continue
  mapfile -t lines <<< "$summary"
  [[ "${lines[0]}" =~ ^[0-9]{1,10}$ ]] || continue
  printf 'arbor_audit_findings{check="%s"} %s\n' "$scanner" "${lines[0]}"
  printf 'arbor_audit_report_timestamp_seconds{check="%s"} %s\n' "$scanner" "$timestamp"

  # Reports from before the upgrade have only the findings count.
  [[ ${#lines[@]} == 2 && "${lines[1]}" =~ ^[0-9]{1,10}(\ [0-9]{1,10}){2,5}$ ]] || continue
  read -ra values <<< "${lines[1]}"
  if [[ $scanner == lynis && ${#values[@]} == 3 ]]; then
    printf 'arbor_lynis_hardening_index{check="lynis"} %s\n' "${values[0]}"
    printf 'arbor_lynis_tests{check="lynis"} %s\n' "${values[1]}"
    printf 'arbor_lynis_suggestions{check="lynis"} %s\n' "${values[2]}"
  elif [[ $scanner == vulnix && ${#values[@]} == 6 ]]; then
    printf 'arbor_vulnix_cves{check="vulnix"} %s\n' "${values[0]}"
    severities=(critical high medium low unknown)
    for i in "${!severities[@]}"; do
      printf 'arbor_vulnix_cves_by_severity{check="vulnix",severity="%s"} %s\n' "${severities[i]}" "${values[i+1]}"
    done
  fi
done > "$sample"
chmod 0644 "$sample"
mv -f "$sample" "$RUNTIME_DIRECTORY/audits.prom"
