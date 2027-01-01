"""Bootstrap Seerr and Tautulli using the native first-run and login APIs."""

import hashlib
import http.server
import json
import os
import re
import subprocess
import threading
import time
from urllib.parse import urlencode
from xml.etree import ElementTree

from common import STATE, request, secret


class JellyfinSetup(http.server.BaseHTTPRequestHandler):
    """Only the four Jellyfin calls used by Seerr's setup wizard."""

    allowed = (
        ("POST", "/Users/AuthenticateByName"),
        ("POST", "/Auth/Keys?App=Seerr"),
        ("GET", "/Auth/Keys"),
        ("GET", "/System/Info/Public"),
    )

    timeout = 10

    def log_message(self, *args):
        pass

    def do_GET(self):
        size = int(self.headers.get("Content-Length", 0))
        if (self.command, self.path) not in self.allowed or not 0 <= size <= 4096:
            self.send_error(403)
            return
        status, data, _ = request(
            "jellyfin",
            self.command,
            self.path,
            self.rfile.read(size),
            {
                "Authorization": self.headers["Authorization"],
                "Content-Type": "application/json",
            },
        )
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        if status != 204:
            self.wfile.write(json.dumps(data).encode())

    do_POST = do_GET


def _setup_seerr():
    # Create just this socket inside the isolated container namespace, then
    # restore the caller's namespace before handling any traffic.
    pid, network = subprocess.check_output(
        [
            "docker",
            "inspect",
            "-f",
            "{{.State.Pid}} {{.HostConfig.NetworkMode}}",
            "arbor-media-seerr-1",
        ],
        text=True,
    ).split()
    if network != "none" or int(pid) <= 1:
        raise RuntimeError("Seerr setup requires the offline network")
    with (
        open("/proc/self/ns/net", "rb") as original,
        open(f"/proc/{pid}/ns/net", "rb") as target,
    ):
        os.setns(target, os.CLONE_NEWNET)
        try:
            server = http.server.HTTPServer(("127.0.0.1", 8096), JellyfinSetup)
        finally:
            os.setns(original, os.CLONE_NEWNET)
    with server:
        worker = threading.Thread(target=server.serve_forever, daemon=True)
        worker.start()
        try:
            user, headers = _seerr(
                "POST",
                "/auth/jellyfin",
                {
                    "hostname": "127.0.0.1",
                    "serverType": 2,
                    "port": 8096,
                    "urlBase": "",
                    "useSsl": False,
                    "username": "arbor",
                    "password": secret("jellyfin-admin"),
                    "email": OWNER,
                },
            )
        finally:
            server.shutdown()
    if user.get("id") != 1:
        raise RuntimeError("Unexpected Seerr owner")
    _seerr(
        "POST",
        "/user/1/settings/password",
        {"newPassword": secret("seerr-owner")},
        _cookie(headers, "connect.sid"),
    )


OWNER = "owner@arbor.invalid"


def _cookie(headers, prefix):
    for line in headers.get_all("Set-Cookie", []):
        name, _, value = line.partition(";")[0].partition("=")
        if (
            name.startswith(prefix)
            and re.fullmatch(r"[\w.%-]+", name + value)
            and value
        ):
            return f"{name}={value}"
    raise RuntimeError("Missing native session cookie")


def _seerr(method, path, data=None, cookie=None, *, api_key=None):
    headers = {"X-Api-Key": api_key} if api_key else {}
    if cookie:
        headers["Cookie"] = cookie
    status, result, headers = request("seerr", method, "/api/v1" + path, data, headers)
    if status not in (200, 201, 204):
        raise RuntimeError(f"Seerr {path} returned HTTP {status}")
    return result, headers


def _login(email, password):
    _, headers = _seerr("POST", "/auth/local", {"email": email, "password": password})
    cookie = _cookie(headers, "connect.sid")
    user, _ = _seerr("GET", "/auth/me", cookie=cookie)
    return user, cookie


def _owner():
    user, cookie = _login(OWNER, secret("seerr-owner"))
    if user["id"] != 1:
        raise RuntimeError("Unexpected Seerr owner")
    return cookie


def _resume_seerr():
    # A crash can lose the setup cookie after Seerr has already stored the
    # Jellyfin owner. Use Seerr's server API key only during this handoff.
    if not (STATE / "seerr-owner").exists():
        raise RuntimeError("No pending Seerr owner credential")
    password = secret("seerr-owner")
    key = subprocess.check_output(
        [
            "docker",
            "exec",
            "arbor-media-seerr-1",
            "node",
            "-p",
            "require('/app/config/settings.json').main.apiKey",
        ],
        text=True,
        stderr=subprocess.DEVNULL,
    ).strip()
    owner, _ = _seerr("GET", "/auth/me", api_key=key)
    if (
        owner.get("id") != 1
        or owner.get("email") != OWNER
        or owner.get("jellyfinUsername") != "arbor"
    ):
        raise RuntimeError("Unexpected Seerr owner")
    path = "/user/1/settings/password"
    state, _ = _seerr("GET", path, api_key=key)
    if state.get("hasPassword") is False:
        _seerr("POST", path, {"newPassword": password}, api_key=key)


def _provision_seerr():
    settings, _ = _seerr("GET", "/settings/public")
    if not settings["initialized"]:
        if settings["mediaServerType"] == 4:
            secret("seerr-owner")  # Persist before Seerr changes mediaServerType.
            _setup_seerr()
        elif settings["mediaServerType"] == 2:
            _resume_seerr()
        _seerr("POST", "/settings/initialize", {}, _owner())
    _owner()


