"""Single-operator UIs behind the media-admins and whisparr group gates."""
import json
import os
import re
import secrets
import sqlite3
import stat
import subprocess
import threading
import time
import xml.etree.ElementTree as ET
from http.cookies import SimpleCookie
from pathlib import Path

from common import request

STATE = Path("/fast/arbor-media")
MANAGERS = {
    "sonarr": ("v3", "/data/library/tv"),
    "radarr": ("v3", "/data/library/movies"),
    "lidarr": ("v1", "/data/library/music"),
    "whisparr": ("v3", "/data/library"),
    "prowlarr": ("v1", None),
}
QUEUES = ("qbittorrent", "privatequeue")


def _external(xml):
    # Preserve native users, API key and unrelated XML, including comments.
    if xml is None:
        return "<Config>\n  <AuthenticationMethod>External</AuthenticationMethod>\n</Config>\n"
    root = ET.fromstring(xml)
    if root.tag != "Config" or len(root.findall("AuthenticationMethod")) != 1:
        raise RuntimeError("unexpected manager configuration")
    result, count = re.subn(
        r"<AuthenticationMethod>[^<]*</AuthenticationMethod>",
        "<AuthenticationMethod>External</AuthenticationMethod>", xml,
    )
    if count != 1:
        raise RuntimeError("ambiguous manager authentication")
    return result


def _loopback(conf):
    if conf is None:
        return None  # queue-init seeds the pinned defaults on first launch.
    # The image template uses Qt's old Preferences format. v5 migrates
    # those keys into a WebUI section on the first clean shutdown.
    modern = "[WebUI]" in conf.splitlines()
    section = "[WebUI]" if modern else "[Preferences]"
    key = "LocalHostAuth" if modern else "WebUI\\LocalHostAuth"
    lines = conf.splitlines(keepends=True)
    if sum(line.strip() == section for line in lines) != 1:
        raise RuntimeError("unexpected qBittorrent configuration")
    start = next(i for i, line in enumerate(lines) if line.strip() == section)
    for i in range(start + 1, len(lines)):
        if lines[i].startswith("["):
            break
        if lines[i].partition("=")[0].strip() == key:
            lines[i] = key + "=false\n"
            return "".join(lines)
    lines[start] = section + "\n" + key + "=false\n"
    return "".join(lines)


def _tdarr(conf):
    settings = {} if conf is None else json.loads(conf)
    if settings.get("auth") is False:
        return conf
    db = STATE / "tdarr-server/Tdarr/DB2"
    legacy = db / "UsersJSONDB"
    sql = db / "SQL/database.db"
    if legacy.resolve() != legacy or sql.resolve() != sql:
        raise RuntimeError("unexpected Tdarr database path")
    if legacy.exists() and any(legacy.iterdir()):
        raise RuntimeError("Tdarr already has local accounts")
    if sql.exists():
        with sqlite3.connect(sql.as_uri() + "?mode=ro", uri=True) as conn:
            if conn.execute("SELECT 1 FROM usersjsondb LIMIT 1").fetchone():
                raise RuntimeError("Tdarr already has local accounts")
    settings["auth"] = False
    return json.dumps(settings, indent=2) + "\n"


def _read(directory, name):
    try:
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=directory)
    except FileNotFoundError:
        return None
    with os.fdopen(fd, encoding="utf-8") as f:
        meta = os.fstat(fd)
        if not stat.S_ISREG(meta.st_mode) or meta.st_size > 4 * 1024 * 1024:
            raise RuntimeError("invalid media configuration file")
        return f.read()


