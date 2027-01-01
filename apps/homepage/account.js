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

  // Local line icons keep the signed-in portal usable without a third-party CDN.
  // Only the gateway decides which labels and destinations to render.
  const icons = new Map([
    ["Warhammer", "M3 3l5 1 12 15-1 1L4 8z M14 20l6-6 M15 8l3-4 3-1-1 5-4 4 M9 14l-5 6-1-1 5-6 M4 14l6 6"],
    ["Workspaces", "M2 5h9v7H2z M14 5h8v7h-8z M2 15h9v5H2z M14 15h8v5h-8z"],
    ["Desktop", "M2 4h20v13H2z M12 17v4m-5 0h10 M6 8l3 2-3 2m5 0h5"],
    ["Games", "M5 5h14l3 13-3 2-5-5h-4l-5 5-3-2z M6 10h4m-2-2v4 M15 11h.2M18 9h.2"],
    ["Media", "M3 4h18v13H3z M8 21h8 M10 8l5 3-5 3z"],
    ["Requests", "M3 8h18v11H3z M3 8l4-4h10l4 4 M9 13h6m-3-3v6"],
    ["Imports & storage", "M3 12l3-8h12l3 8v7H3z M3 12h6l1 3h4l1-3h6 M12 2v8m-3-3 3 3 3-3"],
    ["Media app guide", "M12 6C9 4 6 4 2 5v14c4-1 7-1 10 1 3-2 6-2 10-1V5c-4-1-7-1-10 1v14 M5 9h4m-4 4h4m6-4h4m-4 4h4"],
    ["Media Management", "M3 5h18v6H3z M3 15h18v6H3z M6 8h.5M6 18h.5 M11 8h7m-7 10h7"],
    ["Transfers", "M4 7h16m-4-4 4 4-4 4M20 17H4l4 4m-4-4 4-4"],
    ["Maintenance", "M3 4h18v14H3z M6 12h3l2-5 3 8 2-3h2 M9 21h6"],
    ["Media tools", "M4 7h16M4 12h16M4 17h16 M8 5v4m8 1v4m-6 1v4"],
    ["Private media", "M5 10h14v11H5z M8 10V7a4 4 0 0 1 8 0v3 M12 14v3"],
    ["Image libraries", "M2 7h15v14H2z M6 3h15v14 M5 17l4-5 5 5 M12 10h1"],
    ["Hydrui", "M3 4h18v16H3z M3 8h18 M9 8v12 M12 16l3-4 4 4 M6 6h.2"],
    ["Hydrus Network", "M3 5h11l7 7-9 9-9-9z M7 9a1 1 0 1 0 2 0 1 1 0 1 0-2 0 M12 12l4 4 M10 14l3 3"],
    ["Git-annex", "M6 8v8m0 0c0-6 12-2 12-8 M3 5a3 3 0 1 0 6 0 3 3 0 1 0-6 0 M15 5a3 3 0 1 0 6 0 3 3 0 1 0-6 0 M3 19a3 3 0 1 0 6 0 3 3 0 1 0-6 0"],
    ["Network map", "M3 3h6v6H3z M15 15h6v6h-6z M6 9v9h9 M15 6h3v3"],
    ["Homelable", "M3 11l9-8 9 8v10h-7v-6h-4v6H3z M7 11h2m6 0h2"],
    ["Dashboards", "M3 3h18v18H3z M3 11h18M11 11v10 M6 7h5"],
    ["Disks & storage", "M3 14l4-10h10l4 10v6H3z M3 14h18m-5 3h2"],
    ["Sign-in and recovery", "M4 11h16v10H4z M7 11V7a5 5 0 0 1 10 0v4 M12 15v2"],
    ["Prometheus", "M6 17c-6-6 3-9 2-14l5 8 4-7c0 4 7 8 1 13z M8 21h8"],
    ["Alertmanager", "M4 17h16l-2-4V9a6 6 0 0 0-12 0v4z M10 20h4 M12 6v4m0 3h.2"],
    ["Blackbox exporter", "M3 4h18v16H3z M7 9l3 3-3 3m6 0h4"],
    ["Monitoring", "M2 12h5l3-9 4 18 3-9h5"],
    ["Administration", "M3 7h4m5 0h9M3 17h9m5 0h4 M7 4h5v6H7z M12 14h5v6h-5z"],

    ["Warhammer launcher", "M8 13C10 7 15 3 21 3c0 6-4 11-10 13z M9 10H5l-3 4 6-1 M14 15v4l-4 3 1-6 M6 16l-3 5 5-3 M14 9a1.5 1.5 0 1 0 3 0 1.5 1.5 0 1 0-3 0"],
    ["Warhammer Depot", "M12 2l9 5v10l-9 5-9-5V7z M3 7l9 2 9-2 M3 17l9-8 9 8H3 M12 2v7m-4 8 4 5 4-5"],
    ["Munda Manager", "M8 8a4 4 0 1 0 8 0 4 4 0 1 0-8 0 M5 21v-2c0-6 14-6 14 0v2 M5 6a3 3 0 0 0 0 6m14-6a3 3 0 0 1 0 6 M2 18q0-3 3-3m17 3q0-3-3-3"],
    ["RomM", "M6 2h12a2 2 0 0 1 2 2v13a5 5 0 0 1-5 5H6a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2z M7 5h10v7H7z M7 17h4m-2-2v4m5-2h.2m2.8-2h.2"],
    ["Plex", "M6 4h6l6 8-6 8H6l6-8z"],
    ["Jellyfin", "M10 4q2-3 4 0l7 13q1.5 3-2 3H5q-3.5 0-2-3z M12 9l4 7H8z"],
    ["Audiobookshelf", "M3 13v-2a9 9 0 0 1 18 0v2 M3 12h4v7H5a2 2 0 0 1-2-2z M21 12h-4v7h2a2 2 0 0 0 2-2z M10 14v3m4-4v5"],
    ["Kavita", "M12 6c-3-3-6-3-10-2v14c4-1 7-1 10 2 3-3 6-3 10-2V4c-4-1-7-1-10 2v14 M5 8c2-.3 3 0 4 1m-4 3c2-.3 3 0 4 1m6-4c1-1 2-1.3 4-1m-4 5c1-1 2-1.3 4-1"],
    ["Seerr", "M10 4a6 6 0 1 0 0 12 6 6 0 1 0 0-12 M14 14l6 6 M7 10h6m-3-3v6"],
    ["Sonarr", "M3 5h18v12H3z M9 21h6m-3-4v4 M5 11h3l2-3 3 6 2-3h4"],
    ["Radarr", "M3 4h18v16H3z M7 4v16m10-16v16 M3 9h4m-4 6h4m10-6h4m-4 6h4 M10 9l5 3-5 3z"],
    ["Lidarr", "M3 14v-4m4 7V7m5 13V4m5 13V7m4 7v-4"],
    ["Prowlarr", "M3 21a9 9 0 0 1 18 0 M7 21a5 5 0 0 1 10 0 M12 21h.25M12 3v4M4 6l2 3m14-3-2 3"],
    ["Bazarr", "M3 5h18v12h-8l-5 4v-4H3z M6 10h5m3 0h4 M6 13h12"],
    ["qBittorrent", "M4 18h16v-4h-3l-2 2H9l-2-2H4z M12 3v9m-3-3 3 3 3-3 M7 21h10"],
    ["SABnzbd", "M7 3h10l4 4v13H3V7z M3 7h18 M8 12h8m-8 4h8"],
    ["Tautulli", "M12 3a9 9 0 1 0 9 9h-9z M16 3v5h5a7 7 0 0 0-5-5"],
    ["Tdarr", "M4 7h16m-4-4 4 4-4 4 M20 17H4m4-4-4 4 4 4 M10 10l4 2-4 2z"],
    ["Recyclarr", "M20 9a8 8 0 0 0-14-3L3 9m0-5v5h5 M4 15a8 8 0 0 0 14 3l3-3m0 5v-5h-5 M10 12l2-2 2 2-2 2z"],
    ["Whisparr", "M2 12s4-6 10-6 10 6 10 6-4 6-10 6S2 12 2 12z M9 12a3 3 0 1 0 6 0 3 3 0 1 0-6 0 M4 20L20 4"],
    ["Private queue", "M3 5h11M3 10h11M3 15h5M3 20h5 M12 14h9v7h-9z M14 14v-2a2.5 2.5 0 0 1 5 0v2"],
    ["Git-annex · r640-0", "M3 14l3-10h12l3 10v6H3z M3 14h18 M6 17h.5m3 0h.5m4 0h4"],
    ["Git-annex · t320-0", "M6 2h12v20H6z M9 6h6M9 9h6 M10 16a2 2 0 1 0 4 0 2 2 0 1 0-4 0"],
    ["Grafana", "M3 20V4m0 16h18 M7 16v-5m6 5V4m6 12V8"],
    ["Registry", "M4 6a8 3.5 0 1 0 16 0A8 3.5 0 1 0 4 6v12a8 3.5 0 0 0 16 0V6 M4 12a8 3.5 0 0 0 16 0"],
    ["Coordination", "M9 3h6v6H9z M2 15h6v6H2z M16 15h6v6h-6z M12 9v3m-7 3v-3h14v3"],
    ["Host metrics", "M5 5h14v14H5z M9 9h6v6H9z M9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3"],
    ["Service health", "M4 13C-3 4 7 0 12 7c5-7 15-3 8 6l-8 8-5-5 M2 13h6l2-4 3 7 2-4h6"],
    ["Security controls", "M12 2l9 4v5c0 5-4 9-9 11-5-2-9-6-9-11V6z M8 12l3 3 5-6"],
    ["Registry & coordination", "M3 4v16h18 M6 15l5-6 4 3 6-8 M16 4h5v5"],
    ["Authentik administration", "M3 10V7l9-5 9 5v3z M6 10v8m4-8v8m4-8v8m4-8v8 M4 18h16m-18 3h20"],
    ["Manage Registry", "M12 3v18M4 6l8 5 8-5M4 14l8 5 8-5M2 4h4v4H2zM18 4h4v4h-4z"],
    ["Manage users", "M5 7a4 4 0 1 0 8 0 4 4 0 1 0-8 0 M2 21v-2c0-7 14-7 14 0v2 M16 10h6m-3-3v6"],
    ["r640-0", "M3 3h18v7H3z M3 14h18v7H3z M6 6.5h.5m3 0h.5 M6 17.5h.5m3 0h.5"],
    ["CrowdSec", "M21 12a9 9 0 1 1-9-9 M17 12a5 5 0 1 1-5-5 M12 12l9-9m-4 0h4v4"],
  ]);

  function decorate(node, name) {
    node.dataset.name = name;
    const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    const path = document.createElementNS(svg.namespaceURI, "path");
    path.setAttribute("d", icons.get(name) ?? "M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("aria-hidden", "true");
    svg.append(path);
    node.prepend(svg);
  }

  // These notes describe cards, never grant access or supply app URLs.
  const mediaNotes = new Map([
    ["Jellyfin", ["Watch movies and TV or play music",
      "Start here to play something the household already has. Choose a library, pick a title and press Play. Jellyfin remembers where you stopped."]],
    ["Plex", ["Stream your library with Plex",
      "This opens Plex in your browser. The server must first be linked to a Plex account, and Plex has its own sign-in. Arbor doesn’t yet provide a connection for TV or phone apps."]],
    ["Audiobookshelf", ["Listen to audiobooks and podcasts",
      "Choose a book by chapter or a podcast by episode. You can change the playback speed and resume where you left off."]],
    ["Kavita", ["Read ebooks and comics",
      "Open a book in the browser, turn pages and save your place. Use the reading controls to zoom in on a comic or adjust the text in an ebook."]],
    ["Seerr", ["Request a movie or show",
      "Use this when a title is missing from the library. Search for it and follow the request through approval. Online search needs a connection, and an approved request still needs a file before you can watch it."]],
    ["Sonarr", ["Organize TV shows and episodes",
      "Keeps episodes together by series and season. If a show skips from episode 3 to 5, check here to see whether episode 4 is missing or filed under the wrong name."]],
    ["Radarr", ["Organize movies",
      "Matches movie files to titles and release years. Use it to see which version of a film you have, where it lives and whether it meets your picture quality preferences."]],
    ["Lidarr", ["Organize music by artist and album",
      "Matches tracks to albums and artists. Open an album to check for missing songs or find tracks that landed under the wrong release."]],
    ["Bazarr", ["Manage subtitles",
      "Check which movies and episodes have subtitles in your language. It can match subtitle files to videos and adjust the timing if words appear too early or too late."]],
    ["Prowlarr", ["Manage search sources",
      "An indexer is a searchable catalog of available files. This tool keeps the list of catalogs and shares it with library managers. It doesn’t transfer the files itself."]],
    ["qBittorrent", ["Check torrent transfers",
      "A torrent transfers pieces of a file between computers. This queue shows progress and where each file will be saved. Transfers and sharing are disabled while isolated."]],
    ["SABnzbd", ["Check Usenet transfers",
      "Usenet stores files in parts on a server. This queue uses a list called an NZB to find the parts, check them and unpack the finished file. It needs a provider connection."]],
    ["Tautulli", ["Check Plex playback and history",
      "See what’s playing, which devices are streaming and whether the server is converting video during playback. Statistics appear once a Plex server is connected."]],
    ["Tdarr", ["Convert video files",
      "Use this to make video files easier to play on a device or reduce storage use. Check the conversion rules before starting a job because it can replace the original file."]],
    ["Recyclarr", ["Keep quality rules consistent",
      "Applies saved rules for resolution, sound and preferred releases to TV and movie managers. Review the rules before syncing because a sync can change which versions those tools prefer."]],
    ["Whisparr", ["Organize the private video library",
      "Manages adult videos in a separate library with its own access group. Check here for private titles and file locations. The household library stays separate."]],
    ["Private queue", ["Check private torrent transfers",
      "This second torrent client has its own download folder and access rules. Jobs here stay separate from the household queue. Transfers are disabled while isolated."]],
    ["Hydrui", ["Manage images in your browser",
      "Search, import and tag files in the same shared library as the Hydrus desktop. Use the desktop for client settings or to unlock a password-protected library."]],
    ["Hydrus Network", ["Tag and search images",
      "Find pictures by combining tags, organize collections and compare duplicates. This opens a shared desktop. Close the browser tab when you’re done so the app stays open for others."]],
  ]);
  const guideHash = "#media-guide";
  const guide = element("div");
  guide.className = "arbor-guide";
  const guideTopics = new Map([
    ["Media", "Watch, listen or read"],
    ["Requests", "Ask for a title"],
    ["MediaAdmin", "Organize files"],
    ["Transfers", "Search and transfer"],
    ["Maintenance", "Check playback and quality"],
    ["PrivateMedia", "Manage private media"],
    ["Hydrus", "Browse and tag images"],
  ]);
  const guideHref = name => guideHash + "/" + encodeURIComponent(name.toLowerCase());

  function guideBanner() {
    const banner = link("", guideHash);
    banner.className = "arbor-guide-banner";
    decorate(banner, "Media app guide");
    const text = element("span");
    text.append(element("strong", "What am I looking at?"),
      element("small", "Find the right app and learn what it does."));
    banner.append(text, element("b", "Open guide →"));
    return banner;
  }

  function buildGuide(groups) {
    const back = link("← Media Management", mediaHash);
    back.className = "arbor-back";
    const heading = element("h1", "Media app guide");
    heading.tabIndex = -1;
    decorate(heading, "Media app guide");
    guide.append(back, heading);
    // Split the larger tools section by task, keeping the gateway's exact entries.
    const topics = groups.flatMap(([key, title, entries]) => {
      if (key !== "MediaAdmin") return [[key, title, entries]];
      const organize = [], transfers = [], maintenance = [];
      for (const app of entries) {
        if (["Prowlarr", "qBittorrent", "SABnzbd"].includes(app.name)) transfers.push(app);
        else if (["Tautulli", "Tdarr", "Recyclarr"].includes(app.name)) maintenance.push(app);
        else organize.push(app);
      }
      return [[key, title, organize], ["Transfers", "Transfers", transfers],
        ["Maintenance", "Maintenance", maintenance]].filter(([, , apps]) => apps.length);
    });
    const nav = element("nav");
    nav.setAttribute("aria-label", "Jump to a topic");
    if (topics.length > 1) guide.append(nav);
    if (groups.some(([key]) => key !== "Hydrus")) {
      const note = element("p");
      note.className = "arbor-guide-note";
      note.append(element("strong", "Downloads are off. "),
        "You can browse what’s already on Arbor. Requesting a title or adding it to a queue won’t download it.");
      guide.append(note);
    }
    for (const [key, title, entries] of topics) {
      const topic = guideTopics.get(key);
      const section = element("h2", topic);
      section.tabIndex = -1;
      section.dataset.route = guideHash + "/topic/" + key;
      decorate(section, title);
      nav.append(link(topic, section.dataset.route));
      const grid = element("div");
      grid.className = "arbor-guide-grid";
      guide.append(section, grid);
      for (const { name, href, description } of entries) {
        const [purpose, explanation] = mediaNotes.get(name) || [description, ""];
        const article = element("article");
        article.tabIndex = -1;
        article.dataset.route = guideHref(name);
        article.dataset.name = name;
        const label = element("h3", name);
        decorate(label, name);
        const links = element("footer");
        links.append(link("Open " + name + " ↗", href), link("Back to apps", mediaHash));
        article.append(label, element("strong", purpose), element("p", explanation), links);
        grid.append(article);
      }
    }
  }

  const storageHash = "#media-storage";
  const storage = element("div");
  storage.className = "arbor-storage";
  const storageName = "Imports & storage";

  function storageBanner() {
    const banner = link("", storageHash);
    banner.className = "arbor-guide-banner";
    decorate(banner, storageName);
    const text = element("span");
    text.append(element("strong", "Where do my files go?"),
      element("small", "Follow a file from the first copy to the library."));
    banner.append(text, element("b", "Imports & storage →"));
    return banner;
  }

  function buildStorage(groups, games) {
    const canManage = groups.some(([key]) => key === "MediaAdmin");
    const canPrivate = groups.some(([key]) => key === "PrivateMedia");
    const back = link("← Homepage", "#");
    back.className = "arbor-back";
    storage.append(back);
    if (groups.length) {
      const apps = link("Media Management", mediaHash);
      apps.className = "arbor-back";
      storage.append("  ·  ", apps);
    }
    const heading = element("h1", storageName);
    heading.tabIndex = -1;
    decorate(heading, storageName);
    storage.append(heading);
    const grid = element("div");
    grid.className = "arbor-guide-grid";
    const code = text => element("code", text);
    if (canManage || games || canPrivate) {
      const bookmark = element("p");
      bookmark.append("On T320 as ", code("ash"), ", open ", code("/big/arbor-media/drop/"),
        ". From another machine, bookmark ", code("sftp://ash@t320-0/big/arbor-media/drop/"),
        " in your file manager. Open a subfolder before pasting files. The top level is read-only.");
      storage.append(bookmark);
    }
    storage.append(grid);
    function task(title, accent, steps) {
      const section = element("section");
      section.dataset.name = accent;
      const label = element("h2", title);
      decorate(label, accent);
      const list = element("ol");
      for (const parts of steps) {
        const step = element("li");
        step.append(...parts);
        list.append(step);
      }
      section.append(label, list);
      grid.append(section);
      return section;
    }
    if (canManage) {
      task("Drop in a video", "Media tools", [
        ["Drop a loose video into ", code("inbox"), ". Arbor checks every minute and moves files that have been unchanged for at least 90 seconds and are no longer being written."],
        [code("Show.Name.S01E02.mkv"), " goes to ", code("tv/Show Name/Season 01/Show.Name.S01E02.mkv"), ". Other loose videos go to ", code("movies/<filename stem>/<original filename>"), ". Both paths are under ", code("/big/arbor-media/public/library/"), "."],
        ["Arbor uses filenames and folders to sort offline. It skips internet metadata and Radarr, Sonarr and Lidarr matching. Conflicts, partial uploads and unsupported files stay in the import folder for review."],
        ["Jellyfin refreshes automatically. For other players, refresh the library if the file hasn’t appeared."],
      ]);
      task("Drop into a specific library", "Media", [
        ["Drop files and folders into ", code("movies"), ", ", code("tv"), ", ", code("music"), ", ", code("books"), ", ", code("audiobooks"), " or ", code("podcasts"), " alongside ", code("inbox"), "."],
        ["Group books by author and title, music by artist and album, and podcasts by show. Arbor preserves the folder structure within each category, such as ", code("books/Author/Title/Title.epub"), "."],
        ["A loose video in ", code("tv"), " without an episode number such as ", code("S01E02"), " stays there for review. Refresh the matching library in the reader or player and open the imported item."],
      ]);
    } else if (groups.some(([key]) => key === "Media" || key === "Requests")) {
      task("Add a household title", "Media", [
        ["Give the operator the title, category and file. Include the release year or episode number to help match it."],
        ["After the operator adds the file and scans the library, reopen the player or reader and search for the title."],
      ]);
    }
    if (games) {
      task("Add a game to RomM", "RomM", [
        ["Drop the game into its platform folder under ", code("roms"), ". For Game Boy Advance, use ", code("roms/gba/Example.gba"), "."],
        ["When the transfer has settled, Arbor moves the game to the matching platform in ", code("/fast/GameLibrary/roms"), ". Loose games outside a platform folder stay in ", code("/fast/GameLibrary/incoming/manual"), " for review."],
        ["Run a library scan in RomM with scan access. Check the platform and open the game. ", code("/big/GameLibrary"), " is a separate archive."],
      ]);
    }
    if (canPrivate) {
      task("Import private videos", "Whisparr", [
        ["Drop the video into ", code("private"), " using the operator’s file manager. This folder accepts uploads. Access to the finished private library is separate."],
        ["Arbor watches this folder and ", code("/big/arbor-media/private/imports"), " separately and moves settled videos into ", code("/big/arbor-media/private/library"), ". Catalog matching in Whisparr is separate."],
      ]);
    }

    if (canManage || canPrivate) {
      const commands = element("details");
      commands.append(element("summary", "Copy from R640 with the import helper"),
        element("p", "From the repository root, replace FILE or FOLDER with your source path. The helper copies files and skips existing ones."));
      if (canManage) {
        commands.append(element("p", "Use stage to queue an automatic household import or publish to copy an organized folder directly into the library."),
          code("apps/media/import stage movies FILE"), code("apps/media/import publish movies FOLDER"));
        if (games) commands.append(code("apps/media/import stage games FILE"), code("apps/media/import publish games/gba FILE"));
      }
      if (canPrivate) {
        commands.append(element("p", "The private transfer helper uses root SSH access to copy as the private user."),
          code("apps/media/import stage private FILE"));
      }
      storage.append(commands);
    }
    if (!canManage) return;

    const map = element("div");
    map.className = "arbor-storage-map";
    function machine(host, title, pools) {
      const box = element("section");
      box.dataset.name = host;
      box.append(element("strong", title));
      for (const [name, use] of pools) {
        const pool = element("div");
        pool.append(element("b", name), element("p", use));
        box.append(pool);
      }
      map.append(box);
    }
    machine("t320-0", "T320-0 · Active storage", [
      ["/big · ZFS mirror", "Household imports and libraries" + (games ? " · Game archive" : "")],
      ["/fast · ZFS stripe", "App state in /fast/arbor-media" + (games ? " · Active RomM library" : "")],
    ]);
    machine("r640-0", "R640-0 · Reserved", [
      ["ST1200 · 1.2 TB · ext4", "Optional collection disk. Mount pending. Copy selected files to T320 explicitly."],
    ]);
    storage.append(map);
    const disks = element("details");
    disks.append(element("summary", "Add a drive or change where files go"),
      element("p", "The destination folder selects the pool. Arbor never pools these machines or spills files onto another drive when space runs low."),
      element("p", "1. Check the disk’s identity, contents and backups. Have the operator mount the intended filesystem by stable UUID. Verify the source, free space and write permissions before copying."),
      element("p", "2. For the reserved R640 disk, review its contents read-only. Once approved and deployed, start arbor-collections.service to mount it at /srv/arbor-collections/st1200. Use arbor-media/imports/<category> or arbor-media/library/<category> underneath it. Copy selected files to the matching T320 folders and verify them there."),
      element("p", "3. The active paths are fixed. Plan a backed-up migration covering the host mount, apps/media/settings.nix, Compose mounts, release checks and import helper together. Changing a setting alone will not move files. Leave r640Library off unless a dedicated household filesystem is also mounted on T320 at /mnt/arbor-r640-media. Verify the library after the change."));
    storage.append(disks);
  }

  const account = element("details");
  account.id = "arbor-account";
  const summary = element("summary");
  const actions = element("div");
  const portal = element("div");
  portal.id = "arbor-apps";
  const home = element("div");
  const media = element("div");
  const monitoring = element("div");
  const monitoringHash = "#monitoring";
  const mediaHash = "#media-management";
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
    home.replaceChildren();
    media.replaceChildren();
    monitoring.replaceChildren();
    guide.replaceChildren();
    storage.replaceChildren();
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

  function showView(previous) {
    if (!home.isConnected) return;
    const route = location.hash;
    const entry = Array.from(guide.querySelectorAll("[data-route]")).find(el => el.dataset.route === route);
    const showGuide = guide.isConnected && (route === guideHash || !!entry);
    const showMedia = media.isConnected && (route === mediaHash ||
      (!showGuide && route.startsWith(guideHash + "/")));
    const showMonitoring = monitoring.isConnected && route === monitoringHash;
    const showStorage = storage.isConnected && route === storageHash;
    home.hidden = showMedia || showGuide || showStorage || showMonitoring;
    monitoring.hidden = !showMonitoring;
    storage.hidden = !showStorage;
    media.hidden = !showMedia;
    guide.hidden = !showGuide;
    if (previous !== undefined || entry) {
      const trigger = Array.from(media.querySelectorAll(".arbor-help")).find(el => el.hash === previous);
      const target = showMonitoring ? monitoring.querySelector("h1")
        : showStorage ? storage.querySelector("h1")
        : showGuide ? entry || guide.querySelector("h1")
        : showMedia ? trigger || media.querySelector("h1")
        : previous === monitoringHash ? home.querySelector('[href="#monitoring"]')
        : (previous === storageHash && home.querySelector('[href="#media-storage"]')) || home.querySelector('[href="#media-management"]');
      target?.focus({ preventScroll: true });
      target?.scrollIntoView({ block: entry?.tagName === "ARTICLE" || target === trigger ? "center" : "start" });
    }
  }
  window.addEventListener("hashchange", event => showView(new URL(event.oldURL).hash));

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
    const mediaGroups = [["Media", "Media"], ["Requests", "Requests"], ["MediaAdmin", "Media tools"],
      ["PrivateMedia", "Private media"], ["Hydrus", "Image libraries"]]
      .map(([key, title]) => [key, title, JSON.parse(read(key) || "[]")])
      .filter(([, , entries]) => entries.length);
    const workspaces = JSON.parse(read("Desktop") || "[]");
    const romm = JSON.parse(read("RomM") || "[]");
    const games = romm.length > 0;
    const hasStorage = games || mediaGroups.some(([key]) => key !== "Hydrus");
    if (games) romm.push({ name: storageName, href: storageHash, description: "Add games to RomM" });
    if (mediaGroups.length) {
      workspaces.push({ name: "Media Management", href: mediaHash, description: "Libraries, requests and media tools" });
      const back = link("Back to Homepage", "#");
      back.className = "arbor-back";
      const heading = element("h1", "Media Management");
      heading.tabIndex = -1;
      decorate(heading, "Media Management");
      media.append(back, heading, guideBanner());
      if (hasStorage) media.append(storageBanner());
      buildGuide(mediaGroups);
      if (hasStorage) guide.querySelector("h1").after(storageBanner());
    }
    const map = JSON.parse(read("Homelable") || "[]");
    const dashboards = JSON.parse(read("Grafana") || "[]");
    let apps = 0;
    if (map.length || dashboards.length) {
      const description = [map.length && "Container networks", dashboards.length && "Grafana dashboards"]
        .filter(Boolean).join(" · ");
      workspaces.push({ name: "Monitoring", href: monitoringHash, description });
      const back = link("Back to Homepage", "#");
      back.className = "arbor-back";
      const heading = element("h1", "Monitoring");
      heading.tabIndex = -1;
      decorate(heading, "Monitoring");
      monitoring.append(back, heading);
      addGroup(monitoring, "Homelable", "Network map", map);
      addGroup(monitoring, "Grafana", "Dashboards", dashboards);
    }
    function addGroup(view, key, title, entries) {
      if (!entries.length) return;
      const grid = element("div");
      grid.className = "arbor-card-grid";
      const heading = element("h2", title);
      decorate(heading, title);
      view.append(heading, grid);
      for (const { name, description, href } of entries) {
        const card = link(name, href);
        decorate(card, name);
        const notes = view === media && mediaNotes.get(name);
        const detail = element("small", notes ? notes[0] : description);
        card.append(detail);
        if (notes) {
          const tile = element("div");
          tile.className = "arbor-media-card";
          tile.dataset.name = name;
          const help = link("?", guideHref(name));
          help.className = "arbor-help";
          help.setAttribute("aria-label", "What does " + name + " do?");
          tile.append(card, help);
          grid.append(tile);
        } else grid.append(card);
        if (key === "Admin") actions.append(link(name, href));
        else apps++;
        if (key === "Grafana" && name === "Grafana") widget("stats", detail, signal);
      }
      if (key === "Admin") {
        const counts = element("div", "CrowdSec");
        decorate(counts, "CrowdSec");
        for (const path of ["alerts", "bans"]) {
          const value = element("small");
          counts.append(value);
          widget(path, value, signal);
        }
        grid.append(counts);
      }
    }
    for (const [key, title] of [["Games", "Warhammer"], ["RomM", "Games"], ["Desktop", "Workspaces"],
      ["Annex", "Git-annex"], ["Admin", "Administration"]]) {
      addGroup(home, key, title, key === "Desktop" ? workspaces : key === "RomM" ? romm : JSON.parse(read(key) || "[]"));
    }
    for (const [key, title, entries] of mediaGroups) addGroup(media, key, title, entries);
    if (!apps) home.append(element("p",
      "Welcome to Arbor. Review your security settings and save recovery codes. Ask your administrator for app access, then sign in again."));
    portal.append(home);
    if (monitoring.childElementCount) portal.append(monitoring);
    if (mediaGroups.length) portal.append(media, guide);
    if (hasStorage) {
      buildStorage(mediaGroups, games);
      portal.append(storage);
    }
    showView();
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
