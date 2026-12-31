#!/usr/bin/env bash
# Offline protocol checks. Never invoke a real SSH or Docker client.
set -euo pipefail
hostname() { echo r640-0; }
id() { echo ash; }
docker() {
  echo 'worker starting'
  printf 'ARBOR_MATCH=%s\n' "$credential" "$first" "$second"
}
ssh() {
  [[ $* == *StrictHostKeyChecking=yes* && $* == *root@t320-0* ]]
  printf '%s\n' "$remote"
}
export -f hostname id docker ssh
export credential first second remote
credential=$(printf '%064d' 1)
first=$(printf '%064d' 2)
second=$(printf '%064d' 3)
remote=$(printf '%s\n' "$credential" "$first" "$second")
bash "$1" > claims.log
for remote in "$first" "$(printf '%s\n' "$credential" "$second" "$first")" \
  "$(printf '%s\n' "$first" "$first" "$second")"; do
  if bash "$1" >> claims.log 2>&1; then exit 1; fi
done
if grep -Eq '[a-f0-9]{64}' claims.log; then exit 1; fi
