#!/usr/bin/env bash
# The worker response contains runtime secrets. Capture it under a root-only directory.
set -euo pipefail
umask 077
cd "$STATE_DIRECTORY"
[[ $(stat -c '%u:%g:%a' .) == 0:0:700 ]]
tmp=$(mktemp -d .stage.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT

docker exec -i -e ARBOR_DEVELOPER_APPS arbor-authentik-worker ak shell < "$1" |
  sed -n 's/^ARBOR_DEVELOPER_OIDC=//p' > "$tmp/result"

mapfile -t apps < <(jq -r 'keys[]' <<< "$ARBOR_DEVELOPER_APPS")
(( ${#apps[@]} > 0 ))
for app in "${apps[@]}"; do
  jq -ers --arg app "$app" 'if length == 1 then .[0][$app].secret else null end |
    strings | select(test("^[A-Za-z0-9_-]{64}$"))' "$tmp/result" > "$tmp/$app-secret"
  jq -ers --arg app "$app" 'if length == 1 then .[0][$app].owner else null end |
    strings | select(test("^[0-9a-f]{64}$"))' "$tmp/result" > "$tmp/$app-owner"
done

# Preflight all existing files before installing any. A changed owner or secret
# requires operator review, including after restoration of the provider database.
for app in "${apps[@]}"; do
  for file in "$app-secret" "$app-owner"; do
    if [[ -e $file || -L $file ]]; then
      [[ -f $file && ! -L $file && $(stat -c '%u:%g:%a' "$file") == 0:0:600 ]]
      cmp -s "$tmp/$file" "$file" || { echo "Review the existing $file credential." >&2; exit 1; }
    fi
  done
done
for app in "${apps[@]}"; do
  for file in "$app-secret" "$app-owner"; do
    [[ -e $file ]] || ln -T "$tmp/$file" "$file"
  done
done