def _edit(app, relative, transform):
    # Do not follow app-writable symlinks or truncate linked files as root.
    path = STATE / app / relative
    uid = 34761 if app in ("whisparr", "privatequeue") else 34760
    if not path.parent.exists() and app in QUEUES:
        return
    if path.parent.resolve() != path.parent:
        raise RuntimeError(f"{app}: unexpected configuration path")
    directory = os.open(path.parent, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        old = _read(directory, path.name)
        if transform(old) == old:
            return
        # A running app can rewrite its config at shutdown. Re-read it.
        subprocess.run(
            ["docker", "compose", "--env-file", "/dev/null", "-p", "arbor-media",
             "-f", "compose.json", "stop", app], check=True,
        )
        new = transform(_read(directory, path.name))
        if new is None:
            return
        tmp = ".arbor-" + secrets.token_hex(16)
        fd = os.open(tmp, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600, dir_fd=directory)
        with os.fdopen(fd, "w", encoding="utf-8") as stream:
            stream.write(new)
            stream.flush()
            os.fchown(stream.fileno(), uid, uid)
            os.fsync(stream.fileno())
        os.replace(tmp, path.name, src_dir_fd=directory, dst_dir_fd=directory)
    finally:
        os.close(directory)


def prepare():
    services = json.loads(Path("compose.json").read_text())["services"]
    if any(services[app].get("network_mode") != "none"
           for app in (*MANAGERS, *QUEUES, "tdarr", "sabnzbd", "bazarr", "recyclarr")):
        raise RuntimeError("media sign-in requires isolated containers")
    for app in MANAGERS:
        _edit(app, "config.xml", _external)
    for app in QUEUES:
        _edit(app, "qBittorrent/qBittorrent.conf", _loopback)
    _edit("tdarr", "Tdarr_Server_Config.json", _tdarr)


def _get(app, path, headers=None):
    status, data, _ = request(app, "GET", path, headers=headers)
    if status != 200:
        raise RuntimeError(f"{app}: {path} returned HTTP {status}")
    return data


def _manager(app, version, folder):
    key = ET.parse(STATE / app / "config.xml").findtext("ApiKey")
    if not key:
        raise RuntimeError(f"{app}: missing API key")
    headers = {"X-Api-Key": key}
    api = f"/api/{version}/"
    if _get(app, api + "config/host", headers)["authenticationMethod"] != "external":
        raise RuntimeError(f"{app}: expected external authentication")
    _get(app, "/")
    if not folder:
        return

    path = api + "rootfolder"

    def present():
        return any(row["path"].rstrip("/") == folder for row in _get(app, path, headers))

    if present():
        return
    data = {"path": folder}
    if app == "lidarr":
        data.update(name="Music", defaultMonitorOption="none", defaultNewItemMonitorOption="none",
                    defaultQualityProfileId=_get(app, api + "qualityprofile", headers)[0]["id"],
                    defaultMetadataProfileId=_get(app, api + "metadataprofile", headers)[0]["id"])
    status, _, _ = request(app, "POST", path, data, headers)
    if status not in (200, 201) or not present():
        raise RuntimeError(f"{app}: root folder setup failed (HTTP {status})")


_session_lock = threading.Lock()
_cookie = None
_checked = 0


def recyclarr_cookie():
    """Return a native admin cookie only to the group-checked internal proxy."""
    global _cookie, _checked
    path = "/api/v1/auth/session"
    with _session_lock:
        now = time.monotonic()
        if _cookie:
            if now - _checked < 20:
                return _cookie
            status, user, _ = request("recyclarr", "GET", path, headers={"Cookie": _cookie})
            if status == 200 and user.get("username") == "admin":
                _checked = now
                return _cookie
        password = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "recyclarr-password").read_text().strip()
        status, user, headers = request("recyclarr", "POST", path, {"username": "admin", "password": password})
        if status != 200 or user.get("username") != "admin":
            raise RuntimeError("Recyclarr sign-in failed")
        cookie = SimpleCookie(headers["Set-Cookie"])["recyclarr_session"]
        _cookie = "recyclarr_session=" + cookie.coded_value
        _checked = now
        return _cookie


def provision():
    for app, args in MANAGERS.items():
        _manager(app, *args)
    for app in QUEUES:
        _get(app, "/api/v2/app/version")
    _get("sabnzbd", "/?skip_wizard=1")
    _get("bazarr", "/")
    _get("tdarr", "/")
