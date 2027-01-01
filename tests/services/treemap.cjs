// Exercise the deployed script without a browser or a Grafana session.
const assert = require("node:assert/strict");
const vm = require("node:vm");
const button = {disabled: true};
const app = vm.createContext({
  URLSearchParams,
  ResizeObserver: class {},
  document: {getElementById(id) {assert.equal(id, "refresh"); return button;}},
  setInterval(callback, ms) {
    assert.equal(callback, button.onclick);
    assert.equal(ms, 60000);
  },
});
vm.runInContext(require("node:fs").readFileSync(process.argv[2], "utf8"), app);

const samples = [];
function sample(name, n, labels = {}) {
  samples.push({metric: {instance: "host", __name__: name, ...labels}, value: [1, String(n)]});
}
function mount(device, path, size, free, available) {
  for (const [name, n] of Object.entries({size_bytes: size, free_bytes: free, avail_bytes: available})) {
    if (n !== undefined) sample("node_filesystem_" + name, n * 1e9, {device, mountpoint: path, fstype: "zfs"});
  }
}
sample("up", 1);
sample("up", 0, {instance: "offline"});
sample("node_zfs_zpool_state", 1, {zpool: "pool", state: "online"});
sample("node_zfs_zpool_state", 0, {zpool: "pool", state: "degraded"});
mount("pool/a", "/alias", 100, 25, 20);
mount("pool/a", "/a", 100, 25, 20);
mount("pool/b", "/b", 45, 20, 20);
mount("pool/c", "/c", 20.001, 20, 20);
mount("pool/d", "/empty", 20, 20, 20);
mount("pool/e", "/partial", 10);
mount("pool/f", "/invalid", 10, 12, 10);

const [host, offline] = app.inventory(samples);
assert.equal(offline.up, false);
assert.equal(host.pools.length, 1);
assert.equal(host.pools[0].state, "online");
assert.equal(host.unavailable, 2);
assert.deepEqual(Array.from(host.rows, r => r.path), ["/a", "/b", "/c", "/empty"]);
assert.equal(host.rows[0].full, 80);
assert.equal(host.rows[0].used, 75e9);
assert.equal(vm.runInContext("pair", app)(host.rows[0]), "75 / 100 GB");
assert.equal(vm.runInContext("pair", app)(host.rows[2]), "<0.01 / 20 GB");

for (const [width, height] of [[900, 300], [300, 900]]) {
  const boxes = [];
  app.partition(host.rows.filter(r => r.used), 0, 0, width, height, (row, x, y, w, h) => {
    assert.ok(x >= 0 && y >= 0 && x + w <= width && y + h <= height);
    assert.ok(Math.abs(w * h / (width * height) - row.used / 100.001e9) < 1e-10);
    for (const b of boxes) {
      assert.ok(x >= b.right || x + w <= b.x || y >= b.bottom || y + h <= b.y);
    }
    boxes.push({x, y, right: x+w, bottom: y+h});
  });
  assert.equal(boxes.length, 3);
}
