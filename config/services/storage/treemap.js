"use strict";

// Keep all measurements at one Prometheus evaluation time. No raw disk labels,
// paths supplied by the browser or service credentials enter the query.
const query = `up{job="node"} or node_zfs_zpool_state{job="node"} or
  {job="node",__name__=~"node_filesystem_(size_bytes|free_bytes|avail_bytes|readonly|device_error)",
   fstype!~"tmpfs|devtmpfs|overlay|squashfs|ramfs|autofs",mountpoint!~"/nix/store|.*/zfs/graph/.*"}`;
const url = "/api/datasources/proxy/uid/arbor-prometheus/api/v1/query?" + new URLSearchParams({query});
const palette = ["#096f85", "#6042a4", "#a8493a", "#205ba3", "#13755c", "#a43567", "#87601c", "#53658d"];
const number = new Intl.NumberFormat("en-US", {maximumFractionDigits: 2});
const gb = bytes => bytes > 0 && bytes < 5e6 ? "<0.01" : number.format(bytes / 1e9);
const pct = row => row.full.toFixed(1) + "%";
const level = row => row.full >= 90 ? "bad" : row.full >= 80 ? "warn" : "";
const pair = row => gb(row.used) + " / " + gb(row.size_bytes) + " GB";

function inventory(samples) {
  const machines = new Map();
  for (const {metric: m, value} of samples) {
    if (!machines.has(m.instance)) {
      machines.set(m.instance, {name: m.instance, pools: [], mounts: new Map(), unavailable: 0});
    }
    const machine = machines.get(m.instance);
    const n = Number(value[1]);
    if (m.__name__ === "up") {
      machine.up = n === 1;
    } else if (m.__name__ === "node_zfs_zpool_state") {
      if (n === 1) machine.pools.push({name: m.zpool, state: m.state});
    } else {
      const key = JSON.stringify([m.mountpoint, m.device, m.fstype]);
      if (!machine.mounts.has(key)) {
        machine.mounts.set(key, {key, path: m.mountpoint, device: m.device, type: m.fstype});
      }
      machine.mounts.get(key)[m.__name__.slice("node_filesystem_".length)] = n;
    }
  }
  for (const machine of machines.values()) {
    const devices = new Set();
    machine.rows = [];
    // Count aliases of one filesystem once. Prefer the shortest mount path.
    for (const row of [...machine.mounts.values()].sort((a,b) => a.path.length - b.path.length)) {
      const {size_bytes: size, free_bytes: free, avail_bytes: avail} = row;
      if (row.device_error || ![size, free, avail].every(Number.isFinite) ||
          size <= 0 || free < 0 || free > size || avail < 0 || avail > free) {
        machine.unavailable++;
        continue;
      }
      const identity = JSON.stringify([row.type, row.device]);
      if (devices.has(identity)) continue;
      devices.add(identity);
      row.used = size - free;
      row.full = 100 * (1 - avail / size);
      row.pool = row.type === "zfs" ? row.device.split("/")[0] : "";
      machine.rows.push(row);
    }
    machine.rows.sort((a,b) => b.used - a.used || a.path.localeCompare(b.path));
    machine.rows.forEach((row, i) => { row.color = palette[i % palette.length]; });
  }
  return [...machines.values()].sort((a,b) => a.name.localeCompare(b.name));
}

// Split a descending list near half its weight along the longer axis.
// The cut is proportional to used bytes, with no minimum area for small mounts.
function partition(rows, x, y, w, h, draw) {
  if (!rows.length) return;
  if (rows.length === 1) return draw(rows[0], x, y, w, h);
  const total = rows.reduce((sum, r) => sum + r.used, 0);
  let k = 1, weight = rows[0].used;
  while (k < rows.length - 1 && weight + rows[k].used / 2 < total / 2) weight += rows[k++].used;
  const width = w >= h ? w * weight / total : w;
  const height = w >= h ? h : h * weight / total;
  partition(rows.slice(0, k), x, y, width, height, draw);
  if (w >= h) partition(rows.slice(k), x + width, y, w - width, h, draw);
  else partition(rows.slice(k), x, y + height, w, h - height, draw);
}

