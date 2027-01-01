"""Edit only selected fields, after the pinned apps create their own files."""
import itertools
import json
import os
import re
import xml.etree.ElementTree as ET

import admin

FILES = {
    "plex": "Library/Application Support/Plex Media Server/Preferences.xml",
    "tautulli": "config.ini",
    "tdarr": "Tdarr_Server_Config.json",
    "kometa": "config.yml",
}
STEPS = ("operations", "metadata", "collections", "overlays")
SCHEMA = {
    "plex": {
        "TranscoderQuality": ("default", "0", "1", "2", "3"),
        "TranscoderThrottleBuffer": ("default", "30", "60", "90", "120", "180", "300", "600"),
    },
    "tautulli": {
        "group_history_tables": bool,
        "history_table_activity": bool,
        "show_advanced_settings": bool,
        "week_start_monday": bool,
        "home_refresh_interval": range(1, 3601),
        "date_format": ("YYYY-MM-DD", "DD/MM/YYYY", "MM/DD/YYYY", "DD-MM-YYYY", "MM-DD-YYYY"),
        "time_format": ("HH:mm", "h:mm a", "hh:mm A", "h:mm A", "HH:mm:ss"),
    },
    "tdarr": {"logLevel": ("ERROR", "WARN", "INFO", "DEBUG"), "maxLogSizeMB": range(1, 1025)},
    "kometa": {"run_order": tuple(",".join(p) for p in itertools.permutations(STEPS))},
}


def transform(app, text, desired=None):
    if not text:
        raise ValueError("missing configuration")
    fields = SCHEMA[app]
    if app == "tdarr":
        data = json.loads(text)
        if desired is None:
            return {key: data[key] for key in fields}
        return json.dumps(data | desired, indent=2) + "\n"
    if app == "plex":
        root = ET.fromstring(text)
        if root.tag != "Preferences":
            raise ValueError("unexpected Plex preferences")
        if desired is None:
            return {key: root.get(key, "default") for key in fields}
        for key, value in desired.items():
            if value == "default":
                root.attrib.pop(key, None)
            else:
                root.set(key, value)
        return ET.tostring(root, encoding="unicode", xml_declaration=True) + "\n"
    if app == "kometa":
        # Match just the block emitted by kometa.yml. No generic YAML rewriting
        # or interpolation of arbitrary user-provided keys, tokens or comments.
        blocks = re.findall(r"(?m)^settings:\n((?:[ \t]+.*\n|\n)+)", text)
        if len(blocks) != 1:
            raise ValueError("unexpected Kometa settings")
        orders = re.findall(r"(?m)^  run_order:\n((?:    - [a-z]+\n)+)", blocks[0])
        if len(orders) != 1 or text.count(orders[0]) != 1:
            raise ValueError("unexpected Kometa order")
        order = ",".join(line[6:] for line in orders[0].splitlines())
        if order not in fields["run_order"]:
            raise ValueError("unsupported Kometa order")
        if desired is None:
            return {"run_order": order}
        return text.replace(orders[0], "".join("    - " + s + "\n" for s in desired["run_order"].split(",")))
    # ConfigObj includes nested sections. Only match the General section.
    result = {}
    general = False
    lines = text.splitlines(keepends=True)
    for index, line in enumerate(lines):
        if line.lstrip().startswith("["):
            general = line.strip() == "[General]"
        key, sep, value = line.partition("=")
        key = key.strip()
        if not general or not sep or key not in fields:
            continue
        if key in result:
            raise ValueError("duplicate Tautulli preference")
        value = value.strip()
        if fields[key] is bool:
            value = {"1": True, "0": False}[value]
        elif isinstance(fields[key], range):
            value = int(value)
        result[key] = value
        if desired is not None and value != desired[key]:
            replacement = int(desired[key]) if fields[key] is bool else desired[key]
            lines[index] = f"{key} = {replacement}\n"
    if result.keys() != fields.keys():
        raise ValueError("missing Tautulli preference")
    return result if desired is None else "".join(lines)


def capture():
    result = {}
    for app, relative in FILES.items():
        path = admin.STATE / app / relative
        if path.parent.resolve() != path.parent:
            raise ValueError("unexpected configuration directory")
        directory = os.open(path.parent, os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            result[app] = transform(app, admin._read(directory, path.name))
        finally:
            os.close(directory)
    return result


def apply(desired):
    for app, values in desired.items():
        def update(text):
            if transform(app, text) == values:
                return text
            return transform(app, text, values)
        admin._edit(app, FILES[app], update)
