"""Single-operator UIs behind the media-admins and whisparr group gates."""
import json
import os
import re
import secrets
import stat
import subprocess
import threading
import time
import xml.etree.ElementTree as ET
from http.cookies import SimpleCookie
from pathlib import Path

import common
from common import request

STATE = Path("/fast/arbor-media")
RELEASE = Path("/var/lib/arbor-media")
MANAGERS = {
    "sonarr": ("v3", "/data/library/tv"),
    "radarr": ("v3", "/data/library/movies"),
    "lidarr": ("v1", "/data/library/music"),
    "whisparr": ("v3", "/data/library"),
    "prowlarr": ("v1", None),
}
QUEUES = ("qbittorrent", "privatequeue")


def _manager_auth(app, isolated, xml):
    # Preserve native users, API key and unrelated XML, including comments.
    # Only a mode name is remembered. A switch back to the shared VPN
    # namespace must not carry over an offline authentication exemption.
    saved = RELEASE / (app + ".native-auth")
    if xml is None:
        method = "External" if isolated else "Forms"
        return f"<Config>\n  <AuthenticationMethod>{method}</AuthenticationMethod>\n</Config>\n"
    root = ET.fromstring(xml)
    if root.tag != "Config" or len(root.findall("AuthenticationMethod")) != 1:
        raise RuntimeError("unexpected manager configuration")
    method = root.findtext("AuthenticationMethod")
    if isolated:
        if method == "External":
            return xml
        if method not in ("None", "Basic", "Forms"):
            raise RuntimeError("unexpected manager authentication method")
        saved.write_text(method)
        target = "External"
    else:
        if method not in ("None", "External"):
            return xml
        target = saved.read_text() if saved.exists() else "Forms"
        if target == "None":
            target = "Forms"
        if target not in ("None", "Basic", "Forms"):
            raise RuntimeError("invalid saved manager authentication method")
    result, count = re.subn(
        r"<AuthenticationMethod>[^<]*</AuthenticationMethod>",
        f"<AuthenticationMethod>{target}</AuthenticationMethod>", xml,
    )
    if count != 1:
        raise RuntimeError("ambiguous manager authentication")
    return result


def _loopback(conf, isolated):
    if conf is None:
        return None  # queue-init seeds the pinned defaults on first launch.
    # The image template uses Qt's old Preferences format. v5 migrates
    # those keys into a WebUI section on the first clean shutdown.
    modern = "[WebUI]" in conf.splitlines()
    section = "[WebUI]" if modern else "[Preferences]"
    key = "LocalHostAuth" if modern else "WebUI\\LocalHostAuth"
    value = key + ("=false\n" if isolated else "=true\n")
    lines = conf.splitlines(keepends=True)
    if sum(line.strip() == section for line in lines) != 1:
        raise RuntimeError("unexpected qBittorrent configuration")
    start = next(i for i, line in enumerate(lines) if line.strip() == section)
    for i in range(start + 1, len(lines)):
        if lines[i].startswith("["):
            break
        if lines[i].partition("=")[0].strip() == key:
            lines[i] = value
            return "".join(lines)
    if not isolated:
        return conf  # The image defaults to requiring authentication.
    lines[start] = section + "\n" + value
    return "".join(lines)


def _tdarr_auth(conf):
    # The pinned image defaults to native login. Keep its full account,
    # API key and SSO management features available to the operator.
    if conf is None:
        return None
    settings = json.loads(conf)
    if settings.get("auth") is not False:
        return conf
    settings["auth"] = True
    return json.dumps(settings, indent=2) + "\n"


TDARR_VERIFY = "/api/v2/auth/verify-token"


def _tdarr_credentials():
    return {"username": "arboradmin", "password": common.secret("tdarr-admin")}


def _provision_tdarr():
    status, result, _ = request("tdarr", "GET", TDARR_VERIFY)
    if status not in (401, 403):
        raise RuntimeError("Tdarr native authentication required")
    if result.get("setupAdmin") is True:
        status, _, _ = request("tdarr", "POST", "/api/v2/public/auth/register", _tdarr_credentials())
        if status != 201:
            raise RuntimeError("Tdarr initial registration failed")
    tdarr_session()


def tdarr_session():
    """Issue a native token only for the gated shared operator account."""
    if not (common.STATE / "tdarr-admin").is_file():
        raise RuntimeError("missing Tdarr operator credential")
    status, result, _ = request("tdarr", "POST", "/api/v2/public/auth/login", _tdarr_credentials())
    if status != 200:
        raise RuntimeError("Tdarr native operator login failed")
    token = result["token"]
    identity = _get("tdarr", TDARR_VERIFY, {"Authorization": "Bearer " + token})
    if identity.get("localAuth") is not True or "admin" not in identity["roles"]:
        raise RuntimeError("Tdarr operator lacks admin privileges")
    return {"accessToken": token}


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


def _directory(app, relative="."):
    # Walk beneath the trusted state root, never following an app-writable
    # symlink even when an intermediate directory is replaced concurrently.
    flags = os.O_DIRECTORY | os.O_NOFOLLOW
    directory = os.open(STATE, flags)
    try:
        for part in (app, *Path(relative).parts):
            if part in ("", "..") or "/" in part:
                raise ValueError("invalid configuration path")
            child = os.open(part, flags, dir_fd=directory)
            os.close(directory)
            directory = child
        return directory
    except BaseException:
        os.close(directory)
        raise


def _edit(app, relative, transform):
    # Do not follow app-writable symlinks or truncate linked files as root.
    path = STATE / app / relative
    uid = 34761 if app in ("whisparr", "privatequeue") else 34760
    try:
        directory = _directory(app, Path(relative).parent)
    except FileNotFoundError:
        if app in QUEUES:
            return
        raise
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


def _isolated():
    services = json.loads(Path("compose.json").read_text())["services"]
    isolated = set()
    for app in (*MANAGERS, *QUEUES, "tdarr", "sabnzbd", "bazarr", "recyclarr"):
        mode = services[app]["network_mode"]
        gateway = "gluetun-private" if app in ("whisparr", "privatequeue") else "gluetun"
        if mode == "none":
            isolated.add(app)
        elif mode != "service:" + gateway:
            raise RuntimeError(f"{app}: unexpected network mode")
    return isolated


def prepare():
    isolated = _isolated()
    for app in MANAGERS:
        _edit(app, "config.xml", lambda xml: _manager_auth(app, app in isolated, xml))
    for app in QUEUES:
        _edit(app, "qBittorrent/qBittorrent.conf", lambda conf: _loopback(conf, app in isolated))
    _edit("tdarr", "Tdarr_Server_Config.json", _tdarr_auth)


def _get(app, path, headers=None):
    status, data, _ = request(app, "GET", path, headers=headers)
    if status != 200:
        raise RuntimeError(f"{app}: {path} returned HTTP {status}")
    return data


def _manager_headers(app):
    directory = os.open(STATE / app, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        key = ET.fromstring(_read(directory, "config.xml")).findtext("ApiKey")
    finally:
        os.close(directory)
    if not key:
        raise RuntimeError(f"{app}: missing API key")
    return {"X-Api-Key": key}


def _manager(app, version, folder):
    headers = _manager_headers(app)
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
    isolated = _isolated()
    for app, args in MANAGERS.items():
        if app in isolated:
            _manager(app, *args)
    for app in QUEUES:
        if app in isolated:
            _get(app, "/api/v2/app/version")
    if "sabnzbd" in isolated:
        _get("sabnzbd", "/?skip_wizard=1")
    if "bazarr" in isolated:
        _get("bazarr", "/")
    _provision_tdarr()
