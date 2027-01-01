#!/usr/bin/env bash
# Disposable pinned worker, no published ports, production volumes or credentials.
set -euo pipefail
cd "$(dirname "$0")/../.."
containers=.#nixosConfigurations.r640-0.config.virtualisation.oci-containers.containers
db_image=$(nix eval --raw "$containers.arbor-authentik-db.image")
volumes=$(nix eval --json "$containers.arbor-authentik-worker.volumes")
mounts=()
while read -r volume; do
  [[ $volume =~ ^/nix/store/[a-z0-9]+-arbor(-web|-annex|-media|-homelable)?.yaml:/blueprints/arbor(-web|-annex|-media|-homelable)?.yaml:ro$ ]]
  test -f "${volume%%:*}" || { echo "Build the R640 blueprints before this test" >&2; exit 1; }
  mounts+=(-v "$volume")
done < <(jq -r '.[] | select(contains(":/blueprints/"))' <<<"$volumes")
[[ ${#mounts[@]} == 10 ]]
export ARBOR_TEST_MEDIA=$(nix eval --json --file apps/media/grants.nix)
export ARBOR_HOMELABLE_URL=$(nix eval --raw .#nixosConfigurations.r640-0.config.arbor.services.snapshot.services.homelable.url)
lab="arbor-mfa-test-$$-$RANDOM"
docker network create --internal "$lab" >/dev/null
cleanup() {
  if [[ -n ${server:-} ]]; then docker stop -t 5 "$server" >/dev/null; fi
  if [[ -n ${worker:-} ]]; then docker stop -t 5 "$worker" >/dev/null; fi
  if [[ -n ${db:-} ]]; then docker stop -t 5 "$db" >/dev/null; fi
  docker network rm "$lab" >/dev/null
}
trap cleanup EXIT
db=$(docker run --pull=never --rm -d --network "$lab" --name "$lab-db" \
  --tmpfs /var/lib/postgresql/data:rw -e POSTGRES_HOST_AUTH_METHOD=trust \
  -e POSTGRES_USER=authentik "$db_image")
test_secret() { od -An -N32 -tx1 /dev/urandom | tr -d ' \n'; }
export AUTHENTIK_SECRET_KEY AUTHENTIK_BOOTSTRAP_PASSWORD
AUTHENTIK_SECRET_KEY=$(test_secret)
AUTHENTIK_BOOTSTRAP_PASSWORD=$(test_secret)
shared=(--pull=never --rm -d --network "$lab" -e AUTHENTIK_SECRET_KEY \
  -e AUTHENTIK_WEB__BASE_URL=https://auth.arbor.home.arpa \
  -e AUTHENTIK_POSTGRESQL__HOST="$lab-db" -e AUTHENTIK_POSTGRESQL__PASSWORD=example \
  -e AUTHENTIK_POSTGRESQL__USER=authentik -e AUTHENTIK_POSTGRESQL__NAME=authentik)
worker=$(docker run "${shared[@]}" --name "$lab" -e AUTHENTIK_BOOTSTRAP_PASSWORD \
  -e AUTHENTIK_WORKER__PROCESSES=1 "${mounts[@]}" "$(cat apps/authentik/image)" worker)
# The stock source guards can finish importing after the brand appears.
for ((trial=0; trial<120; trial++)); do
  if [[ $(docker exec "$db" psql -U authentik -Atc "
      SELECT count(*) FROM authentik_flows_flow
      WHERE slug IN ('default-source-authentication', 'default-source-enrollment',
                     'default-provider-authorization-implicit-consent', 'default-authentication-flow', 'default-user-settings-flow',
                     'default-authenticator-totp-setup', 'default-authenticator-static-setup',
                     'default-authenticator-webauthn-setup')
      AND EXISTS (SELECT 1 FROM authentik_brands_brand)" 2>/dev/null) == 8 ]]; then
    break
  fi
  sleep 5
done
(( trial < 120 )) || { echo "Timed out importing default Authentik flows" >&2; exit 1; }
{
  # Start with the deployed web batch and then upgrade it twice.
  cat apps/authentik/{seed-users,passkeys,recovery,claims,oidc,authentik-homepage,account}.py
  echo 'environ["ARBOR_WEB_APPS"] = json.dumps({**json.loads(environ["ARBOR_WEB_APPS"]), "t320-0": "annex"})'
  echo 'bootstrap()'
  echo 'environ["ARBOR_MEDIA_APPS"] = environ["ARBOR_TEST_MEDIA"]'
  echo 'bootstrap()'
  echo 'bootstrap()'
  cat tests/services/authentik-annex.py
  cat tests/services/authentik-homelable.py
  cat apps/authentik/check-admin.py
  cat tests/services/authentik-{claims,mfa,admin}.py
  sed '/^try:$/,$d' apps/authentik/developer-apps.py
  cat tests/services/authentik-developer.py
} | docker exec -i -e ARBOR_TEST_MEDIA -e ARBOR_HOMELABLE_URL -e 'ARBOR_USERS={"synthetic":"Test","ash":"Ash","madeline":"Madeline"}' \
  -e 'ARBOR_WEB_APPS={"depot":"warhammer","launcher":"warhammer","munda":"warhammer","grafana":"grafana","romm":"romm"}' \
  "$worker" ak shell 2>&1 | sed -n '/^PASS /p; /^  File "<string>"/p; /^AssertionError/p'

# Exercise the pinned forward-auth headers and the actual stdin contract.
server=$(docker run "${shared[@]}" --name "$lab-server" -e AUTHENTIK_WEB__WORKERS=1 \
  "$(cat apps/authentik/image)" server)
for ((trial=0; trial<60; trial++)); do
  [[ $(docker inspect -f '{{.State.Health.Status}}' "$server") == healthy ]] && break
  sleep 3
done
(( trial < 60 )) || { echo "Timed out starting test outpost" >&2; exit 1; }
result=$(docker exec -i -e LAB="$lab" -e ARBOR_HOMELABLE_URL "$worker" ak shell <tests/services/authentik-outpost.py \
  2>/dev/null | sed -n 's/^OUTPOST=//p' | \
  docker exec -i "$worker" ak shell -c "$(cat apps/authentik/check-admin.py)" 2>/dev/null | \
  sed -n '/^ARBOR_ADMIN=/p')
[[ $result == ARBOR_ADMIN=yes ]] || { echo "Test outpost session was denied" >&2; exit 1; }
echo 'PASS real outpost returns the exact subject and session verified by the worker'
