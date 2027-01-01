"""Edit only selected fields, after the pinned apps create their own files."""
import itertools
import json
import os
import xml.etree.ElementTree as ET

import admin

FILES = {
    "plex": "Library/Application Support/Plex Media Server/Preferences.xml",
    "tautulli": "config.ini",
    "sabnzbd": "sabnzbd.ini",
    "tdarr": "Tdarr_Server_Config.json",
    "kometa": "config.yml",
}
STEPS = ("operations", "metadata", "collections", "overlays")
SCHEMA = {
    "sabnzbd": {
        "web_color": ("Auto", "Light", "Night"),
        "queue_limit": range(0, 1001),
        "history_limit": range(0, 1001),
    },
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


def kometa(text, desired):
    # Parse node positions only. Never serialize credentials or other sections.
    import yaml

    def lookup(mapping, key):
        if not isinstance(mapping, yaml.MappingNode):
            raise ValueError("unexpected Kometa mapping")
        matches = [value for name, value in mapping.value if name.value == key]
        if len(matches) > 1:
            raise ValueError("ambiguous Kometa mapping")
        return matches[0] if matches else None

    root = yaml.compose(text, Loader=yaml.SafeLoader)
    settings = lookup(root, "settings")
    order = lookup(settings, "run_order") if settings else None
    if desired is None:
        steps = STEPS
        if order is not None:
            if not isinstance(order, yaml.SequenceNode):
                raise ValueError("unexpected Kometa run order")
            steps = [step.value for step in order.value]
        return {"run_order": ",".join(steps)}
    # Never change a shared anchor or an alias pointing to another section.
    if any(isinstance(t, (yaml.tokens.AnchorToken, yaml.tokens.AliasToken)) for t in yaml.scan(text)):
        raise ValueError("ambiguous Kometa anchors")
    steps = desired["run_order"].split(",")
    if order is not None:
        if not isinstance(order, yaml.SequenceNode) or len(order.value) != len(steps):
            raise ValueError("unexpected Kometa steps")
        for node, name in reversed(list(zip(order.value, steps))):
            if not isinstance(node, yaml.ScalarNode):
                raise ValueError("unexpected Kometa step")
            text = text[:node.start_mark.index] + name + text[node.end_mark.index:]
    else:
        mapping = settings or root
        field = "run_order: [" + ", ".join(steps) + "]"
        if settings is None:
            field = "settings: {" + field + "}"
        start = mapping.start_mark
        if mapping.flow_style:
            index = start.index + 1
            field += ", " if mapping.value else ""
        else:
            index = start.index
            field += "\n" + " " * start.column
        text = text[:index] + field + text[index:]
    if kometa(text, None) != desired:
        raise ValueError("Kometa edit failed validation")
    return text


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
        return kometa(text, desired)
    # Keep API keys out of SAB request parameters, even when debug logging is on.
    section = "[misc]" if app == "sabnzbd" else "[General]"
    result = {}
    general = False
    lines = text.splitlines(keepends=True)
    for index, line in enumerate(lines):
        if line.lstrip().startswith("["):
            general = line.strip() == section
        key, sep, value = line.partition("=")
        key = key.strip()
        if not general or not sep or key not in fields:
            continue
        if key in result:
            raise ValueError("duplicate INI preference")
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
        raise ValueError("missing INI preference")
    return result if desired is None else "".join(lines)


def capture():
    result = {}
    for app, relative in FILES.items():
        path = admin.STATE / app / relative
        directory = admin._directory(app, path.parent.relative_to(admin.STATE / app))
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
