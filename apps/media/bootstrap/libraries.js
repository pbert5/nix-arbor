// Run in <head> before the pinned apps read their native session state.
(() => {
  "use strict";
  function stop() {
    window.stop();
    document.documentElement.replaceChildren();
  }

  try {
    const device = localStorage.getItem("arbor.device") || crypto.randomUUID();
    const xhr = new XMLHttpRequest();
    xhr.open("GET", "/_arbor/session?device=" + encodeURIComponent(device), false);
    xhr.setRequestHeader("X-Arbor-Session", "1");
    xhr.send();
    if (xhr.status !== 200) throw new Error();
    const data = JSON.parse(xhr.responseText);
    if (data.accessToken) {
      localStorage.setItem("accessToken", data.accessToken);
      return;
    }
    const id = data.UserId || data.user?.id || data.id;
    if (!id) throw new Error();

    const changed = localStorage.getItem("arbor.user") !== String(id);
    if (changed) {
      localStorage.clear();
      sessionStorage.clear();
    }
    localStorage.setItem("arbor.device", device);
    localStorage.setItem("arbor.user", String(id));

    if (data.UserId) {
      localStorage.setItem("_deviceId2", device);
      localStorage.setItem("enableAutoLogin", "true");
      localStorage.setItem("jellyfin_credentials", JSON.stringify({
        Servers: [{...data, ManualAddress: location.origin, LocalAddress: location.origin,
                   LastConnectionMode: 2, DateLastAccessed: Date.now()}]
      }));
    } else if (data.user) {
      localStorage.setItem("kavita-user", JSON.stringify(data.user));
      localStorage.setItem("kavita-lastlogin", data.user.username);
    } else if (changed || location.pathname === "/audiobookshelf/login") {
      // Audiobookshelf renders HTML on the server. Discard any old subject's document.
      stop();
      location.replace("/audiobookshelf/library");
    }
  } catch {
    stop();
    document.documentElement.textContent = "Arbor sign-in failed. Reload to try again.";
    localStorage.clear();
    sessionStorage.clear();
  }
})();
