"use strict";

const { host, coordination } = document.querySelector("main").dataset;
const onCoordination = location.pathname === coordination;
const section = document.getElementById(onCoordination ? "coordination" : "registry");
const title = onCoordination ? "Coordination" : "Registry";
document.querySelector("h1").textContent = title;
document.title = title + " · Nix Arbor";
document.querySelectorAll("nav a")[onCoordination ? 1 : 0].setAttribute("aria-current", "page");
section.hidden = false;

const button = document.querySelector("button");
const message = document.getElementById("message");
const sample = document.getElementById("sample");
const query = `{job="node",instance="${host}",__name__=~"arbor_registry_.+"}`;
const url = "/api/datasources/proxy/uid/arbor-prometheus/api/v1/query?" + new URLSearchParams({ query });
const timestamp = seconds => new Date(seconds * 1000).toLocaleString();

function render(data, notice) {
  message.textContent = notice;
  sample.textContent = data.sample_seconds ? "Sampled " + timestamp(data.sample_seconds) : "No current sample";
  for (const field of section.querySelectorAll("dd")) {
    const key = field.dataset.key;
    const value = data[key];
    field.className = "";
    if (value === undefined) {
      field.textContent = "—";
    } else if (key === "sync_state") {
      field.textContent = ["Error", "OK", "Idle"][value];
      field.className = value === 1 ? "ok" : "warning";
    } else if (key === "sync_attempt_seconds") {
      field.textContent = timestamp(value);
    } else if (["initialized", "local_genesis", "self_rooted"].includes(key)) {
      field.textContent = value ? "Yes" : "No";
    } else {
      field.textContent = value.toLocaleString();
      if (key === "quarantined" && value > 0) field.className = "warning";
    }
  }
}

async function refresh() {
  if (button.disabled) return;
  button.disabled = true;
  try {
    const response = await fetch(url, { cache: "no-store", signal: AbortSignal.timeout(10000) });
    if (response.status === 401 || response.status === 403) {
      render({}, "Access expired or denied. Reload this page to check your Grafana login.");
      return;
    }
    if (!response.ok) throw new Error();
    const { data: { result } } = await response.json();
    const data = {};
    for (const { metric, value } of result) {
      const number = Number(value[1]);
      if (Number.isSafeInteger(number) && number >= 0) {
        data[metric.__name__.slice("arbor_registry_".length)] = number;
      }
    }
    // Compare against Prometheus evaluation time, independent of the browser clock.
    const age = result[0]?.value[0] - data.sample_seconds;
    if (!(age > -60 && age < 180)) {
      render({}, "No recent sample. Check the Registry collector and Node Exporter.");
      return;
    }
    const sources = onCoordination ? ["summary", "worker", "transport"] : ["summary"];
    const missing = sources.filter(key => data[key + "_success"] !== 1);
    render(data, missing.length ? "Unavailable reads · " + missing.join(", ") : "");
  } catch {
    render({}, "Unable to load metrics. Check Grafana and retry.");
  } finally {
    button.disabled = false;
  }
}

button.addEventListener("click", refresh);
setInterval(refresh, 60000);
refresh();