def _seerr_cookie(subject, username, admin):
    # Email is a stable local identifier. Only modify accounts that prove
    # ownership with the broker's per-subject secret.
    key = hashlib.sha256(subject.encode()).hexdigest()[:40]
    email = key + "@arbor.invalid"
    password = secret("seerr-" + key)
    owner = _owner()
    status, _, _ = request(
        "seerr",
        "POST",
        "/api/v1/user",
        {
            "email": email,
            "username": username,
            "password": password,
        },
        {"Cookie": owner},
    )
    if status not in (201, 409):
        raise RuntimeError(f"Seerr user creation returned HTTP {status}")
    user, cookie = _login(email, password)
    permissions = 2 if admin else 32  # ADMIN or REQUEST, no auto-approval
    if user["id"] == 1:
        raise RuntimeError("Cannot reassign Seerr owner")
    if user["permissions"] != permissions or user["username"] != username:
        _seerr(
            "PUT",
            f"/user/{user['id']}",
            {"username": username, "permissions": permissions},
            owner,
        )
        user, _ = _seerr("GET", "/auth/me", cookie=cookie)
    if user["permissions"] != permissions:
        raise RuntimeError("Seerr permission mismatch")
    return cookie


def _tautulli_form(path, cookie, fields):
    status, html, _ = request("tautulli", "GET", path, headers={"Cookie": cookie})
    token = re.search(r'<meta name="csrf-token" content="([^"]+)"', html)
    if status != 200 or not token:
        raise RuntimeError("Missing Tautulli form")
    return request(
        "tautulli",
        "POST",
        "/auth/signin" if path == "/auth/login" else "/configUpdate",
        urlencode(fields),
        {
            "Cookie": cookie,
            "X-CSRF-Token": token[1],
            "Content-Type": "application/x-www-form-urlencoded",
        },
    )


def _tautulli_login(password):
    _, _, headers = request("tautulli", "GET", "/auth/login")
    session_id = _cookie(headers, "tautulli_session_")
    status, body, headers = _tautulli_form(
        "/auth/login",
        session_id,
        {
            "username": "tautulli",
            "password": password,
            "admin_login": "1",
        },
    )
    if status != 200 or body.get("status") != "success":
        raise RuntimeError(f"Tautulli login failed (HTTP {status})")
    return session_id + "; " + _cookie(headers, "tautulli_token_")


def _tautulli_cookie():
    cookie = _tautulli_login(secret("tautulli-admin"))
    status, _, _ = request("tautulli", "GET", "/home", headers={"Cookie": cookie})
    if status != 200:
        raise RuntimeError("Tautulli admin session rejected")
    return cookie


def _provision_tautulli():
    _, html, _ = request("tautulli", "GET", "/auth/login")
    if "On a new install" in html:
        # The image emits this once. Never print the log or put either password
        # on the command line. Rotate it via the same CSRF-protected wizard.
        logs = subprocess.check_output(
            [
                "docker",
                "exec",
                "arbor-media-tautulli-1",
                "tail",
                "-n",
                "2000",
                "/config/logs/tautulli.log",
            ],
            stderr=subprocess.STDOUT,
            text=True,
        )
        passwords = re.findall(r"Username: tautulli +Password: ([\w-]+)", logs)
        if not passwords:
            raise RuntimeError("Tautulli setup password unavailable")
        cookie = _tautulli_login(passwords[-1])
        status, body, _ = _tautulli_form(
            "/welcome",
            cookie,
            {
                "first_run": "1",
                "http_username": "tautulli",
                "http_password": secret("tautulli-admin"),
            },
        )
        if status != 200 or body.get("result") != "success":
            raise RuntimeError("Tautulli setup failed")
    _tautulli_cookie()


def provision():
    _provision_tautulli()
    print(
        "Tautulli local dashboard ready. Monitoring requires a reachable, authorized Plex server."
    )
    _provision_seerr()
    print(
        "Seerr ready. Jellyfin setup link closed. Offline searches and library updates remain unavailable."
    )
    status, body, _ = request("plex", "GET", "/identity")
    if status != 200:
        raise RuntimeError(f"Plex identity check returned HTTP {status}")
    claimed = ElementTree.fromstring(body).get("claimed")
    if claimed != "1":
        print(
            "Plex is unclaimed. Claiming requires Plex account authorization and connectivity."
        )
    print(
        "Plex Web requires native Plex sign-in. Kometa requires Plex and TMDb credentials and connectivity."
    )


_sessions = {}
_lock = threading.Lock()


def session(app, subject, username, admin, logout=False):
    """Return a backend-only cookie, after the broker checks app membership."""
    key = (app, subject)
    with _lock:
        now = time.monotonic()
        cached = _sessions.pop(key, None)
        if cached and cached[:2] == (username, admin) and now < cached[2]:
            cookie = cached[3]
        elif app == "seerr":
            cookie = _seerr_cookie(subject, username, admin)
        elif app == "tautulli":
            # Single native admin, restricted upstream to arbor-media-admins.
            cookie = _tautulli_cookie()
        else:
            raise PermissionError()
        if not logout:
            if cached and cached[3] == cookie:
                _sessions[key] = cached
            else:
                _sessions[key] = (username, admin, now + 600, cookie)
        return {"cookie": cookie}
