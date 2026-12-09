set -euo pipefail
case ${1:-h} in
  h|help|--help)
    cat <<'HELP'
ga i [PATH]                  repository or file info
ga s [PATH]                  short Git status
ga w PATH                    show known copies (whereis)
ga k PATH                    show content key (lookupkey)
ga f [PATH]                  list tracked annex files
ga m PATH                    inspect or edit metadata (use git-annex flags)
ga browse                    open the git-annex web interface on request
ga peer h                    Tor and Iroh commands
ga COMMAND [ARG...]          pass through to Git-annex
HELP
    exit ;;
  peer|p2p) shift; exec annex-peer "$@" ;;
  s|status) shift; exec git status --short "$@" ;;
  i) shift; exec git annex info "$@" ;;
  w) shift; exec git annex whereis "$@" ;;
  k) shift; exec git annex lookupkey "$@" ;;
  f) shift; exec git annex find "$@" ;;
  m) shift; exec git annex metadata "$@" ;;
  browse) shift; exec git annex webapp "$@" ;;
  *) exec git annex "$@" ;;
esac
