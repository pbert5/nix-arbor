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
  const mediaGroups = [
    { key: "Media", title: "Media", names: ["Plex", "Jellyfin", "Audiobookshelf", "Kavita"] },
    { key: "Requests", title: "Requests", names: ["Seerr"] },
    { key: "MediaAdmin", title: "Media tools", names: ["Sonarr", "Radarr", "Lidarr",
      "Prowlarr", "Bazarr", "qBittorrent", "SABnzbd", "Tautulli", "Tdarr", "Recyclarr"] },
    { key: "PrivateMedia", title: "Private media", names: ["Whisparr", "Private queue"] },
    { key: "Hydrus", title: "Image libraries", names: ["Hydrui", "Hydrus Network"] },
  ];
  const mediaHref = name => name === "Hydrus Network" ? "https://r640-0.arbor.home.arpa/hydrus/"
    : name === "Hydrui" ? "https://r640-0.arbor.home.arpa/hydrui/"
    : "https://" + name.toLowerCase().replaceAll(" ", "") + ".arbor.home.arpa/";
  const mediaHeaders = Object.fromEntries(mediaGroups.map(({ key, names }) => [
    "X-Arbor-" + key, JSON.stringify(names.map(name => ({ name, href: mediaHref(name), description: "Open " + name }))),
  ]));
  const adminHeaders = {
    "X-Arbor-User": "akadmin",
    "X-Arbor-Desktop": JSON.stringify([{ name: "Desktop", href: "https://arbor.home.arpa/desktop/" }]),
    "X-Arbor-Games": cards("Warhammer launcher", "Warhammer Depot", "Munda Manager"),
    "X-Arbor-RomM": cards("RomM"),
    "X-Arbor-Annex": JSON.stringify(["r640-0", "t320-0"].map(host => ({
      name: "Git-annex · " + host, href: "https://" + host + ".arbor.home.arpa/annex/",
    }))),
    "X-Arbor-Homelable": JSON.stringify([{ name: "Homelable", href: "https://home.arbor.home.arpa:3443" }]),
    "X-Arbor-Grafana": cards("Disks & storage", "Sign-in and recovery", "Prometheus", "Alertmanager", "Blackbox exporter",
      "Grafana", "Registry", "Coordination", "Host metrics",
      "Service health", "Security controls", "Registry & coordination"),
    // Include one unknown host so a missing mapping on any real card duplicates the fallback.
    "X-Arbor-Admin": cards("Authentik administration", "Manage users", "Manage Registry", "r640-0", "fixture-host"),
    ...mediaHeaders,
  };
  let headers = adminHeaders;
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
  const workspaces = portal.locator('h2[data-name="Workspaces"] + div');
  const mediaLink = workspaces.getByRole("link", { name: "Media Management" });
  const mediaHeading = portal.getByRole("heading", { name: "Media Management", exact: true });
  const back = portal.getByRole("link", { name: "Back to Homepage" });
  await summary.click();
  assert.equal(await workspaces.getByRole("link", { name: "Desktop" }).getAttribute("href"),
    "https://arbor.home.arpa/desktop/");
  assert.equal(await workspaces.getByRole("link").count(), 3);
  assert.equal(await summary.textContent(), "Signed in as akadmin");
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
  const monitoring = workspaces.getByRole("link", { name: "Monitoring" });
  await monitoring.click();
  await portal.getByRole("heading", { name: "Monitoring" }).waitFor();
  assert.equal(await portal.getByRole("link", { name: "Homelable" }).getAttribute("href"),
    "https://home.arbor.home.arpa:3443");
  for (const width of [1350, 375]) {
    await page.setViewportSize({ width, height: 720 });
    assert.ok(await portal.evaluate(el => el.scrollWidth <= el.clientWidth));
  }
  await portal.getByText("12 dashboards · 3 data sources").waitFor();
  await back.click();
  await monitoring.waitFor();
  assert.ok(await monitoring.evaluate(el => el === document.activeElement));
  for (const { names } of mediaGroups) {
    for (const name of names) assert.equal(await portal.getByRole("link", { name, exact: false }).count(), 0);
  }
  await mediaLink.focus();
  await page.keyboard.press("Enter");
  await mediaHeading.waitFor();
  assert.equal(new URL(page.url()).hash, "#media-management");
  assert.equal(await mediaHeading.evaluate(el => el === document.activeElement), true);
  assert.equal(await workspaces.isVisible(), false);

  for (const { title, names } of mediaGroups) {
    const grid = portal.locator(`h2[data-name="${title}"] + .arbor-card-grid`);
    assert.deepEqual(await grid.locator("a[data-name]").evaluateAll(links => links.map(link => ({
      name: link.dataset.name, href: link.href,
    }))), names.map(name => ({ name, href: mediaHref(name) })));
    for (const purpose of await grid.locator("small").allTextContents()) {
      assert.ok(purpose.length > 10 && !purpose.startsWith("Open "));
    }
  }
  for (const [selector, expected] of [["h2:not(.arbor-guide h2, .arbor-storage h2)", 12], [".arbor-card-grid > *", 48]]) {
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
  const mediaGrid = portal.locator('h2[data-name="Media"] + .arbor-card-grid');
  for (const [width, columns] of [[1350, 4], [375, 1]]) {
    await page.setViewportSize({ width, height: 720 });
    assert.ok(await portal.evaluate(el => el.scrollWidth <= el.clientWidth));
    assert.equal(await mediaGrid.evaluate(el => getComputedStyle(el).gridTemplateColumns.split(" ").length), columns);
  }
  const plex = mediaGrid.locator('a[data-name="Plex"]');
  await plex.focus();
  assert.notEqual(await plex.evaluate(el => getComputedStyle(el).outlineStyle), "none");

  await page.goBack();
  await mediaLink.waitFor();
  assert.equal(await mediaLink.evaluate(el => el === document.activeElement), true);
  await page.goForward();
  await mediaHeading.waitFor();
  await page.reload();
  await mediaHeading.waitFor();
  await back.click();
  await mediaLink.waitFor();

  const guide = portal.locator(".arbor-guide");
  const banner = portal.locator('.arbor-guide-banner[href="#media-guide"]');
  const guideTitle = guide.getByRole("heading", { name: "Media app guide" });
  const names = mediaGroups.flatMap(group => group.names);
  const helpFor = name => portal.getByRole("link", { name: "What does " + name + " do?", exact: true });
  const checkGuide = async allowed => {
    await guideTitle.waitFor();
    const entries = await guide.locator("article").evaluateAll(items => items.map(item => ({
      name: item.querySelector("h3").textContent,
      description: item.querySelector("p").textContent,
      href: item.querySelector("a").href,
    })));
    assert.deepEqual(entries.map(item => item.name).sort(), [...allowed].sort());
    for (const item of entries) {
      assert.ok(item.description.length > 55);
      assert.equal(item.href, mediaHref(item.name));
    }
  };
  assert.equal(await portal.locator(".arbor-help").count(), names.length);
  await mediaLink.click();
  await mediaHeading.waitFor();
  const storage = portal.locator(".arbor-storage");
  const storageLink = portal.locator('a[href="#media-storage"]:visible');
  await storageLink.click();
  await storage.locator("h1:focus").waitFor();
  assert.equal(new URL(page.url()).hash, "#media-storage");
  assert.equal(await storage.getByText("/big/arbor-media/drop/", { exact: true }).count(), 1);
  const storageTasks = storage.getByRole("heading", { level: 2 });
  assert.equal(await storageTasks.first().textContent(), "Drop in a video");
  const helper = storage.locator("details").filter({ hasText: "Copy from R640 with the import helper" });
  assert.equal(await helper.locator("code").count(), 5);
  assert.equal(await helper.locator("code:visible").count(), 0);
  for (const summary of await storage.locator("summary").all()) await summary.click();
  for (const width of [1350, 375, 320]) {
    await page.setViewportSize({ width, height: 720 });
    assert.ok(await storage.evaluate(el => el.scrollWidth <= el.clientWidth));
  }
  const instructions = await storage.textContent();
  for (const text of ["sftp://ash@t320-0/big/arbor-media/drop/", "every minute", "90 seconds",
    "Show.Name.S01E02.mkv", "tv/Show Name/Season 01/Show.Name.S01E02.mkv", "movies/<filename stem>/<original filename>",
    "books/Author/Title/Title.epub", "without an episode number",
    "stage movies FILE", "publish movies FOLDER", "stage games FILE", "publish games/gba FILE",
    "/big/arbor-media/private/imports", "/big/arbor-media/private/library",
    "ST1200", "roms/gba/Example.gba", "/mnt/arbor-r640-media"]) {
    assert.ok(instructions.includes(text), text);
  }
  assert.doesNotMatch(instructions, /Manual Import/);
  await storage.getByText("Media Management").click();
  await banner.focus();
  await page.keyboard.press("Enter");
  await checkGuide(names);
  await storageLink.click();
  await storage.locator("h1:focus").waitFor();
  await page.goBack();
  await guideTitle.waitFor();
  await guide.getByText(/Arbor doesn’t yet provide a connection for TV or phone apps/).waitFor();
  assert.equal(new URL(page.url()).hash, "#media-guide");
  assert.equal(await mediaHeading.isVisible(), false);
  for (const width of [1350, 375, 320]) {
    await page.setViewportSize({ width, height: 720 });
    assert.ok(await guide.evaluate(el => el.scrollWidth <= el.clientWidth));
  }
  await guide.getByRole("link", { name: "Search and transfer" }).click();
  await guide.locator('h2[data-name="Transfers"]:focus').waitFor();
  await guide.getByText("← Media Management").click();
  await mediaHeading.waitFor();
  for (const name of names) {
    const help = helpFor(name);
    await help.focus();
    await page.keyboard.press("Enter");
    const entry = guide.locator("article:focus");
    await entry.waitFor();
    assert.equal(await entry.getAttribute("data-name"), name);
    assert.equal(await entry.locator("a").first().getAttribute("href"), mediaHref(name));
    if (name === "Private queue") {
      await page.reload();
      await entry.waitFor();
      assert.equal(await entry.getAttribute("data-name"), name);
    }
    await entry.getByText("Back to apps").click();
    await mediaHeading.waitFor();
    assert.ok(await help.evaluate(el => el === document.activeElement));
  }
  await helpFor("Jellyfin").click();
  await guideTitle.waitFor();
  await page.goBack();
  await mediaHeading.waitFor();
  assert.ok(await helpFor("Jellyfin").evaluate(el => el === document.activeElement));

  for (const key of ["Homelable", "Grafana"]) {
    headers = { "X-Arbor-User": "operator", ["X-Arbor-" + key]: adminHeaders["X-Arbor-" + key] };
    await page.goto(origin + "/?grant=" + key + "#monitoring");
    await portal.getByRole("heading", { name: "Monitoring" }).waitFor();
    assert.equal(await portal.locator('[data-name="Homelable"]').count(), Number(key === "Homelable"));
    assert.equal(await portal.locator('[data-name="Grafana"]').count(), Number(key === "Grafana"));
  }

  // Every grant can open the subpage by itself, even without a Desktop card.
  for (const { key, title, names } of mediaGroups) {
    headers = { "X-Arbor-User": "akadmin", ["X-Arbor-" + key]: mediaHeaders["X-Arbor-" + key] };
    await page.goto(origin + "/?grant=" + key + "#media-management");
    await mediaHeading.waitFor();
    assert.deepEqual(await portal.getByRole("heading", { level: 2 }).allTextContents(), [title]);
    assert.deepEqual(await portal.locator(".arbor-card-grid a[data-name]").evaluateAll(links =>
      links.map(link => link.dataset.name)), ["Media Management", ...names]);
    const text = await storage.allTextContents();
    assert.equal(text.length, key === "Hydrus" ? 0 : 1);
    assert.equal(/Whisparr|private\//.test(text), key === "PrivateMedia");
    assert.equal(await helper.locator("code").filter({ hasText: "apps/media/import stage private" }).count(),
      Number(key === "PrivateMedia"));
    assert.equal(/Drop in a video|ST1200|stage movies/.test(text), key === "MediaAdmin");
    assert.equal(/sftp:\/\/ash@t320-0\/big\/arbor-media\/drop\//.test(text),
      key === "MediaAdmin" || key === "PrivateMedia");
    assert.doesNotMatch(text.join(""), /RomM|GameLibrary|roms\/gba/);
    await banner.click();
    await checkGuide(names);
    if (key !== "PrivateMedia") {
      assert.equal(await portal.getByText(/Whisparr|Private queue/).count(), 0);
      await page.goto(origin + "/?grant=" + key + "#media-guide/whisparr");
      await mediaHeading.waitFor();
      assert.equal(await guide.isVisible(), false);
    } else await guide.getByText("← Media Management").click();
    await back.click();
    await mediaLink.waitFor();
    assert.equal(await workspaces.getByRole("link").count(), 1);
  }

  headers = { "X-Arbor-User": "Alice", "X-Arbor-RomM": cards("RomM") };
  await page.goto(origin + "/?grant=RomM");
  await storageLink.click();
  await storage.locator("h1:focus").waitFor();
  await page.reload();
  await storage.waitFor();
  assert.match(await storage.textContent(), /GameLibrary\/incoming\/manual/);
  assert.match(await storage.textContent(), /roms\/gba\/Example\.gba/);
  assert.doesNotMatch(await portal.textContent(), /Radarr|Whisparr|ST1200|Media Management|Drop in a video|private\//);
  await storage.getByText("← Homepage").click();
  await storageLink.waitFor();
  assert.ok(await storageLink.evaluate(el => el === document.activeElement));

  headers = { "X-Arbor-User": "akadmin", "X-Arbor-Desktop": adminHeaders["X-Arbor-Desktop"] };
  await page.goto(origin + "/?grant=Desktop#media-management");
  await workspaces.getByRole("link", { name: "Desktop" }).waitFor();
  assert.equal(await portal.getByRole("heading", { level: 1 }).count(), 0);
  assert.equal(await mediaLink.count(), 0);
  assert.equal(await monitoring.count(), 0);

  await page.goto(origin + "/?grant=Desktop#media-guide");
  assert.equal(await guide.count(), 0);
  await page.goto(origin + "/?grant=Desktop#media-storage");
  assert.equal(await storage.count(), 0);
  assert.equal(await banner.count(), 0);
  headers = adminHeaders;
  await page.goto(origin + "/?grant=Admin#media-guide/whisparr");
  await guide.locator('article[data-name="Whisparr"]:focus').waitFor();
  headers = { "X-Arbor-User": "<em>Alice</em>" };
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent("pagehide")));
  assert.equal(await menu.textContent(), "");
  assert.equal(await portal.textContent(), "");
  await page.evaluate(() => window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true })));
  await summary.getByText("Signed in as <em>Alice</em>").waitFor();
  assert.equal(await summary.locator("em").count(), 0);
  assert.equal(await menu.getByText("Manage users").count(), 0);
  await portal.getByText(/Welcome to Arbor/).waitFor();
  assert.equal(await portal.locator("h2, a").count(), 0);
  headers = undefined;
  await page.evaluate(() => document.dispatchEvent(new Event("visibilitychange")));
  await portal.getByText(/Session unavailable/).waitFor();
  assert.equal(await menu.isVisible(), false);

  headers = adminHeaders;
  await page.goto(origin);
  await mediaLink.waitFor();
  await mediaLink.click();
  await plex.waitFor();
  await summary.click();
  await menu.getByText("Sign out", { exact: true }).click();
  await portal.getByText(/could not be confirmed/).waitFor();
  assert.equal(await portal.locator("h2, a").count(), 0);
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
