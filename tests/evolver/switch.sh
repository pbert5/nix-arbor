#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd -P)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/nixos-rebuild" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$CALL_LOG"
STUB
chmod +x "$tmp/nixos-rebuild"
export PATH="$tmp:$PATH" CALL_LOG="$tmp/call"
"$root/tools/evolver/switch"
printf '%s\n' switch --flake "$root#eVolver" --target-host root-evolver > "$tmp/expected"
diff -u "$tmp/expected" "$CALL_LOG"
