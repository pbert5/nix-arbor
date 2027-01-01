"""Keep issued library credentials tied to their Authentik identity across restarts."""
from contextlib import closing
import hashlib
import re
import sqlite3
from urllib.parse import parse_qsl

import common


def fingerprint(value):
    return hashlib.sha256(value.encode()).digest()


def database():
    db = sqlite3.connect(common.STATE / "bindings.db")
    db.execute("""CREATE TABLE IF NOT EXISTS sessions (
        key BLOB PRIMARY KEY, app TEXT NOT NULL, subject TEXT NOT NULL, elevated INTEGER NOT NULL
    )""")
    return db


def remember(app, uid, elevated, result):
    tokens = [result.get(k) for k in ("AccessToken", "_access_cookie", "_refresh_cookie")]
    user = result.get("user", {})
    tokens.extend(user.get(k) for k in ("token", "refreshToken"))
    with closing(database()) as db, db:
        for token in filter(None, tokens):
            db.execute("INSERT OR IGNORE INTO sessions VALUES (?, ?, ?, ?)",
                       (fingerprint(token), app, uid, elevated))
            validate(db, token, app, uid, elevated)


def validate(db, token, app, uid, elevated, *, required=False):
    row = db.execute("SELECT app, subject, elevated FROM sessions WHERE key = ?",
                     (fingerprint(token),)).fetchone()
    # API keys issued separately by the application retain its native policy.
    if (required or row) and row != (app, uid, elevated):
        raise PermissionError()


def check(headers, app, uid, elevated):
    tokens = [headers.get("X-Arbor-Token"), headers.get("X-Arbor-Media-Token")]
    for name in ("X-Arbor-Authorization", "X-Arbor-Emby"):
        header = headers.get(name, "")
        if header.lower().startswith("bearer "):
            tokens.append(header[7:].strip())
        tokens.extend(re.findall(r'(?i)\btoken\s*=\s*"?([^",\s]+)', header))
    query = headers.get("X-Arbor-Original-URI", "").partition("?")[2]
    tokens.extend(v for k, v in parse_qsl(query) if k.lower() in ("api_key", "token", "access_token"))
    if app == "audiobookshelf" and headers.get("X-Arbor-Refresh-Header"):
        with closing(database()) as db:
            validate(db, headers["X-Arbor-Refresh-Header"], app, uid, elevated, required=True)
    access, refresh = headers.get("X-Arbor-Access"), headers.get("X-Arbor-Refresh")
    if not (any(tokens) or access or refresh):
        return ""
    with closing(database()) as db:
        for token in filter(None, tokens):
            validate(db, token, app, uid, elevated)
        if app == "audiobookshelf":
            try:
                for token in filter(None, (access, refresh)):
                    validate(db, token, app, uid, elevated, required=True)
            except PermissionError:
                # Never send the previous user's SSR cookies. The shell can
                # acquire a new session under the current outpost identity.
                return ""
            return "; ".join(k + "=" + v for k, v in (
                ("access_token", access), ("refresh_token", refresh)
            ) if v and re.fullmatch(r"[a-zA-Z0-9_./=+%-]+", v))
    return ""

def refresh_abs(headers, uid, elevated):
    """Rotate only the current subject's ABS session and bind both replacements."""
    explicit = headers.get("X-Arbor-Refresh-Header")
    refresh = explicit or headers.get("X-Arbor-Refresh")
    if not refresh:
        raise PermissionError()
    with closing(database()) as db:
        validate(db, refresh, "audiobookshelf", uid, elevated, required=True)
    status, result, _ = common.request("audiobookshelf", "POST", "/auth/refresh", {},
                                       {"X-Refresh-Token": refresh})
    if status != 200:
        raise PermissionError()
    user = result["user"]
    access, new = user["accessToken"], user["refreshToken"]
    if not access or not new:
        raise PermissionError()
    remember("audiobookshelf", uid, elevated, {"_access_cookie": access, "_refresh_cookie": new})
    if not explicit:
        user["refreshToken"] = None
    return result, {"access": access, "refresh": new}
