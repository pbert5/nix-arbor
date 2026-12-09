set -euo pipefail
die() { printf 'ga peer: %s\n' "$*" >&2; exit 2; }
action=${1:-help}
if (( $# )); then shift; fi
case "$action" in
  h|help|--help)
    cat <<'HELP'
ga peer list                         list Tor/Iroh remote names
ga peer check                        check the installed tools
ga peer tor-client                   start a local SOCKS client (foreground)
ga peer enable iroh                  enable Iroh in this repository
ga peer serve                        start configured peer listeners
ga peer pair NAME                    pair interactively with a trusted peer
ga peer link NAME                    enter a peer address at a private prompt
ga peer fetch NAME                   fetch Git metadata from a named peer
ga peer get NAME -- PATH...          get selected files from that peer
ga peer copy NAME -- PATH...         send selected files to that peer
HELP
    exit ;;
  check)
    (( $# == 0 )) || die 'check takes no arguments'
    git-annex version --raw; printf '\n'
    for tool in git-remote-tor-annex git-remote-p2p-annex git-annex-p2p-iroh dumbpipe tor wormhole; do command -v "$tool"; done
    dumbpipe generate-ticket --help >/dev/null
    printf "Iroh ticket support: available\n"; exit ;;
  tor-client)
    (( $# == 0 )) || die 'tor-client takes no arguments'
    umask 077
    mkdir -p "$HOME/.tor-client"
    printf "# Dedicated annex peer client\n" > "$HOME/.tor-client/torrc"
    exec tor -f "$HOME/.tor-client/torrc" --DataDirectory "$HOME/.tor-client" --SocksPort 127.0.0.1:9050 --ClientOnly 1 ;;
esac
git rev-parse --is-inside-work-tree | grep -qx true || die 'open a Git working tree first'
git config --local --get annex.uuid >/dev/null || die 'initialize Git-annex first'
transport() {
  case "$1" in
    tor-annex::*|p2p-annex::tor:*) printf 'Tor' ;;
    p2p-annex::iroh:*) printf 'Iroh' ;;
    *) return 1 ;;
  esac
}
case "$action" in
  list)
    (( $# == 0 )) || die 'list takes no arguments'
    git remote | while IFS= read -r name; do
      url=$(git remote get-url -- "$name") || continue
      if kind=$(transport "$url"); then printf '%s\t%s\n' "$name" "$kind"; fi
    done ;;
  enable)
    [[ $# == 1 && $1 == iroh ]] || die 'enable takes iroh; incoming Tor needs a preconfigured onion service'
    exec git-annex p2p --enable iroh ;;
  serve)
    (( $# == 0 )) || die 'serve takes no arguments'
    exec git-annex remotedaemon ;;
  pair|link|fetch|get|copy)
    name=${1:-}
    [[ "$name" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]] || die 'provide a valid remote name'
    shift
    case "$action" in
      pair|link)
        [[ $# == 0 && -t 0 && -t 1 ]] || die 'use a private terminal prompt, not arguments, for pairing'
        if git remote get-url -- "$name" >/dev/null 2>&1; then die 'that remote name already exists'; fi
        exec git-annex p2p "--$action" --name "$name" ;;
    esac
    url=$(git remote get-url -- "$name") || die 'remote not configured'
    transport "$url" >/dev/null || die 'not a Tor or Iroh remote'
    if [[ $action == fetch ]]; then
      (( $# == 0 )) || die 'fetch takes only a remote name'
      exec git fetch -- "$name"
    fi
    [[ $# -ge 2 && $1 == -- ]] || die 'supply -- followed by at least one file'
    shift
    if [[ $action == copy ]]; then
      [[ $(git remote get-url --push -- "$name") == "$url" ]] || die 'different push destination'
      exec git-annex copy "--to=$name" -- "$@"
    else
      exec git-annex get "--from=$name" -- "$@"
    fi ;;
  *) die "unknown action: $action" ;;
esac
