# Shared transport for the Registry action scripts.
set -euo pipefail

action=$1
shift
local_default=yes
case $action in
  init-self|restart-check) local_default=no ;;
esac

usage() {
  if [[ $local_default == yes ]]; then
    printf 'Usage: tools/arbor/registry/%s [r640-0|eVolver]\n\n' "$action"
    printf 'Omit the host to run on the local r640-0 or eVolver host.\n'
  else
    printf 'Usage: tools/arbor/registry/%s <r640-0|eVolver>\n\n' "$action"
  fi
  cat <<'USAGE'
An explicit eVolver target can use the root-evolver SSH alias with strict
host-key checking. Adapter calls run as arbor-registry.
Use a terminal for local sudo password prompts.
USAGE
}

case $#:${1-} in 1:-h|1:--help) usage; exit 0 ;; esac
[[ $# -le 1 ]] || { usage >&2; exit 2; }
if [[ $# == 0 && $local_default == no ]]; then
  usage >&2
  exit 2
fi
host=${1-$(hostname)}
script=$(dirname -- "${BASH_SOURCE[0]}")/_host.sh
case $host in
  r640-0) exec bash "$script" "$action" "$host" local ;;
  eVolver)
    if [[ $(hostname) == eVolver ]]; then exec bash "$script" "$action" "$host" local; fi
    exec ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=10 root-evolver bash -s -- "$action" "$host" remote <"$script" ;;
  *) usage >&2; exit 2 ;;
esac
