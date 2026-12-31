usage() {
  echo "Usage: sudo arbor-crowdsec {status|enroll|finish|pause}"
  echo "enroll registers this machine with CrowdSec and prints a private browser link."
  echo "After browser approval, finish enables Central API sharing and restarts CrowdSec."
  echo "Shared alerts can include source IPs. Remote decision management depends on the plan."
  echo "pause restarts in local mode, preserving the registration for finish."
}
[[ $# == 1 ]] || { usage >&2; exit 2; }
case "$1" in
  -h|--help) usage; exit 0 ;;
  status|enroll|finish|pause) ;;
  *) usage >&2; exit 2 ;;
esac

fail() { echo "$*" >&2; exit 1; }
(( EUID == 0 )) || fail "Run with sudo on the machine you want to manage."
exec 9>/run/arbor-crowdsec.lock
flock -n 9 || fail "Another CrowdSec operation is in progress."

# Keep reads and writes under the service identity, including in its data directory.
as_engine() { runuser -u "$service_user" -- "$@"; }
pending="$credentials.pending"
empty() { printf '{}' | as_engine cmp -s - "$1"; }
# Atomically swap the private registration and the empty YAML mapping.
# Neither path goes missing, even on an interrupted restart.
swap_credentials() { as_engine mv --exchange --no-copy -T "$credentials" "$pending"; }
restart() { systemctl restart crowdsec.service && systemctl is-active crowdsec.service; }

cli=(cscli)
for file in "$credentials" "$pending"; do
  as_engine test -s "$file" || fail "Missing Console state. Check crowdsec-setup.service."
done
if empty "$credentials"; then
  mode=local
elif empty "$pending"; then
  mode=online
else
  fail "Both live and pending credentials exist. Inspect locally."
fi

# Repeat the restart even if a previous invocation already swapped files.
if [[ $1 == pause ]]; then
  if [[ $mode == online ]]; then swap_credentials; fi
  restart
  exit 0
fi
if [[ $mode == local ]]; then
  if empty "$pending"; then
    case "$1" in
      status) echo "$machine is local only. Use enroll to connect to CrowdSec Console."; exit 0 ;;
      finish) fail "Run enroll first." ;;
      enroll) as_engine cscli capi register --file "$pending" ;;
    esac
  fi
  cli+=(-c "$pending_config")
  echo "Using pending credentials. Run finish after browser approval."
fi

case "$1" in
  status) as_engine "${cli[@]}" console status ;;
  enroll)
    # Preserve Arbor's sharing settings. Quick enrollment otherwise opts
    # into additional context, manual decisions and tainted scenarios.
    as_engine "${cli[@]}" console enroll --quick --name "$machine" --disable all
    echo "After accepting in the browser, run sudo arbor-crowdsec finish."
    ;;
  finish)
    as_engine "${cli[@]}" console status -o json |
      jq -e '.console | .authenticated == true and .enrolled == true' >/dev/null ||
      fail "Could not verify Console approval. Check status and browser acceptance."
    if [[ $mode == local ]]; then swap_credentials; fi
    if ! restart; then
      swap_credentials
      restart || fail "Local configuration restored but CrowdSec failed to start. Inspect crowdsec.service."
      fail "Online startup failed. Local detection restored. Check the journal before retrying finish."
    fi
    ;;
esac
