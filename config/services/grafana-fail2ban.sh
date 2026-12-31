set -euo pipefail

client="$1"
directory="$2"
export LC_ALL=C PYTHONIOENCODING=ascii
sample="$(mktemp "$directory/.sshd.XXXXXX")"
trap 'rm -f "$sample"' EXIT

metric() {
  local name="arbor_fail2ban_jail_$1" type="$2" value="$3" help="$4"
  printf '# HELP %s %s\n# TYPE %s %s\n%s{jail="sshd"} %s\n' \
    "$name" "$help" "$name" "$type" "$name" "$value"
}

# The Fail2ban stats command returns aggregate counts without log or address records.
# In ASCII the columns are Jail | Backend | Filter cur | tot | Actions cur | tot.
row_pattern='^[[:blank:]]*sshd[[:blank:]]+\|[[:blank:]]+[^[:blank:]|]+[[:blank:]]+\|[[:blank:]]+([0-9]+)[[:blank:]]+\|[[:blank:]]+([0-9]+)[[:blank:]]+\|[[:blank:]]+([0-9]+)[[:blank:]]+\|[[:blank:]]+([0-9]+)[[:blank:]]*$'
rows=0
if stats="$(timeout --kill-after=1s 5s "$client" stats 2>/dev/null)"; then
  while IFS= read -r line; do
    if [[ "$line" =~ $row_pattern ]]; then
      counts=("${BASH_REMATCH[@]:1}")
      rows=$((rows + 1))
    fi
  done <<< "$stats"
fi

{
  success=0
  if (( rows == 1 )); then
    success=1
    metric currently_failed gauge "${counts[0]}" "Pending failure tickets in the SSH jail."
    metric failed_total counter "${counts[1]}" "Failures matched by the SSH jail since it started."
    metric currently_banned gauge "${counts[2]}" "Active bans in the SSH jail."
    metric banned_total counter "${counts[3]}" "Bans recorded by the SSH jail since it started."
  fi
  metric collect_success gauge "$success" "Whether the SSH jail statistics were collected."
  metric sample_timestamp_seconds gauge "$(date +%s)" "Unix time of the most recent collection attempt."
} > "$sample"
chmod 0644 "$sample"
mv -f "$sample" "$directory/sshd.prom"
