# Host-side implementation of the Registry action scripts, also streamed over SSH.
set -euo pipefail
shopt -s inherit_errexit

die() { echo "registry: $*" >&2; exit 1; }
property() { systemctl show "$1" --property="$2" --value; }
config=/etc/arbor-registry/config.json
registry=arbor-registry.service
transport=arbor-registry-transport.service

check_path() {
  local path=$1 owner=$2 mode=$3 kind=$4 actual
  actual=$(LC_ALL=C "${privilege[@]}" -- stat -c '%U:%G:%a:%F' -- "$path")
  [[ $actual == "$owner:arbor-registry:$mode:$kind" ]] || die "unsafe owner, type or permissions for $path"
}

check_units() {
  local unit state enabled active start pattern env setting dir
  local profile expected_user pid runtime_mode token_mode peers listen
  profile=$(jq -er 'if has("serviceProfile") then .serviceProfile else "legacy" end' "$config")
  case $profile in
    legacy) runtime_mode=755; token_mode=600 ;;
    isolated-v1) runtime_mode=750; token_mode=640 ;;
    *) die 'unknown Registry service profile' ;;
  esac
  for unit in "$registry" "$transport"; do
    state=${unit%.service}-canary-v1
    enabled=$(property "$unit" UnitFileState)
    active=$(property "$unit" ActiveState)
    echo "$host $unit: $enabled, $active" >&2
    [[ $enabled == enabled && $active == active ]] || die "$unit must be enabled and active"
    expected_user=arbor-registry
    if [[ $profile == isolated-v1 && $unit == "$transport" ]]; then expected_user=arbor-registry-transport; fi
    pid=$(property "$unit" MainPID)
    [[ $pid =~ ^[1-9][0-9]*$ && $(property "$unit" User) == "$expected_user" &&
       $(property "$unit" Group) == arbor-registry && $(property "$unit" StateDirectory) == "$state" &&
       $("${privilege[@]}" -- stat -c %U -- "/proc/$pid") == "$expected_user" ]] ||
      die "unexpected owner or StateDirectory for $unit"
    dir=/var/lib/$state
    [[ $(realpath -e -- "$dir") == "$dir" ]] && test -d "$dir" || die "unexpected state path for $unit"
    check_path "$dir" "$expected_user" 700 directory
    check_path "/run/${unit%.service}" "$expected_user" "$runtime_mode" directory
    if [[ $unit == "$transport" ]]; then
      check_path /run/arbor-registry-transport/transport.sock "$expected_user" 660 socket
    else
      check_path /run/arbor-registry/registry.sock "$expected_user" 660 socket
      check_path /run/arbor-registry/socket-token "$expected_user" "$token_mode" 'regular file'
      "${privilege[@]}" -- test -s /run/arbor-registry/socket-token || die 'empty Registry token'
    fi
  done
  jq -e '(has("keyDir") or has("stream") | not) and
    .stateDir == "/var/lib/arbor-registry-canary-v1" and
    .bootstrapAuthoritiesFile == (.stateDir + "/bootstrap-authorities.json") and .authorityIssuers == [] and
    .socket == "/run/arbor-registry/registry.sock" and .tokenFile == "/run/arbor-registry/socket-token" and
    .transportSocket == "/run/arbor-registry-transport/transport.sock"' "$config" >/dev/null ||
    die 'unexpected Registry config'
  listen=; peers=; connected=false
  if [[ $profile == isolated-v1 ]]; then
    jq -e '
      def private: test("^/ip4/(10[.]|192[.]168[.]|172[.](1[6-9]|2[0-9]|3[01])[.]|127[.])")
        and (split("/")[2] | split(".") | length == 4 and all(.[]; test("^[0-9]{1,3}$") and tonumber < 256))
        and (split("/")[4] | tonumber <= 65535);
      (.pairedRoute == false and .transportListen == [] and .transportBootstrapPeers == []) or
      .pairedRoute == true and
      ((.transportListen | type == "array" and length == 1 and
         all(.[]; test("^/ip4/[0-9.]+/tcp/[1-9][0-9]{0,4}$") and private)) and
       (.transportBootstrapPeers | type == "array" and length == 1 and
         all(.[]; test("^/ip4/[0-9.]+/tcp/[1-9][0-9]{0,4}/p2p/12D3KooW[1-9A-HJ-NP-Za-km-z]{44}$") and private)))' "$config" >/dev/null || die 'invalid private transport route'
    listen=$(jq -r '.transportListen | join(",")' "$config")
    peers=$(jq -r '.transportBootstrapPeers | join(",")' "$config")
  fi
  local env_files unset_env
  env_files=$(property "$transport" EnvironmentFiles)
  unset_env=$(property "$transport" UnsetEnvironment)
  [[ -z $env_files && -z $unset_env ]] || die 'transport environment overrides require review'
  env=" $(property "$transport" Environment) "
  if [[ $profile == isolated-v1 ]]; then
    local paired=0
    if [[ -n $peers ]]; then paired=1; connected=true; fi
    [[ $env == *" ARBOR_REGISTRY_PAIRED_ROUTE=$paired "* &&
       ${env#*" ARBOR_REGISTRY_PAIRED_ROUTE="} != *" ARBOR_REGISTRY_PAIRED_ROUTE="* ]] ||
       die 'unexpected pairing transport mode'
  fi
  for setting in ARBOR_REGISTRY_STATE_DIR=/var/lib/arbor-registry-transport-canary-v1 \
      "ARBOR_REGISTRY_LISTEN=$listen" "ARBOR_REGISTRY_BOOTSTRAP_PEERS=$peers" 'ARBOR_REGISTRY_DATABASE_ADDRESSES={}' \
      ARBOR_REGISTRY_REALM_ID=nix-arbor-live-v1 ARBOR_REGISTRY_PROTOCOL_EPOCH=1 ARBOR_REGISTRY_SOCKET=/run/arbor-registry-transport/transport.sock \
      ARBOR_REGISTRY_SOCKET_TOKEN_FILE=/run/arbor-registry/socket-token; do
    local key=${setting%%=*}
    [[ $env == *" $setting "* && ${env#*" $key="} != *" $key="* ]] || die 'unexpected transport configuration'
  done
  for unit in arbor-runtime-status.timer arbor-runtime-status.service; do
    [[ $(property "$unit" LoadState) == masked ]] || die "$unit must be masked"
  done
  start=$(property "$registry" ExecStart)
  pattern='^\{ path=(/nix/store/[a-z0-9]+-[^ /;]+/bin)/arbor-registryd ; argv\[\]=([^ ]+) --config=/etc/arbor-registry/config.json ;'
  [[ $start =~ $pattern ]] || die 'unrecognized Registry ExecStart'
  [[ ${BASH_REMATCH[2]} == "${BASH_REMATCH[1]}/arbor-registryd" ]] || die 'unexpected Registry executable'
  adapter=${BASH_REMATCH[1]}/arbor-registry-manager-adapter
  test -x "$adapter" || die 'running Registry package has no Manager adapter'
}

call_adapter() {
  local op=$1 data='{}'
  case $op in
    identity/init-self) data=$(jq -nc --arg node "$host" '{nodeId:$node,domain:"nix-arbor-live-v1"}') ;;
    registry/summary) data=$(jq -nc --arg node "$host" '{nodeId:$node}') ;;
  esac
  jq -nc --arg op "$op" --argjson data "$data" \
    '{protocol:"arbor-manager/runtime-adapter",version:1,operation:$op,data:$data}' |
    "${privilege[@]}" -u arbor-registry -- "$adapter" --config "$config"
}

# Allow only the pinned public response shapes. Never echo an unvalidated reply.
validate() {
  jq -ces --argjson connected "$connected" --arg host "$host" --arg op "$1" '
    def nonneg: type == "number" and . >= 0 and . == floor;
    def emptyInspect: $op == "identity/inspect" and
      keys == ["format","initialized","localGenesis","nodeId","operation","status","version"] and
      .nodeId == null and .initialized == false and .localGenesis == false;
    def snapshot: keys == ["format","generation","initialized","localGenesis","nodeId","operation",
      "parents","peers","projection","publicFingerprint","records","selfRooted","status","version"] and
      .nodeId == $host and .peers == 0 and
      (.parents == 0 or (.initialized == true and $host == "eVolver" and .parents == 1)) and
      (.records | keys == ["accepted","quarantined","total"] and all(.[]; nonneg)
        and .total <= 9007199254740991 and .total == (.accepted + .quarantined)
        and (.quarantined == 0 or ($connected and .quarantined <= 10000))) and
      (.projection | keys == ["total"] and (.total | nonneg)) and
      .projection.total <= .records.accepted and
      ((.initialized == true and .localGenesis == true and .selfRooted == true and .generation == 1 and
        .records.accepted >= 1 and .projection.total >= 1 and
        (.publicFingerprint | type == "string" and test("^[a-f0-9]{64}$") and length == 64)) or
       ($op == "registry/summary" and .initialized == false and .localGenesis == false and .selfRooted == false
        and has("generation") and .generation == null and has("publicFingerprint") and .publicFingerprint == null
        and .records.total == 0));
    select(length == 1) | .[0] |
    select(.format == "arbor-manager/runtime-response" and .version == 1 and .status == "accepted" and
      .operation == $op and (emptyInspect or snapshot)) |
    {nodeId,initialized,localGenesis} + (if .nodeId == null then {} else
      {generation,publicFingerprint,selfRooted,parents,peers,records,projection} end)
  ' 2>/dev/null || die "unexpected $1 response or conflicting local state on $host"
}

query() {
  local raw
  raw=$(call_adapter "$1") || die "$1 failed on $host; check service, sudo and identity conflicts"
  validate "$1" <<<"$raw"
}

identity() { jq -cS 'del(.records,.projection)'; }

run() {
  local connected=false action=$1 host=$2 adapter before after summary raw attempt listener
  local -a privilege=(sudo)
  case $3 in local) ;; remote) privilege+=(-n) ;; *) die 'unknown execution route' ;; esac
  [[ $(hostname) == "$host" ]] || die "expected hostname $host"
  check_units
  case $action in
    status) echo "$host Registry canary configuration verified"; return ;;
  esac
  before=$(query identity/inspect)
  case $action in
    inspect) echo "$before"; return ;;
    summary|init-self)
      summary=$(query registry/summary)
      if [[ $(jq -r .initialized <<<"$before") == true ]]; then
        [[ $(identity <<<"$summary") == "$(identity <<<"$before")" ]] || die 'inspect and summary disagree'
      else
        [[ $(jq -r .initialized <<<"$summary") == false ]] || die 'inspect and summary disagree'
      fi
      if [[ $action == summary ]]; then echo "$summary"; return; fi
      # The daemon checks for unclaimed keys and verifies the domain on repeats.
      after=$(query identity/init-self)
      if [[ $(jq -r .initialized <<<"$before") == true ]]; then
        [[ $(identity <<<"$before") == "$(identity <<<"$after")" ]] || die 'existing identity changed during init-self'
      fi
      summary=$(query registry/summary)
      [[ $(identity <<<"$after") == "$(identity <<<"$summary")" ]] || die 'post-init identity mismatch'
      echo "$summary"
      ;;
    restart-check)
      [[ $(jq -r .initialized <<<"$before") == true ]] || die 'restart-check requires an initialized identity'
      command -v ss >/dev/null || die 'restart-check requires ss to verify the transport listener'
      "${privilege[@]}" -- systemctl restart "$transport" "$registry"
      for attempt in {1..10}; do
        if listener=$(ss -Hxl src /run/arbor-registry-transport/transport.sock) &&
            [[ -n $listener ]] && raw=$(call_adapter identity/inspect); then
          after=$(validate identity/inspect <<<"$raw")
          [[ $(identity <<<"$before") == "$(identity <<<"$after")" ]] || die 'identity changed after restart'
          check_units
          echo "$after"
          return
        fi
        (( attempt == 10 )) || sleep 1
      done
      die 'transport listener or Registry adapter unavailable after restart'
      ;;
    *) die 'unknown Registry command' ;;
  esac
}

run "$@"
