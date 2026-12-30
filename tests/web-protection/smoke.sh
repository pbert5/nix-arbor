#!/usr/bin/env bash
set -euo pipefail
export RELAY_SOURCE="${1:?absolute path to Depot relay server.mjs}"
overlay="${2:?absolute path to generated Compose overlay}"
compose() {
  docker compose -p "arbor-smoke-$$" -f "$(dirname "$0")/compose.yaml" -f "$overlay" "$@"
}
trap 'compose down -t 2 -v' EXIT
compose up -d --pull never
toggle() {
  compose exec -T depot-lan node -e '
    const req = require("http").request({
      socketPath: "/tmp/control.sock", method: "PUT", path: "/api/depot-lan-access",
      headers: {host:"127.0.0.1:19096", origin:"http://127.0.0.1:19096", "content-type":"application/json"}
    }, res => { if (res.statusCode !== 200) process.exit(1) })
    req.end(JSON.stringify({enabled: process.argv[1] === "on"}))
  ' "$1"
}
closed() {
  compose exec -T web node -e '
    const s=require("net").connect(19096,"depot-lan",()=>process.exit(1))
    s.on("error",e=>process.exit(e.code === "ECONNREFUSED" ? 0 : 1))
  '
}
check_open() {
  compose exec -T web node -e '
  const assert = require("node:assert/strict")
  const ip = Object.values(require("os").networkInterfaces()).flat().find(a=>!a.internal && a.family==="IPv4").address
  async function check() {
    const r = await fetch("http://depot-lan:19096/smoke", {headers:{"X-Forwarded-For":"203.0.113.1"}})
    assert.equal(await r.text(), ip)
    assert.equal((await fetch("http://depot-lan:19096/api/depot-lan-access")).status,404)
    console.log("Verified source", ip)
  }
  check()
'
}
closed
toggle on
check_open
for service in depot-lan depot-protection crash; do
  if [[ "$service" == depot-protection ]]; then
    compose stop -t 2 depot-protection
    # A missing inspector must never fall back to the original HTTP upstream.
    compose exec -T web node -e '
      fetch("http://depot-lan:19096/smoke", {signal:AbortSignal.timeout(3000)})
        .then(() => process.exit(1), () => process.exit(0))
    '
    compose start depot-protection
  elif [[ "$service" == crash ]]; then
    compose kill -s SIGKILL depot-protection
    compose start depot-protection
  else
    compose restart -t 2 "$service"
  fi
  for try in {1..20}; do
    if check_open 2>/dev/null; then break; fi
    sleep .25
  done
  check_open
done
toggle off
closed
