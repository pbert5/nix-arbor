sample="$(mktemp "$RUNTIME_DIRECTORY/.audits.XXXXXX")"
trap 'rm -f "$sample"' EXIT
for scanner in lynis vulnix; do
  file="/var/lib/arbor-$scanner/count"
  [[ ! -e "/var/lib/arbor-$scanner/incomplete" ]] || continue
  [[ -f "$file" && ! -L "$file" ]] || continue
  read -r -n 12 count < "$file" || continue
  [[ "$count" =~ ^[0-9]{1,10}$ ]] || continue
  printf 'arbor_audit_findings{check="%s"} %s\n' "$scanner" "$count"
done > "$sample"
chmod 0644 "$sample"
mv -f "$sample" "$RUNTIME_DIRECTORY/audits.prom"