const el = (tag, cls, text) => {
  const node = document.createElement(tag);
  node.className = cls;
  if (text !== undefined) node.textContent = text;
  return node;
};
const byId = id => document.getElementById(id);
const selected = new Map();
const scopes = new Map();
const expanded = new Set();
let machines = [], filter = "";
const observer = new ResizeObserver(entries => {
  for (const {target} of entries) target.paint();
});

function restoreFocus(id) {
  if (id && document.activeElement === document.body) byId(id)?.focus({preventScroll: true});
}

function renderMachine(machine, index, focusId) {
  const {name, up, pools, rows} = machine;
  const card = el("article", "");
  card.style.setProperty("--accent", index % 2 ? "#bda2ff" : "#65ded2");
  const header = el("div", "host");
  header.append(el("h2", "", name));
  card.append(header);
  if (!up || !rows.length) {
    card.append(el("p", "bad", up ? "No complete capacity samples" : "Node exporter unavailable"));
    return card;
  }

  const scope = el("select", "");
  scope.id = "scope-" + name;
  scope.setAttribute("aria-label", name + " storage group");
  scope.add(new Option("All mounts", ""));
  for (const pool of new Set(rows.map(r => r.pool))) {
    scope.add(new Option(pool ? "ZFS · " + pool : "Local filesystems", pool || "/"));
  }
  scope.value = scopes.get(name) || "";
  if (scope.selectedIndex === -1) scope.selectedIndex = 0;
  scope.onchange = () => { scopes.set(name, scope.value); render(); };
  header.append(scope);
  const visible = rows.filter(r => !scope.value || (r.pool || "/") === scope.value);
  const summary = el("div", "summary");
  summary.append(el("span", "badge", visible.length + (visible.length === 1 ? " mount" : " mounts")));
  for (const pool of pools) {
    summary.append(el("span", "badge " + (pool.state === "online" ? "ok" : "bad"), pool.name + " · " + pool.state));
  }
  if (machine.unavailable) summary.append(el("span", "warn", machine.unavailable + " unavailable"));
  const map = el("div", "map");
  const detail = el("section", "");
  detail.setAttribute("aria-live", "polite");
  const list = el("div", "list");
  const labels = el("div", "row labels");
  for (const label of ["Mount", "Used / total GB", "Full"]) labels.append(el("span", "", label));
  list.append(labels);
  card.append(summary, map, detail, list);

  let current = visible.find(r => r.key === selected.get(name)) || visible[0];
  function inspect(row) {
    current = row;
    selected.set(name, row.key);
    for (const button of card.querySelectorAll("button")) {
      button.setAttribute("aria-pressed", String(button.row === row));
    }
    const title = el("div", "detail");
    const caption = el("div", "");
    const mode = row.readonly === 1 ? "read only" : row.readonly === 0 ? "writable" : "access unknown";
    caption.append(el("strong", "", row.path), el("p", "", [row.device, row.type, mode].join(" · ")));
    const link = el("a", "", "Open in Grafana ↗");
    link.id = "grafana-" + name;
    link.href = "/d/arbor-disks/disks-storage?" + new URLSearchParams({"var-machine": name, "var-mount": row.path});
    title.append(caption, link);
    const usage = el("div", "line usage");
    usage.append(el("span", "", pair(row) + " used"), el("span", level(row), pct(row) + " full"));
    const bar = el("div", "track");
    const reserved = row.free_bytes - row.avail_bytes;
    const fill = el("span", "");
    fill.style.width = 100 * row.used / row.size_bytes + "%";
    const extra = el("span", "reserve");
    extra.style.width = 100 * reserved / row.size_bytes + "%";
    bar.append(fill, extra);
    const left = gb(row.avail_bytes) + " GB available" + (reserved ? " · " + gb(reserved) + " GB reserved" : "");
    const exact = el("details", "");
    const summary = el("summary", "", "Exact bytes");
    summary.id = "bytes-" + name;
    exact.append(summary);
    for (const [label, bytes] of [["Used", row.used], ["Total", row.size_bytes],
                                  ["Available", row.avail_bytes], ["Reserved", reserved]]) {
      const line = el("div", "line");
      line.append(el("span", "", label), el("span", "", number.format(bytes)));
      exact.append(line);
    }
    exact.open = expanded.has(name);
    exact.ontoggle = () => {
      if (!exact.isConnected) return;
      if (exact.open) expanded.add(name);
      else expanded.delete(name);
    };
    detail.replaceChildren(title, usage, bar, el("p", "", left), exact);
  }
  function control(row, cls) {
    const button = el("button", cls);
    button.id = cls + "-" + name + "-" + encodeURIComponent(row.key);
    button.row = row;
    button.onclick = () => inspect(row);
    button.setAttribute("aria-pressed", String(row === current));
    button.title = row.path + " · " + pair(row) + " used · " + pct(row) + " full";
    button.setAttribute("aria-label", button.title);
    return button;
  }
  for (const row of visible) {
    const button = control(row, "row");
    const path = el("span", "", row.path);
    const key = el("i", "");
    key.style.background = row.color;
    path.prepend(key);
    button.append(path, el("span", "", pair(row).replace(" GB", "")), el("span", level(row), pct(row)));
    list.append(button);
  }
  map.paint = () => {
    // The first paint is asynchronous. A resize can also replace a focused tile.
    const focused = focusId || document.activeElement.id;
    focusId = "";
    map.replaceChildren();
    const nonempty = visible.filter(r => r.used > 0);
    if (!nonempty.length) map.append(el("p", "", "No space used on these mounts."));
    partition(nonempty, 0, 0, map.clientWidth, map.clientHeight, (row, x, y, w, h) => {
      if (w < 2 || h < 2) return;
      const tile = control(row, "tile");
      Object.assign(tile.style, {left: x+"px", top: y+"px", width: w+"px", height: h+"px"});
      tile.style.setProperty("--tone", row.color);
      if (w > 62 && h > 26) tile.append(el("strong", "", row.path));
      if (w > 95 && h > 68) tile.append(el("b", "", gb(row.used) + " GB"));
      if (w > 118 && h > 101) tile.append(el("span", "", "of " + gb(row.size_bytes) + " GB"));
      map.append(tile);
    });
    restoreFocus(focused);
  };
  observer.observe(map);
  inspect(current);
  return card;
}

