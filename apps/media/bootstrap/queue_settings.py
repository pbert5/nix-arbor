"""Display and confirmation preferences only. Never replay whole API responses."""
import json
import os
import re
from urllib.parse import urlencode

import admin
import common

SCHEMA = {
    **{app: {
        "confirm_remove_all_tags": bool,
        "confirm_remove_tracker_from_all_torrents": bool,
        "confirm_torrent_deletion": bool,
        "confirm_torrent_recheck": bool,
        "refresh_interval": range(1000, 60001),
    } for app in admin.QUEUES},
    "sabnzbd": {
        "web_color": ("Auto", "Light", "Night"),
        "queue_limit": range(0, 1001),
        "history_limit": range(0, 1001),
    },
    "bazarr": {
        "page_size": (25, 50, 100, 250, 500, 1000),
        "theme": ("auto", "light", "dark"),
    },
}


def _key(app):
    # Read only the native key from the pinned format. Other Bazarr sections
    # can contain credentials with exactly the same name.
    directory = os.open(admin.STATE / app, os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        if app == "bazarr":
            child = os.open("config", os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=directory)
            try:
                text = admin._read(child, "config.yaml")
            finally:
                os.close(child)
            section = r"^auth:\n((?:  .*\n?)*)"
            field = r"^  apikey: ([a-f0-9]{32})$"
        else:
            text = admin._read(directory, "sabnzbd.ini")
            section = r"^\[misc\]\n((?:[^\[\n].*\n?|\n)*)"
            field = r"^api_key = ([a-f0-9]{32})$"
    finally:
        os.close(directory)
    blocks = re.findall(section, text or "", re.MULTILINE)
    keys = re.findall(field, blocks[0], re.MULTILINE) if len(blocks) == 1 else []
    if len(keys) != 1:
        raise RuntimeError(f"{app}: missing or ambiguous native API key")
    return keys[0]


def _api(app, path, form=None, headers=None):
    headers = dict(headers or {})
    if form is not None:
        headers["Content-Type"] = "application/x-www-form-urlencoded"
    status, body, _ = common.request(
        app, "POST" if form is not None else "GET", path,
        urlencode(form) if form is not None else None, headers,
    )
    if status != (204 if app == "bazarr" and form is not None else 200):
        raise RuntimeError(f"{app}: preferences API returned HTTP {status}")
    return body


def _sab(mode, **params):
    # The native API also accepts reads via POST. Keep apikey out of URLs.
    body = _api("sabnzbd", "/api", {
        "mode": mode, "apikey": _key("sabnzbd"), "section": "misc",
        "output": "json", **params,
    })
    if not isinstance(body, dict) or "config" not in body:
        raise RuntimeError("sabnzbd: preferences API failed")
    return body["config"]["misc"]


def _read(app):
    if app == "sabnzbd":
        settings = _sab("get_config")
    elif app == "bazarr":
        settings = _api(app, "/api/system/settings", headers={"X-API-KEY": _key(app)})["general"]
    else:
        settings = _api(app, "/api/v2/app/preferences")
    return {name: settings[name] for name in SCHEMA[app]}


def capture():
    return {app: _read(app) for app in SCHEMA}


def apply(desired):
    for app, values in desired.items():
        current = _read(app)
        changes = {k: v for k, v in values.items()
                   if type(current[k]) is not type(v) or current[k] != v}
        if not changes:
            continue
        if app == "sabnzbd":
            for name, value in changes.items():
                _sab("set_config", keyword=name, value=value)
        elif app == "bazarr":
            fields = {"settings-general-" + k: v for k, v in changes.items()}
            _api(app, "/api/system/settings", fields, {"X-API-KEY": _key(app)})
        else:
            _api(app, "/api/v2/app/setPreferences", {"json": json.dumps(changes)})
