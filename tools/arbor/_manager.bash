# shellcheck shell=bash
# Shared locked Manager and package resolution for the Arbor launchers.
if ! command -v nix >/dev/null 2>&1; then
  echo 'arbor: Nix is unavailable; install Nix and enable flakes' >&2
  exit 1
fi

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd -P)
flake_ref=$root
if [[ -e $root/.git ]]; then
  # Use Git's file set so ignored images and worktrees stay out of the store.
  flake_ref=${root//%/%25}
  flake_ref=${flake_ref//\?/%3F}
  flake_ref=${flake_ref//\#/%23}
  flake_ref=${flake_ref// /%20}
  flake_ref="git+file://$flake_ref"
fi

arbor_build() {
  NIX_ARBOR_TOOLS_FLAKE="$flake_ref" nix build --no-link --print-out-paths --no-write-lock-file --impure --expr "$1"
}

manager() {
  local package
  # shellcheck disable=SC2016 # Nix expands builtins.currentSystem.
  package=$(arbor_build \
    '(builtins.getFlake (builtins.getEnv "NIX_ARBOR_TOOLS_FLAKE")).inputs.arbor-manager.packages.${builtins.currentSystem}.default') || {
      echo 'arbor: locked Manager package is unavailable (check Nix and flake inputs)' >&2
      return 1
    }
  "$package/bin/arbor-manager" "$@"
}
