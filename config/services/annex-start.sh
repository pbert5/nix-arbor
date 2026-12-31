# Called by systemd socket activation. Never guess a working tree.
set -euo pipefail
name=$1
repo=$2
expected=$3
shift 3
fail() { echo "Git-annex $name: $*" >&2; exit 1; }
[[ ${LISTEN_FDS:-} == 1 && ${LISTEN_PID:-} == $$ ]] || fail 'expected one systemd socket'
unset LISTEN_FDS LISTEN_PID LISTEN_FDNAMES
if [[ $expected == new && ! -e $repo && ! -L $repo ]]; then
  [[ $repo == "$HOME/archive" ]] || fail 'unexpected initialization path'
  mkdir "$repo"
  git -C "$repo" init -q
  git -C "$repo" annex init "Arbor $name"
  git -C "$repo" annex wanted . present
fi

check_repo() {
  local dir=$1 expected_uuid=$2
  [[ $(realpath -e "$dir") == "$dir" && -d $dir/.git/annex && ! -L $dir/.git && ! -L $dir/.git/annex ]] ||
    fail 'existing working tree required'
  [[ $(git -C "$dir" rev-parse --show-toplevel) == "$dir" ]] || fail 'wrong working tree'
  uuid=$(git -C "$dir" config --local --no-includes --get annex.uuid)
  [[ -n $uuid && ( $expected_uuid == new || $uuid == "$expected_uuid" ) ]] || fail 'wrong repository UUID'
  [[ $(git -C "$dir" config --local --get annex.version) == 10 ]] || fail 'review repository format'
}
# The peer disk must be the expected repository too.
while (( $# )); do
  check_repo "$1" "$2"
  shift 2
done
check_repo "$repo" "$expected"
export ARBOR_ANNEX_PRIMARY=$repo ARBOR_ANNEX_SELECTION="$HOME/next-repository"
# The native repository switcher can also open repositories created in this
# instance's private state. A fresh activation otherwise opens the primary.
if [[ -f $ARBOR_ANNEX_SELECTION ]]; then
  IFS= read -r selected < "$ARBOR_ANNEX_SELECTION"
  rm -- "$ARBOR_ANNEX_SELECTION"
  # Native Restart reports the working tree relative to itself.
  if [[ $selected == . ]]; then
    IFS= read -r selected < "$HOME/current-repository"
  fi
  if [[ $selected != "$repo" ]]; then
    [[ $selected == "$HOME/"* ]] || fail 'unexpected repository selection'
    check_repo "$selected" new
    repo=$selected
  fi
fi
current=$(mktemp "$HOME/current-repository.XXXXXXXX")
printf '%s\n' "$repo" > "$current"
mv -T "$current" "$HOME/current-repository"
cd "$repo"
# Keep the lab's tape protections in force even if a disk's config drifts.
# No external LTFS helper, library mount, devices or container socket is exposed.
options=()
export ARBOR_ANNEX_TAPE=""
while read -r key kind; do
  [[ ${kind,,} == ltfs ]] || continue
  remote=${key%.annex-externaltype}
  tape_uuid=$(git config --local --get "$remote.annex-uuid") || fail 'missing tape UUID'
  [[ -n $tape_uuid ]] || fail 'empty tape UUID'
  ARBOR_ANNEX_TAPE+="${remote#remote.}"$'\n'"$tape_uuid"$'\n'
  options+=(-c "$remote.annex-ignore=true" -c "$remote.annex-sync=false")
done < <(git config --local --get-regexp '^remote\..*\.annex-externaltype$' || true)
export ARBOR_ANNEX_PRESENT="${ARBOR_ANNEX_PRESENT:-} $uuid"
exec git-annex webapp --listen="/annex/$name" "${options[@]}"
