#!/usr/bin/env bash
set -euo pipefail

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
switch="$root/tools/r640/switch"
checkout_status=$(git -C "$root" status --porcelain)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/identity"
export MOCK_OPENSSL
MOCK_OPENSSL=$(nix eval --offline --raw "$root#nixosConfigurations.r640-0.pkgs.openssl.bin.outPath")
# Redirect only the test copy to this worktree and disposable public certificates.
cp "$root/tools/r640/"{check,dry-run} "$tmp/bin/"
sed -e "s|^expected_root=.*|expected_root=$root|" \
    -e "s|^script_dir=.*|script_dir=$root/tools/r640|" \
    -e "s|^identity_dir=.*|identity_dir=$tmp/identity|" "$switch" > "$tmp/bin/switch"
switch="$tmp/bin/switch"
cat > "$tmp/bin/hostname" <<'MOCK'
#!/usr/bin/env bash
printf '%s\n' "${MOCK_HOST:-r640-0}"
MOCK
cat > "$tmp/bin/nix" <<'MOCK'
#!/usr/bin/env bash
case "$1" in
  eval)
    if [[ "$*" == *systemPackages* ]]; then
      printf '[{"name":"codex-0.162.1","version":"0.162.1","path":"/nix/store/codex-0.162.1"},{"name":"codex-switch-0.1.0","version":"0.1.0","path":"/nix/store/codex-switch-0.1.0"}]\n'
    elif [[ "$*" == *services.homelable* ]]; then
      if [[ -n ${MOCK_FQDN:-} ]]; then
        printf '{"fqdn":"%s","openssl":"%s"}\n' "$MOCK_FQDN" "$MOCK_OPENSSL"
      else
        printf 'null\n'
      fi
    else
      printf 'r640-0\n'
    fi
    ;;
  build) touch "$MOCK_MARKER/build" ;;
  *) printf 'unexpected nix command: %s\n' "$*" >&2; exit 90 ;;
esac
MOCK
cat > "$tmp/bin/mountpoint" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
cat > "$tmp/bin/zpool" <<'MOCK'
#!/usr/bin/env bash
exit 0
MOCK
cat > "$tmp/bin/sudo" <<'MOCK'
#!/usr/bin/env bash
touch "$MOCK_MARKER/sudo"
exit 91
MOCK
cat > "$tmp/bin/nixos-rebuild" <<'MOCK'
#!/usr/bin/env bash
touch "$MOCK_MARKER/activation"
exit 92
MOCK
chmod +x "$tmp/bin/"*
mkdir -p "$tmp/marker"
export MOCK_MARKER="$tmp/marker"
export PATH="$tmp/bin:$PATH"

if MOCK_HOST=wrong-host "$switch" --check >"$tmp/wrong.out" 2>&1; then
  echo 'wrong host unexpectedly passed' >&2
  exit 1
fi
if ! grep -q 'host must be r640-0' "$tmp/wrong.out"; then
  cat "$tmp/wrong.out" >&2
  echo 'wrong host did not produce the expected refusal' >&2
  exit 1
fi

if ! "$tmp/bin/check" 2>"$tmp/check.err"; then
  cat "$tmp/check.err" >&2
  exit 1
fi
if [[ -n $checkout_status ]]; then
  grep -Fq 'warning: checkout is dirty. Using the working tree' "$tmp/check.err"
  head=$(git -C "$root" rev-parse --verify HEAD)
  "$switch" --expected-head "$head" --check >"$tmp/pinned.out" 2>"$tmp/pinned.err"
  grep -Fq "warning: checkout is dirty. Using committed revision $head." "$tmp/pinned.err"
  grep -Fxq "Flake target: git+file://$root?rev=$head#r640-0" "$tmp/pinned.out"
fi
[[ ! -e "$tmp/marker/sudo" && ! -e "$tmp/marker/activation" ]] || {
  echo '--check invoked sudo or activation' >&2
  exit 1
}
"$tmp/bin/dry-run"
[[ -e "$tmp/marker/build" ]] || { echo '--dry-run did not build the closure' >&2; exit 1; }
[[ ! -e "$tmp/marker/sudo" && ! -e "$tmp/marker/activation" ]] || {
  echo '--dry-run invoked sudo or activation' >&2
  exit 1
}
[[ $EUID != 0 ]] || { echo 'run these checks as an ordinary user' >&2; exit 1; }
export MOCK_FQDN=homelable.test
expect_blocked() {
  if "$switch" >"$tmp/block.out" 2>&1; then
    echo 'unexpected activation success' >&2
    exit 1
  fi
  grep -Fq "activation blocked: TLS enrollment missing or invalid for $MOCK_FQDN" "$tmp/block.out"
  [[ ! -e "$tmp/marker/sudo" && ! -e "$tmp/marker/activation" ]]
}
expect_blocked
rm "$tmp/marker/build"
"$switch" --dry-run >"$tmp/dry.out" 2>&1
grep -Fq "WARNING: activation blocked: TLS enrollment missing or invalid for $MOCK_FQDN" "$tmp/dry.out"
[[ -e "$tmp/marker/build" ]]
openssl="$MOCK_OPENSSL/bin/openssl"
"$openssl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
  -subj /CN=TestCA -days 1 -keyout "$tmp/ca.key" -out "$tmp/identity/ca.pem"
"$openssl" req -new -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
  -subj "/CN=$MOCK_FQDN" -addext "subjectAltName=DNS:$MOCK_FQDN" \
  -keyout "$tmp/leaf.key" -out "$tmp/leaf.csr"
"$openssl" x509 -req -in "$tmp/leaf.csr" -copy_extensions copy -days 1 \
  -CA "$tmp/identity/ca.pem" -CAkey "$tmp/ca.key" -out "$tmp/identity/fullchain.pem"
MOCK_FQDN=wrong.test expect_blocked
"$switch" --check >"$tmp/valid.out"
grep -Fq "$tmp/identity/fullchain.pem: OK" "$tmp/valid.out"
"$openssl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -noenc \
  -subj /CN=WrongCA -days 1 -keyout "$tmp/wrong.key" -out "$tmp/identity/ca.pem"
expect_blocked
rm "$tmp/identity/ca.pem"
expect_blocked
printf 'R640 switch contract checks passed.\n'