function render() {
  const focused = document.activeElement.id;
  observer.disconnect();
  const filters = byId("filters"), cards = byId("machines");
  filters.replaceChildren();
  cards.replaceChildren();
  if (!machines.some(m => m.name === filter)) filter = "";
  for (const name of ["", ...machines.map(m => m.name)]) {
    const button = el("button", "", name || "All machines");
    button.id = "filter-" + name;
    button.setAttribute("aria-pressed", String(filter === name));
    button.onclick = () => { filter = name; render(); };
    filters.append(button);
  }
  machines.forEach((m, index) => {
    if (!filter || filter === m.name) cards.append(renderMachine(m, index, focused));
  });
  restoreFocus(focused);
}

async function refresh() {
  const button = byId("refresh");
  if (button.disabled) return;
  button.disabled = true;
  try {
    const response = await fetch(url, {cache: "no-store", signal: AbortSignal.timeout(12000)});
    if (!response.ok) throw new Error();
    const {data: {result}} = await response.json();
    if (!result.length) throw new Error();
    machines = inventory(result);
    render();
    byId("notice").textContent = "";
    byId("fresh").textContent = "Updated " + new Date().toLocaleTimeString() + " · every minute";
  } catch {
    observer.disconnect();
    byId("machines").replaceChildren();
    byId("filters").replaceChildren();
    byId("fresh").textContent = "Unavailable";
    byId("notice").textContent = "Could not read live storage data. Reload to check your Grafana session or retry.";
  } finally {
    button.disabled = false;
  }
}
byId("refresh").onclick = refresh;
refresh();
setInterval(refresh, 60000);
