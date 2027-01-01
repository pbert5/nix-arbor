// Serve the real client on its two intended origins, without touching live DNS or user accounts.
const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const app = path.resolve(__dirname, "../../apps/registry-admin");
const root = "https://arbor.home.arpa/registry-admin/";
const auth = "https://auth.arbor.home.arpa/registry-verify/";
async function exercise(browser) {
  const ctx = await browser.newContext();
  const errors = [];
  const writes = [];
  let delayOverview;
  let received;
  const started = new Promise(resolve => { received = resolve; });
  const token = "B".repeat(42) + "A";
  const challenges = ["C".repeat(42) + "A", "D".repeat(42) + "A", token];
  let entries = 0;
  await ctx.addInitScript(() => {
    if (location.hostname === "auth.arbor.home.arpa") {
      // The isolated Authentik tests check real signatures and credential counters.
      Object.defineProperty(navigator.credentials, "get", {value: async ({publicKey}) => {
        if (publicKey.rpId !== location.hostname || publicKey.userVerification !== "required"
            || publicKey.challenge.length !== 32) throw Error("invalid WebAuthn parameters");
        const bits = new Uint8Array([1,2,3]);
        const userHandle = Uint8Array.from(atob("1".repeat(64)), c => c.charCodeAt(0));
        return {id:"AQID", rawId:bits, type:"public-key",
          response:{signature:bits, clientDataJSON:bits, authenticatorData:bits, userHandle}};
      }});
    }
  });
  await ctx.route("**/*", async route => {
    const request = route.request();
    const url = request.url();
    if (!url.startsWith(root) && !url.startsWith(auth)) return route.abort();
    const file = url.split("/").pop() || (url.startsWith(root) ? "index.html" : "verify.html");
    if (request.method() === "GET") return route.fulfill({path:path.join(app, file)});
    assert.equal(request.headers()["x-arbor-request"],"1");
    const raw = request.headers()["x-arbor-approval"];
    const data = raw ? JSON.parse(Buffer.from(raw,"base64")) : request.postDataJSON();
    if (file === "entry") return route.fulfill({json:{challenge:challenges[entries++],preview:{operator:"ash"}}});
    if (file === "unlock") {
      assert.equal(data.assertion.response.userHandle, "1".repeat(64));
      assert.equal(data.challenge, challenges[entries-1]);
      if (entries === 1) return route.fulfill({status:403,json:{error:"Passkey or session rejected."}});
      if (entries === 2) return route.fulfill({status:409,json:{error:"Preview again."}});
      assert.equal(data.assertion.id,"AQID");
      return route.fulfill({json:{window:"window-fixture",seconds:600}});
    }
    assert.equal(request.headers()["x-arbor-window"],"window-fixture");
    if (file === "overview" && delayOverview) {
      received();
      await delayOverview;
    }
    if (file === "overview") return route.fulfill({json:{
      operator:"ash", host:"r640-0", identity:{nodeId:"r640-0"}, registry:{accepted:4,quarantined:0}, bao:{state:"ready"},
    }});
    if (file === "read") return route.fulfill({json:{records:["<img src=x>"]}});
    if (file === "preview") {
      if (data.operation === "credentials/import") {
        assert(raw && request.postData() === "synthetic-input");
        assert(!JSON.stringify(data).includes("synthetic-input"));
      }
      return route.fulfill({json:{challenge:token,preview:{nodeId:"r640-0",revision:"synthetic-revision"}}});
    }
    assert.equal(file,"apply");
    assert.equal(data.challenge,token);
    assert.equal(data.assertion.id,"AQID");
    writes.push(raw ? request.postData() : "regular");
    return route.fulfill({json:{status:"accepted"}});
  });
  const page = await ctx.newPage();
  page.setDefaultTimeout(7000);
  page.on("pageerror",err => errors.push(err.message));
  await page.goto(root);
  assert(await page.locator("#workspace").isHidden());
  for (const reason of ["Use the passkey for ash", "This challenge is no longer valid"]) {
    const denied = page.waitForEvent("popup");
    await page.locator("#unlock").click();
    await (await denied).getByText("Use passkey").click();
    await page.locator("#message").filter({hasText:reason}).waitFor();
    assert.equal((await page.locator("#message").innerText()).match(/Refresh/g)?.length, 1);
    assert(await page.locator("#workspace").isHidden());
    assert(await page.locator("#unlock").isHidden());
    await page.locator("#refresh").click();
  }
  const unlock = page.waitForEvent("popup");
  await page.locator("#unlock").click();
  await (await unlock).getByText("Use passkey").click();
  await page.locator("#workspace").waitFor();
  assert.equal(await page.locator("#operator").innerText(),"ash");
  await page.locator("#submit").click();
  await page.getByText("<img src=x>").first().waitFor();
  assert.equal(await page.locator("img").count(),0);
  for (const width of [1400,375]) {
    await page.setViewportSize({width,height:850});
    for (const item of await page.locator("nav a").all()) {
      await item.click();
      await page.waitForFunction(t=>document.querySelector("h2").textContent===t,await item.textContent());
      assert(await page.evaluate(()=>document.documentElement.scrollWidth<=window.innerWidth));
    }
  }
  await page.locator("nav").getByText("Passkeys & users").click();
  assert.equal(await page.getByText("My passkeys").getAttribute("href"), "https://auth.arbor.home.arpa/if/user/settings/credentials");
  await page.locator("nav").getByText("Records").click();
  await page.locator("#choice").selectOption("registry/sync");
  await page.locator("#submit").click();
  await page.locator("#cancel").click();
  assert.equal(writes.length,0);
  for (const secret of [false,true]) {
    if (secret) {
      await page.locator("nav").getByText("Credentials").click();
      await page.locator("#choice").selectOption("credentials/import");
      await page.locator("[name=credentialId]").fill("example");
      await page.locator("#secret").fill("synthetic-input");
    }
    await page.locator("#submit").click();
    const popup = page.waitForEvent("popup");
    await page.locator("#apply").click();
    await (await popup).getByText("Use passkey").click();
    await page.locator("#caption").filter({hasText:"Result ·"}).waitFor();
    assert(!await page.locator("#secret").inputValue());
    assert(!await page.locator("body").innerText().then(t=>t.includes("synthetic-input")));
  }
  let finish;
  delayOverview = new Promise(resolve => { finish = resolve; });
  await page.locator("#refresh").click();
  await started;
  await page.evaluate(() => window.dispatchEvent(new Event("pagehide")));
  finish();
  await page.getByText("Verification expired. Refresh to continue.").waitFor();
  assert(await page.locator("#workspace").isHidden());
  assert.equal(await page.locator("#summary").innerText(), "");
  assert.deepEqual(errors,[]);
  assert.deepEqual(writes,["regular","synthetic-input"]);
  console.log("PASS responsive Registry, approval popup, cancel, signed request and protected import");
}
chromium.launch({executablePath: process.env.CHROME}).then(async browser => {
  try { await exercise(browser); } finally { await browser.close(); }
});
