(() => {
  const header = document.getElementById("information-widgets-right");
  if (!header || document.getElementById("arbor-account")) return;
  const account = document.createElement("details");
  account.id = "arbor-account";
  const summary = document.createElement("summary");
  const actions = document.createElement("div");
  for (const [label, path] of [
    ["Manage account", "/if/user/settings"],
    ["Sign out", "/if/flow/default-invalidation-flow/"],
  ]) {
    const link = document.createElement("a");
    link.href = "@authUrl@" + path;
    link.textContent = label;
    actions.append(link);
  }
  account.append(summary, actions);
  header.append(account);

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
  async function refresh() {
    request?.abort();
    account.hidden = true;
    account.open = false;
    summary.textContent = "";
    if (document.hidden) return;
    request = new AbortController();
    try {
      const response = await fetch("/", {
        method: "HEAD", cache: "no-store", redirect: "error", signal: request.signal,
      });
      const user = response.ok && response.headers.get("X-Arbor-User");
      if (user) {
        // Fetch exposes raw UTF-8 header bytes as a byte string.
        const bytes = Uint8Array.from(user, c => c.charCodeAt(0));
        summary.textContent = "Signed in as " + new TextDecoder().decode(bytes);
        account.hidden = false;
      }
    } catch {
      // A signed-out browser or unavailable gateway has no verified account.
    }
  }
  document.addEventListener("visibilitychange", refresh);
  refresh();
})();
