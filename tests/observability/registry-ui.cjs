// Run the shipped page script with a small DOM fixture and synthetic Grafana replies.
const assert = require("node:assert/strict");
const fields = ["connections", "peers", "sync_state"].map(key => ({ dataset: { key } }));
const elements = {
  main: { dataset: { host: "fixture", coordination: "/arbor/coordination" } },
  h1: {}, "#message": {}, "#sample": {},
  button: { addEventListener(_event, fn) { this.click = fn; } },
};
global.document = {
  querySelector: name => elements[name],
  querySelectorAll: () => [{}, { setAttribute() {} }],
  getElementById: id => elements["#" + id] ?? { querySelectorAll: () => fields },
};
global.location = { pathname: "/arbor/coordination" };
global.setInterval = () => {};
let status = 200;
const values = {
  sample_seconds: 990, summary_success: 1, transport_success: 1, worker_success: 1,
  peers: 4, connections: 0, sync_state: 1,
};
global.fetch = async url => {
  const query = new URL(url, "https://fixture").searchParams.get("query");
  assert.match(query, /instance="fixture"/);
  const result = Object.entries(values).map(([key, value]) => ({
    metric: { __name__: "arbor_registry_" + key }, value: [1000, String(value)],
  }));
  return { status, ok: status === 200, json: async () => ({ data: { result } }) };
};

async function test() {
  require(process.argv[2]);
  await new Promise(resolve => setImmediate(resolve));
  const check = expected => assert.deepEqual(fields.map(f => f.textContent), expected);
  check(["0", "4", "OK"]);
  delete values.connections;
  values.transport_success = 0;
  values.sync_state = -1;
  await elements.button.click();
  check(["—", "4", "Unknown"]);
  assert.match(elements["#message"].textContent, /transport/);
  values.sample_seconds = 800;
  await elements.button.click();
  check(["—", "—", "—"]);
  assert.match(elements["#message"].textContent, /recent sample/);
  values.sample_seconds = 999;
  status = 403;
  await elements.button.click();
  check(["—", "—", "—"]);
  assert.match(elements["#message"].textContent, /denied/);
}
test().catch(error => { console.error(error); process.exitCode = 1; });
