(() => {
  const header = document.getElementById("information-widgets-right");
  if (!header || document.getElementById("arbor-account")) return;
  function element(tag, text = "") {
    const node = document.createElement(tag);
    node.textContent = text;
    return node;
  }
  function link(label, href) {
    const node = element("a", label);
    node.href = href;
    return node;
  }

  const account = element("details");
  account.id = "arbor-account";
  const summary = element("summary");
  const actions = element("div");
  const portal = element("div");
  portal.id = "arbor-apps";
  account.append(summary, actions);
  header.append(account);
  document.getElementById("information-widgets").after(portal);

  document.addEventListener("click", event => {
    if (!account.contains(event.target)) account.open = false;
  });
  account.addEventListener("keydown", event => {
    if (event.key === "Escape" && account.open) {
      account.open = false;
      summary.focus();
    }
  });

  let request;
  let leaving = false;
  function clear() {
    request?.abort();
    account.hidden = true;
    account.open = false;
    summary.textContent = "";
    actions.replaceChildren();
    portal.replaceChildren();
  }

  async function signOut(switchUser) {
    leaving = true;
    clear();
    try {
      // End this outpost's proxy sessions before invalidating the SSO cookie.
      const result = await fetch("/outpost.goauthentik.io/sign_out", {
        redirect: "manual", cache: "no-store", signal: AbortSignal.timeout(10000),
      });
      if (result.type !== "opaqueredirect") throw Error();
      // A redirect alone does not prove the proxy session ended. The API
      // returns exactly 401 for an anonymous request on this origin.
      const check = await fetch("/api/services", {
        method: "HEAD", cache: "no-store", redirect: "error", signal: AbortSignal.timeout(10000),
      });
      if (check.status !== 401) throw Error();
      const logout = new URL("@authUrl@/if/flow/default-invalidation-flow/");
      if (switchUser) logout.searchParams.set("next", "/if/flow/default-authentication-flow/");
      location.replace(logout);
    } catch {
      const retry = element("button", "Try signing out again");
      retry.onclick = () => signOut(switchUser);
      portal.append(element("p", "Sign out could not be confirmed. Keep this browser private."), retry);
    }
  }

  async function widget(path, target, signal) {
    try {
      const response = await fetch("/api/arbor/" + path, { cache: "no-store", redirect: "error", signal });
      if (!response.ok) return;
      const data = await response.json();
      if (signal.aborted) return;
      if (path === "stats" && Number.isInteger(data.dashboards) && Number.isInteger(data.datasources)) {
        target.textContent = data.dashboards + " dashboards · " + data.datasources + " data sources";
      } else if (Array.isArray(data)) {
        target.textContent = data.length + (path === "alerts" ? " alerts in 24h" : " active bans");
      }
    } catch {
      // Counts are optional. Leave the verified links available.
    }
  }

  function render(headers, signal) {
    // Fetch exposes raw UTF-8 header bytes as byte strings.
    function read(name) {
      const value = headers.get("X-Arbor-" + name) || "";
      return new TextDecoder().decode(Uint8Array.from(value, c => c.charCodeAt(0)));
    }
    const user = read("User");
    if (!user) throw Error();
    summary.textContent = "Signed in as " + user;
    actions.append(link("My Account", "@authUrl@/if/user/settings"),
      link("Security settings", "@authUrl@/if/user/settings/credentials"),
      link("Active sessions", "@authUrl@/if/user/settings/sessions"));
    let apps = 0;
    for (const [key, title] of [["Games", "Warhammer"], ["RomM", "Games"],
      ["Annex", "Git-annex"], ["Grafana", "Monitoring"], ["Admin", "Administration"]]) {
      const entries = JSON.parse(read(key) || "[]");
      if (!entries.length) continue;
      const grid = element("div");
      portal.append(element("h2", title), grid);
      for (const { name, description, href } of entries) {
        const card = link(name, href);
        const detail = element("small", description);
        card.append(detail);
        grid.append(card);
        if (key === "Admin") actions.append(link(name, href));
        else apps++;
        if (key === "Grafana" && name === "Grafana") widget("stats", detail, signal);
      }
      if (key === "Admin") {
        const counts = element("div", "CrowdSec");
        for (const path of ["alerts", "bans"]) {
          const value = element("small");
          counts.append(value);
          widget(path, value, signal);
        }
        grid.append(counts);
      }
    }
    if (!apps) portal.append(element("p",
      "Welcome to Arbor. Review your security settings and save recovery codes. Ask your administrator for app access, then sign in again."));
    actions.append(element("p", "Sign out of individual apps first. Their sessions may stay open. On shared devices, use a fresh private window or browser profile for the next user."));
    for (const label of ["Switch account", "Sign out"]) {
      const button = element("button", label);
      button.type = "button";
      button.onclick = () => signOut(label === "Switch account");
      actions.append(button);
    }
    account.hidden = false;
  }

  async function refresh() {
    if (leaving) return;
    clear();
    if (document.hidden) return;
    request = new AbortController();
    const signal = request.signal;
    try {
      const response = await fetch("/", { method: "HEAD", cache: "no-store", redirect: "error", signal });
      if (signal.aborted) return;
      if (!response.ok) throw Error();
      render(response.headers, signal);
    } catch {
      if (signal.aborted) return;
      clear();
      portal.append(link("Session unavailable. Sign in again", "/"));
    }
  }
  document.addEventListener("visibilitychange", refresh);
  window.addEventListener("pagehide", clear);
  window.addEventListener("pageshow", event => {
    if (event.persisted) {
      leaving = false;
      refresh();
    }
  });
  refresh();
})();
