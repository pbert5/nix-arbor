#!/usr/bin/env bash
set -euo pipefail
mountpoint -q -- "$1" || { echo "Mount the Hydrus disk first" >&2; exit 1; }
[[ $(realpath -e -- "$1") == "$1" && $(realpath -e -- "$2") == "$2" ]] || exit 1
for file in client.db client.master.db client.mappings.db client.caches.db; do
  [[ -f $2/$file && -s $2/$file && ! -L $2/$file ]] ||
    { echo "Missing or unsafe Hydrus database component $file" >&2; exit 1; }
done
[[ -d $2/client_files && ! -L $2/client_files ]] ||
  { echo 'Restore client_files before starting Hydrus' >&2; exit 1; }
