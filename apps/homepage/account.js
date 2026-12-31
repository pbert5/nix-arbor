(() => {
  const header = document.getElementById("information-widgets-right");
  if (!header || document.getElementById("arbor-account")) return;
  const account = document.createElement("span");
  account.id = "arbor-account";
  header.append(account);

  let request;
  async function refresh() {
    request?.abort();
    account.hidden = true;
    account.textContent = "";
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
        account.textContent = "Signed in as " + new TextDecoder().decode(bytes);
        account.hidden = false;
      }
    } catch {
      // A signed-out browser or unavailable gateway has no verified account.
    }
  }
  document.addEventListener("visibilitychange", refresh);
  refresh();
})();
