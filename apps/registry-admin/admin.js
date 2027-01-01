"use strict";
const $ = id => document.getElementById(id);
const auth = "https://auth.arbor.home.arpa";
const workspaces = {
  Records: ["Inspect accepted records, resolve quarantined entries and sync with approved peers.", [
    ["Current projection","registry/projection"], ["Accepted history","registry/accepted"],
    ["Quarantine reasons","registry/quarantine"], ["Worker and pending operations","registry/status"],
    ["Synchronize now","registry/sync","",true],
    ["Publish or withdraw a machine fact","facts/set","issuer name value status",true],
    ["Set or withdraw configuration intent","intent/set","issuer name value status",true],
  ]],
  Nodes: ["Choose fresh enrollment for a new node. To connect two existing identities, use Pairing.", [
    ["Inspect local identity","identity/inspect"], ["Inspect participant","registry/summary","nodeId"],
    ["Initialize new identity","identity/init-self","nodeId domain",true],
    ["Check enrollment authority","enrollment/status","authorityId"],
    ["Request enrollment","enrollment/request","nodeId platform authorityId",true],
    ["Approve request","enrollment/approve","authorityId request requestDigest",true],
    ["Finish enrollment","enrollment/finish","nodeId approval",true],
  ]],
  Pairing: ["Exchange each signed public result with the other operator. Compare both fingerprints privately before approving. Pairing alone grants no service access.", [
    ["Check status or resume","pairing/status","parent child"],
    ["1 · Offer from parent","pairing/offer","parent child",true],
    ["2 · Accept on child","pairing/accept","parent child offer",true],
    ["3 · Approve on parent","pairing/approve","parent child request",true],
    ["4 · Finish on child","pairing/finish","parent child approval",true],
    ["5 · Confirm on parent","pairing/confirm","parent child certificate",true],
    ["Control paired access","pairing/control","parent child status",true],
    ["Trust or withdraw service records","services/trust","parent child status",true],
    ["Send signed probe","pairing/probe","parent child",true],
    ["Cancel pending exchange","pairing/cancel","parent child",true],
  ]],
  Relationships: ["Apply signed policy to the selected subject. Review affected services and descendants before changing authority.", [
    ["Inspect graph","registry/projection"],
    ["Set relationship","relationships/set","issuer subject kind status",true],
    ["Replace capability grants","capabilities/set","issuer subject capabilities expiry",true],
  ]],
  Services: ["Publish an endpoint before registering the service. Withdraw records using the same name and issuer.", [
    ["Resolve service","services/resolve","name"],
    ["Set endpoint","endpoints/set","issuer name host port protocol status",true],
    ["Set service","services/set","issuer name endpoint status",true],
  ]],
  Credentials: ["Issue a credential to an approved service slot. Verify activation separately from delivery. Revocation requires invalidating the previous value at the issuing service.", [
    ["List sources","credentials/list"], ["Inspect source","credentials/inspect","credentialId"],
    ["Delivery and withdrawal receipts","delivery/projection"],
    ["Generate source","credentials/generate","credentialId",true],
    ["Import securely","credentials/import","credentialId",true],
    ["Grant access","credentials/grant","credentialId recipientId slot expiry",true],
    ["Rotate source","credentials/rotate","credentialId",true],
    ["Retry delivery","credentials/retry","credentialId grantId",true],
    ["Revoke grant","credentials/revoke","credentialId grantId",true],
  ]],
  OpenBao: ["The vault runs in a private network on this node. Use Credentials for source, grant and rotation operations.", [
    ["Inspect installed capabilities","runtime/capabilities"], ["View service bindings","delivery/projection"],
  ]],
  "Passkeys & users": ["Use Authentik to manage registered devices and sessions. A lost device requires both retiring its registration and revoking access.", []],
  Recovery: ["Fence the original node first. Use independent approvals for managed identity replacement. Keep backup and unlock material in separate custody.", [
    ["Revoke a generation","identity/revoke","issuer subject generation reason",true],
    ["Stage replacement","recovery/stage","subject generation",true],
    ["Sign approval","recovery/approve","issuer subject generation newPublicKey role",true],
    ["Authorize replacement","recovery/authorize","issuer subject generation newPublicKey approvals",true],
    ["Activate replacement","recovery/activate","subject generation",true],
  ]],
  Activity: ["Recent browser operations on this node. An unconfirmed request needs readback before a retry.", [
    ["Show recent operations","activity"], ["Check request outcome","registry/outcome","requestId"],
  ]],
};
const labels = {credentialId:"Credential ID", grantId:"Grant ID", recipientId:"Recipient node", slot:"Service slot",
  nodeId:"Node ID", domain:"Realm", issuer:"Signing identity", subject:"Subject node", generation:"Retired generation",
  authorityId:"Authority ID", requestDigest:"Request digest", newPublicKey:"New public key", value:"Public identifier",
  capabilities:"Capabilities, separated by commas", expiry:"Expires at (local time)", host:"Hostname", role:"Approver role"};
