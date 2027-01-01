// Run against an isolated Homepage bundle on loopback. Stub every identity
// exchange, widget and off-origin request, including the final navigation.
const assert = require("node:assert/strict");
const { chromium } = require("playwright");

async function test(browser) {
  const origin = process.argv[2];
  assert.match(origin, /^http:\/\/127\.0\.0\.1:\d+$/);
  const page = await browser.newPage({ viewport: { width: 375, height: 720 } });
  page.setDefaultTimeout(6000);
  const cards = (...names) => JSON.stringify(names.map(name => ({ name, href: "https://example.org/" })));
  let headers = {
    "X-Arbor-User": "<em>Alice</em>",
    "X-Arbor-Games": cards("Warhammer launcher", "Warhammer Depot", "Munda Manager"),
    "X-Arbor-RomM": cards("RomM"),
    "X-Arbor-Annex": JSON.stringify(["r640-0", "t320-0"].map(host => ({
      name: "Git-annex · " + host, href: "https://" + host + ".arbor.home.arpa/annex/",
    }))),
    "X-Arbor-Grafana": cards("Grafana", "Registry", "Coordination", "Host metrics",
      "Service health", "Security controls", "Registry & coordination"),
    // Include one unknown host so a missing mapping on any real card duplicates the fallback.
    "X-Arbor-Admin": cards("Authentik administration", "Manage users", "Manage Registry", "r640-0", "fixture-host"),
  };
  let logout = 503;
  let session = 200;
  const signouts = [];
  await page.route("**/*", route => {
    const request = route.request();
    const url = new URL(request.url());
    if (url.origin !== origin) return route.fulfill({ body: "Fixture" });
    if (url.pathname === "/outpost.goauthentik.io/sign_out") {
      signouts.push(url.href);
      return route.fulfill({ status: logout, headers: { Location: "/logout" } });
    }
    if (url.pathname === "/api/services" && request.method() === "HEAD") {
      return route.fulfill({ status: session });
    }
    if (request.method() === "HEAD") return route.fulfill({ headers, status: headers ? 200 : 401 });
    if (url.pathname === "/api/arbor/stats") return route.fulfill({ json: { dashboards: 12, datasources: 3 } });
    if (url.pathname.startsWith("/api/arbor/")) return route.fulfill({ json: [null] });
    return route.continue();
  });
  await page.goto(origin);
  const menu = page.locator("#arbor-account");
  const summary = menu.locator("summary");
  const portal = page.locator("#arbor-apps");
  await summary.click();
  assert.equal(await summary.textContent(), "Signed in as <em>Alice</em>");
  assert.equal(await summary.locator("em").count(), 0);
  await menu.getByText("Manage users").waitFor();
  await portal.getByText("1 active bans").waitFor();
  for (const host of ["r640-0", "t320-0"]) {
    assert.equal(await portal.getByText("Git-annex · " + host).getAttribute("href"),
      "https://" + host + ".arbor.home.arpa/annex/");
  }
  assert.ok((await menu.getByText("Security settings").getAttribute("href")).endsWith("/settings/credentials"));
  assert.ok((await menu.locator("div").boundingBox()).x >= 0);
  await page.keyboard.press("Escape");
  assert.equal(await menu.evaluate(el => el.open), false);

  await portal.getByText("12 dashboards · 3 data sources").waitFor();
  for (const [selector, expected] of [["h2", 5], [":scope > div > *", 19]]) {
    const styles = await portal.locator(selector).evaluateAll(items => items.map(item => ({
      color: getComputedStyle(item).color,
      icon: item.querySelector("svg[aria-hidden=true] path")?.getAttribute("d"),
    })));
    assert.equal(styles.length, expected);
    assert.equal(new Set(styles.map(s => s.color)).size, expected);
    assert.equal(new Set(styles.map(s => s.icon).filter(Boolean)).size, expected);
  }
  // External icons are stubbed. The shared Services block must still have local artwork.
  await page.locator(".service-icon").first().waitFor();
  const masks = await page.locator(".service-icon > div, .service-group-icon > div")
    .evaluateAll(icons => icons.map(icon => getComputedStyle(icon).maskImage));
  assert.equal(new Set(masks).size, 4);
  assert.ok(masks.every(mask => mask.includes("data:image/svg+xml")));
  for (const width of [1350, 375]) {
    await page.setViewportSize({ width, height: 720 });
    assert.ok(await portal.evaluate(el => el.scrollWidth <= el.clientWidth));
  }
  const firstCard = portal.locator("a").first();
  await firstCard.focus();
  assert.notEqual(await firstCard.evaluate(el => getComputedStyle(el).outlineStyle), "none");

  headers = { "X-Arbor-User": "Bob" };
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent("pagehide")));
  assert.equal(await menu.textContent(), "");
  assert.equal(await portal.textContent(), "");
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true })));
  await summary.getByText("Signed in as Bob").waitFor();
  assert.equal(await menu.getByText("Manage users").count(), 0);
  await portal.getByText(/Welcome to Arbor/).waitFor();
  assert.equal(await portal.getByText(/Git-annex/).count(), 0);
  headers = undefined;
  await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  await portal.getByText(/Session unavailable/).waitFor();
  assert.equal(await menu.isVisible(), false);

  headers = { "X-Arbor-User": "Alice" };
  await page.reload();
  await summary.click();
  await menu.getByText("Sign out", { exact: true }).click();
  await portal.getByText(/could not be confirmed/).waitFor();
  logout = 302;
  await portal.getByText("Try signing out again").click();
  await portal.getByText(/could not be confirmed/).waitFor();
  session = 401;
  for (const label of ["Switch account", "Sign out"]) {
    await page.goto(origin);
    await summary.click();
    await menu.getByText(label, { exact: true }).click();
    await page.waitForURL("https://auth.arbor.home.arpa/if/flow/default-invalidation-flow/**");
    assert.equal(new URL(page.url()).searchParams.has("next"), label === "Switch account");
  }
  assert.equal(signouts.length, 4);
}

chromium.launch({ executablePath: process.env.CHROME }).then(async browser => {
  try { await test(browser); } finally { await browser.close(); }
});
