"""Selected preferences from the pinned *arr singleton configuration resources."""

import admin
import common


_UI = {
    "firstDayOfWeek": range(7),
    "showRelativeDates": bool,
    "enableColorImpairedMode": bool,
    "theme": ("auto", "light", "dark"),
}
_MEDIA = {"copyUsingHardlinks": bool, "enableMediaInfo": bool}


def _library(*rename):
    return {
        "ui": _UI,
        "naming": {"replaceIllegalCharacters": bool, **dict.fromkeys(rename, bool)},
        "mediamanagement": _MEDIA,
    }


_RESOURCES = {
    "sonarr": _library("renameEpisodes"),
    "radarr": _library("renameMovies"),
    "lidarr": _library("renameTracks"),
    "whisparr": _library("renameMovies", "renameScenes"),
    "prowlarr": {"ui": _UI},
}
SCHEMA = {
    app: {field: rule for fields in resources.values() for field, rule in fields.items()}
    for app, resources in _RESOURCES.items()
}


def _read(app, resource, headers):
    version, _ = admin.MANAGERS[app]
    path = f"/api/{version}/config/{resource}"
    data = admin._get(app, path, headers)
    fields = _RESOURCES[app][resource]
    if (not isinstance(data, dict) or type(data.get("id")) is not int or data["id"] != 1
            or not fields.keys() <= data.keys()):
        raise RuntimeError(f"{app}: unexpected {resource} configuration")
    return path, data


def capture():
    settings = {}
    for app, resources in _RESOURCES.items():
        headers = admin._manager_headers(app)
        settings[app] = {}
        for resource, fields in resources.items():
            _, data = _read(app, resource, headers)
            settings[app].update({field: data[field] for field in fields})
    return settings


def apply(desired):
    for app, values in desired.items():
        headers = admin._manager_headers(app)
        for resource, fields in _RESOURCES[app].items():
            path, data = _read(app, resource, headers)
            changes = {field: values[field] for field in fields if values[field] != data[field]}
            if not changes:
                continue
            # The APIs replace the entire resource. Keep native-only fields local.
            status, _, _ = common.request(app, "PUT", path + "/1", data | changes, headers)
            if status not in (200, 202, 204):
                raise RuntimeError(f"{app}: {resource} update returned HTTP {status}")
