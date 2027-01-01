// Audiobookshelf 3.0.1 on Node 24. Apply the identity check *after* native
// authentication resolves the current database user, including for API keys.
"use strict";
const {createHash} = require("node:crypto");
const {readFileSync} = require("node:fs");
const {registerHooks} = require("node:module");
const {pathToFileURL} = require("node:url");

function identity(headers) {
  const uid = headers["x-arbor-uid"];
  const elevated = headers["x-arbor-elevated"];
  if (!/^[a-zA-Z0-9_-]{1,128}$/.test(uid || "") || !["0", "1"].includes(elevated)) return null;
  return {
    username: "arbor" + createHash("sha256").update(uid).digest("hex").slice(0, 24),
    admin: elevated === "1"
  };
}

function matches(headers, user) {
  const subject = identity(headers);
  return subject && subject.username === user?.username && subject.admin === user.isAdminOrUp;
}

function allowed(req, user) {
  // Offline loopback only. nginx overwrites both headers on every external
  // request. The local bootstrap client and Next SSR do not supply either.
  const h = req.headers;
  return (!("x-arbor-uid" in h) && !("x-arbor-elevated" in h)) || matches(h, user);
}

function bindEngine(engine) {
  // A polling client or upgrade must keep the initial authenticated identity.
  engine.use((req, res, next) => {
    const prior = engine.clients[req._query.sid]?.request?.headers;
    if (!identity(req.headers) || (prior && (
      prior["x-arbor-uid"] !== req.headers["x-arbor-uid"] ||
      prior["x-arbor-elevated"] !== req.headers["x-arbor-elevated"]
    ))) return next(new Error("Arbor identity mismatch"));
    next();
  });
}

module.exports = {allowed, matches, bindEngine};

// Keep the image immutable. Check the precise integration points before the
// listener starts and fail closed if an image upgrade changes them.
const sources = new Map();
function patch(file, edits) {
  const path = "/app/dist-server/server/" + file;
  let source = readFileSync(path, "utf8");
  for (const [marker, replacement] of edits) {
    if (source.split(marker).length !== 2) throw new Error("Unexpected Audiobookshelf source: " + file);
    source = source.replace(marker, () => replacement);
  }
  sources.set(pathToFileURL(path).href, '"use strict";\nconst arbor = require(' +
    JSON.stringify(__filename) + ');\n' + source);
}

const loginGuard = "if (!arbor.allowed(req, req.user)) return res.sendStatus(403);";
patch("Auth.js", [
  ["return passport.authenticate('jwt', { session: false })(req, res, next);",
   `return passport.authenticate('jwt', { session: false })(req, res, err => {
      if (err) return next(err);
      ${loginGuard}
      next();
    });`],
  ["async handleLoginSuccessBasedOnCookie(req, res) {",
   "async handleLoginSuccessBasedOnCookie(req, res) { " + loginGuard],
  ["passport.authenticate('local'), async (req, res) => {",
   "passport.authenticate('local'), async (req, res) => { " + loginGuard],
  ["const allDevices = req.query.allDevices === '1';",
   `const allDevices = req.query.allDevices === '1';
    const claims = refreshToken && TokenManager.validateAccessToken(refreshToken);
    if (claims?.userId && !arbor.allowed(req, await Database.userModel.getUserById(claims.userId)))
      return res.sendStatus(403);`]
]);
patch("auth/TokenManager.js", [
  ["if (isGracePeriod) {",
   "if (!arbor.allowed(req, user)) return {error: 'Invalid refresh token'}; if (isGracePeriod) {"]
]);
patch("SocketAuthority.js", [
  ["io.on('connection', (socket) => {",
   "arbor.bindEngine(io.engine); io.on('connection', (socket) => {"],
  ["if (!user.isActive) {",
   `if (!arbor.matches(socket.handshake.headers, user)) {
      socket.emit('auth_failed', { message: 'Invalid user' });
      return socket.disconnect(true);
    }
    if (!user.isActive) {`]
]);

registerHooks({
  load(url, context, nextLoad) {
    if (!sources.has(url)) return nextLoad(url, context);
    return {format: "commonjs", shortCircuit: true, source: sources.get(url)};
  }
});