const notes = {
  "credentials/import":"Only the protected import channel receives this value. It will not appear in the result.",
  "credentials/grant":"Choose an expiry within the next 24 hours.",
  "capabilities/set":"An empty list revokes all capabilities for this grant.",
  "relationships/set":"Manage signed relationships here. Existing bilateral pairing certificates have their own protocol.",
  "identity/init-self":"Only for a node without an identity. Never initialize over retained state.",
  "registry/quarantine":"Review the reason, correct the source record, then publish a signed successor and synchronize.",
  "pairing/cancel":"An exported approval remains valid until it expires.",
};
const choices = {kind:["parent","peer","recovery"], protocol:["https","http","tcp","udp"], role:["operator","parent","peer"]};
const objects = ["offer","request","approval","certificate","approvals"];
const dialog = document.querySelector("dialog");
let access, expiry, entry, generation = 0;
let overview, selected, current, pending, lastResult, working = false;

function el(tag, text) {
  const item = document.createElement(tag);
  if (text !== undefined) item.textContent = text;
  return item;
}
function detail(value) {
  const list = el("dl");
  if (value === null || typeof value !== "object") return el("pre", String(value ?? "—"));
  if (!Object.keys(value).length) return el("p","No entries.");
  for (const [key, val] of Object.entries(value)) {
    const row = el("div");
    const title = el("dt", labels[key] || key.replace(/([a-z])([A-Z])/g,"$1 $2"));
    const field = el("dd");
    if (val && typeof val === "object") field.append(el("pre", JSON.stringify(val,null,2)));
    else field.textContent = String(val ?? "—");
    row.append(title, field);
    list.append(row);
  }
  return list;
}
async function api(route, packet = {}, secret) {
  const started = generation;
  const headers = {"X-Arbor-Request":"1", "Content-Type":"application/json"};
  if (access) headers["X-Arbor-Window"] = access;
  let body = JSON.stringify(packet);
  if (secret !== undefined) {
    headers["Content-Type"] = "application/octet-stream";
    headers["X-Arbor-Approval"] = btoa(body);
    body = secret;
  }
  const response = await fetch(route, {method:"POST", body, headers, cache:"no-store", redirect:"error"});
  if (route === "unlock" && response.status === 409) {
    lock();
    throw Error("This challenge is no longer valid. Refresh to verify again.");
  }
  if ([401,403].includes(response.status)) {
    const actor = route === "unlock" ? entry?.preview.operator : overview?.operator;
    lock();
    if (actor && (route === "unlock" || route === "apply") && response.status === 403) {
      throw Error("Verification failed. Refresh and try again. Use the passkey for " + actor + ".");
    }
    throw Error("Administrator access unavailable. Sign in again, then refresh.");
  }
  if (!response.headers.get("content-type")?.includes("application/json")) throw Error("Registry gateway unavailable.");
  const data = await response.json();
  if (generation !== started) throw Error("Verification expired. Refresh to continue.");
  if (!response.ok) throw Error(({
    rejected:"The Registry declined the operation. Check the fields, authority and node state.",
    "stale-preview":"State changed. Review a new preview.", unavailable:"Registry unavailable. Verify service health.",
  })[data.error] || data.error || "Request failed.");
  return data;
}
function lock() {
  generation++;
  clearTimeout(expiry);
  access = entry = null;
  $("unlock").hidden = true;
  clear();
}
function clear() {
  dialog.close();
  $("secret").value = "";
  $("workspace").hidden = true;
  $("operator").textContent = "Account";
  for (const id of ["summary","fields","result","review","links"]) $(id).replaceChildren();
  overview = pending = lastResult = null;
}
function busy(state) {
  working = state;
  for (const id of ["choice","submit","refresh","apply","cancel","unlock"]) $(id).disabled = state;
}
function showResult(label, result) {
  lastResult = result;
  $("caption").textContent = label;
  $("result").replaceChildren(detail(result));
  if (Number.isInteger(result.nextCursor)) {
    const more = el("button","Next page");
    const action = current[1];
    more.onclick = async () => {
      more.disabled = true;
      try { showResult(label, await api("read",{operation:action,data:{cursor:result.nextCursor}})); }
      catch (e) { $("message").textContent = e.message; more.disabled = false; }
    };
    $("result").append(more);
  }
  $("output").hidden = false;
  $("caption").focus();
}
function renderAction() {
  current = workspaces[selected][1][$("choice").selectedIndex];
  $("fields").replaceChildren();
  $("output").hidden = true;
  if (!current) return;
  const [,op,fields,write] = current;
  $("instructions").textContent = notes[op] || "";
  $("private").hidden = op !== "credentials/import";
  $("secret").required = !$("private").hidden;
  $("secret").value = "";
  $("submit").textContent = write ? "Review change" : "View result";
  const node = overview.identity.nodeId || overview.host;
  for (const name of fields?.split(" ").filter(Boolean) || []) {
    const options = name === "status" ? (op === "relationships/set" ?
      ["active","standby","suspended","severed"] : op === "pairing/control" ? ["active","suspended","severed"] : ["active","withdrawn"]) : choices[name];
    const object = objects.includes(name);
    const label = el("label", labels[name] || name[0].toUpperCase() + name.slice(1) + (object ? " · signed JSON" : ""));
    const input = el(options ? "select" : object ? "textarea" : "input");
    input.name = name;
    input.required = name !== "capabilities" && !(name === "expiry" && op === "capabilities/set");
    input.autocomplete = "off";
    input.spellcheck = false;
    if (options) for (const item of options) input.append(new Option(item,item));
    else if (object) {
      input.rows = 5;
      label.className = "wide";
    } else if (["generation","port"].includes(name)) {
      input.type = "number";
      input.min = "1";
      if (name === "port") input.max = "65535";
    } else if (name === "expiry") input.type = "datetime-local";
    else if (["issuer","nodeId","parent"].includes(name)) input.value = node;
    else if (name === "platform") input.value = "x86_64-linux";
    else if (name === "domain") input.value = "nix-arbor-live-v1";
    label.append(input);
    $("fields").append(label);
  }
}
function render() {
  if (!overview || working || dialog.open) return;
  selected = decodeURIComponent(location.hash.slice(1));
  if (!Object.hasOwn(workspaces, selected)) selected = "Records";
  const [hint, actions] = workspaces[selected];
  for (const link of document.querySelectorAll("nav a")) {
    if (link.textContent === selected) link.setAttribute("aria-current","page");
    else link.removeAttribute("aria-current");
  }
  $("heading").textContent = selected;
  $("hint").textContent = hint;
  $("links").replaceChildren();
  if (selected === "Passkeys & users") {
    for (const [label, path, description] of [
      ["Manage users and devices","admin/identity/users","Choose a user to manage authenticators, terminate sessions, deactivate access or issue a recovery link."],
      ["My passkeys and recovery codes","user/settings/credentials","Add a verified passkey, replace a device or regenerate offline codes."],
      ["My active sessions","user/settings/sessions","Review devices and revoke individual sessions."],
      ["Authentik administration","admin/","Manage application access, groups, authentication flows and audit events."],
    ]) {
      const link = el("a", label + " ↗");
      link.href = auth + "/if/" + path;
      link.append(el("small",description));
      $("links").append(link);
    }
  }
  if (selected === "OpenBao") {
    const guide = el("details");
    guide.open = true;
    guide.append(el("summary","Custodian operations · " + overview.bao.state),
      el("p","An R640 switch sets up a new vault. Managed vaults reopen automatically on restart. Never paste shares, tokens or recovery material here."),
      el("p","For a restore, stop writers and consumers, verify the latest encrypted backup independently and keep the original node offline."));
    $("links").append(guide);
  }
  $("operation").hidden = !actions.length;
  $("choice").replaceChildren(...actions.map(([label,op]) => new Option(label,op)));
  renderAction();
}
async function refresh() {
  if (working) return;
  busy(true);
  clear();
  $("message").textContent = "Checking administrator access and node health…";
  try {
    if (!access) {
      $("unlock").hidden = true;
      entry = await api("entry");
      $("message").textContent = "Verify as " + entry.preview.operator + " for ten minutes of access. Each change requires separate approval.";
      $("unlock").hidden = false;
      return;
    }
    overview = await api("overview");
    $("operator").textContent = overview.operator;
    const {identity,registry,bao} = overview;
    for (const [label,val] of [["Local node",identity.nodeId || overview.host],["Accepted",registry.accepted],
      ["Quarantined",registry.quarantined],["OpenBao",bao.state]]) {
      const tile = el("div");
      tile.append(el("small",label), el("strong",val ?? "Unknown"));
      $("summary").append(tile);
    }
    $("workspace").hidden = false;
    $("message").textContent = registry.state === "unavailable" ? "Registry unavailable. Check the local service." : "";
  } catch (e) { $("message").textContent = e.message; }
  finally { busy(false); }
  render();
}
$("operation").onsubmit = async event => {
  event.preventDefault();
  if (working || !overview) return;
  $("message").textContent = "";
  $("output").hidden = true;
  busy(true);
  try {
    const [label,operation,,write] = current;
    const data = {};
    for (const [name,raw] of new FormData($("operation"))) {
      const value = raw.trim();
      if (name === "expiry" && !value) continue;
      if (objects.includes(name)) {
        const parsed = JSON.parse(value);
        data[name] = parsed[name] ?? parsed;
      } else if (name === "capabilities") data[name] = value.split(",").map(x=>x.trim()).filter(Boolean);
      else if (name === "expiry") data[name] = new Date(value).toISOString().slice(0,19)+"Z";
      else if (["generation","port"].includes(name)) data[name] = Number(value);
      else data[name] = value;
    }
    if (!write) return showResult(label, await api(operation === "activity" ? "activity" : "read",{operation,data}));
    const importing = operation === "credentials/import";
    pending = {...await api("preview",{operation,data},importing ? $("secret").value : undefined), label};
    if (importing) $("secret").readOnly = true;
    $("review-title").textContent = label;
    $("review").replaceChildren(detail({operation, parameters:data}), el("h3","Current state and impact"), detail(pending.preview));

    $("error").textContent = "";
    dialog.showModal();
  } catch (e) { $("message").textContent = e instanceof SyntaxError ? "Check the signed JSON." : e.message; }
  finally { busy(false); }
};
function verify(challenge, label, target, actor = overview.operator) {
  const popup = window.open(auth + "/registry-verify/verify.html", "_blank", "popup,width=480,height=440");
  if (!popup) throw Error("Allow the Authentik verification window and try again.");
  return new Promise((resolve,reject) => {
    const stop = () => {
      window.removeEventListener("message", receive);
      clearInterval(timer);
      popup.close();
    };
    const deadline = Date.now() + 110000;
    function receive(e) {
      if (e.origin !== auth || e.source !== popup) return;
      if (e.data === "arbor-ready") popup.postMessage({challenge,action:label,actor,target}, auth);
      else if (e.data?.challenge === challenge && e.data.assertion) {
        stop();
        resolve(e.data.assertion);
      }
    }
    const timer = setInterval(() => {
      if (popup.closed || Date.now() > deadline) {
        stop();
        reject(Error("Verification cancelled or expired."));
      }
    },500);
    window.addEventListener("message", receive);
  });
}
$("apply").onclick = async () => {
  if (working || !pending) return;
  busy(true);
  const {challenge,preview,label} = pending;
  try {
    const secret = $("private").hidden ? undefined : $("secret").value;
    if (secret === "") throw Error("Enter the credential for import.");
    const assertion = await verify(challenge,label,preview.nodeId);
    $("secret").value = "";
    const result = await api("apply",{challenge,assertion},secret);
    dialog.close();
    showResult("Result · " + label,result);
  } catch (e) {
    if (dialog.open) $("error").textContent = e.message;
    else $("message").textContent = e.message;
  } finally { busy(false); }
};
dialog.oncancel = e => { if (working) e.preventDefault(); };
dialog.onclose = () => { $("secret").readOnly = false; pending = null; $("secret").value = ""; $("review").replaceChildren(); };
$("cancel").onclick = () => dialog.close();
$("copy").onclick = async () => {
  try { await navigator.clipboard.writeText(JSON.stringify(lastResult,null,2)); }
  catch { $("message").textContent = "Clipboard unavailable. Select the result text to copy it."; }
};
for (const title of Object.keys(workspaces)) {
  const link = el("a",title);
  link.href = "#" + encodeURIComponent(title);
  document.querySelector("nav").append(link);
}
$("unlock").onclick = async () => {
  if (working || !entry) return;
  busy(true);
  try {
    const {challenge,preview} = entry;
    const assertion = await verify(challenge,"Open Registry administration","Arbor",preview.operator);
    const result = await api("unlock",{challenge,assertion});
    access = result.window;
    entry = null;
    $("unlock").hidden = true;
    expiry = setTimeout(() => {
      lock();
      $("message").textContent = "Administrator session expired. Refresh to verify again.";
    }, result.seconds * 1000);
  } catch (e) {
    $("message").textContent = e.message;
    return;
  } finally { busy(false); }
  await refresh();
};
$("refresh").onclick = refresh;
$("choice").onchange = renderAction;
window.addEventListener("hashchange",render);
window.addEventListener("pagehide",lock);
window.addEventListener("pageshow",e => { if (e.persisted) refresh(); });
refresh();
