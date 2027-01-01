"use strict";
const home = "https://arbor.home.arpa";
const button = document.querySelector("button");
const message = document.querySelector("#message");
function encode(bytes) {
  return btoa(String.fromCharCode(...new Uint8Array(bytes))).replaceAll("+", "-").replaceAll("/", "_").replace(/=+$/, "");
}
function receive(event) {
  if (event.origin !== home || !window.opener || event.source !== window.opener) return;
  const {challenge, action, actor, target} = event.data || {};
  if (!/^[A-Za-z0-9_-]{43}$/.test(challenge)) return;
  window.removeEventListener("message", receive);
  message.textContent = actor + " · " + target + " · " + action + ". Continue only if you requested this action.";
  button.disabled = false;
  button.onclick = async () => {
    button.disabled = true;
    try {
      const key = await navigator.credentials.get({publicKey:{
        challenge: Uint8Array.from(atob(challenge.replaceAll("-", "+").replaceAll("_", "/") + "="), c => c.charCodeAt(0)),
        rpId: location.hostname, userVerification:"required", timeout:90000,
      }});
      const response = {};
      for (const field of ["clientDataJSON", "authenticatorData", "signature", "userHandle"]) {
        if (key.response[field]) response[field] = encode(key.response[field]);
      }
      window.opener.postMessage({challenge, assertion:{id:key.id, rawId:encode(key.rawId), type:key.type, response}}, home);
      window.close();
    } catch {
      message.textContent = "Verification cancelled or unavailable. Retry with your Arbor passkey.";
      button.disabled = false;
    }
  };
}
window.addEventListener("message", receive);
window.opener?.postMessage("arbor-ready", home);
