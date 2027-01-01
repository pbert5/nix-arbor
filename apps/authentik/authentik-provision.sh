#!/usr/bin/env bash
# systemd starts the Docker units before the containers and database are ready.
set -euo pipefail
bootstrap=$1
healthy() {
  [[ $(docker inspect --type container --format '{{.State.Health.Status}}' "$1" 2>/dev/null) == healthy ]]
}

for ((attempt=1; attempt<=60; attempt++)); do
  if healthy arbor-authentik-worker && healthy arbor-authentik-server; then
    # The default flows can still be importing after the first health check.
    if docker exec -i -e ARBOR_WEB_APPS -e ARBOR_HOMELABLE_URL -e ARBOR_USERS -e ARBOR_MEDIA_APPS -e ARBOR_MEDIA_BLUEPRINT arbor-authentik-worker ak shell < "$bootstrap"; then
      exit 0
    fi
    echo "Arbor provisioning pending. Retrying after the default flows load." >&2
  elif (( attempt % 6 == 1 )); then
    echo "Waiting for the Authentik worker and server health checks." >&2
  fi
  sleep 10
done
echo "Arbor provisioning timed out. Check Authentik container health and default flows." >&2
exit 1
