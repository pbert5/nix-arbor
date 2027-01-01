"""Only closed, typed preference values may cross the host/Git boundary."""
import difflib
import json
import subprocess
import tempfile
from pathlib import Path
import sys

import common
import arr_settings
import file_settings
import lib_settings
import queue_settings

ADAPTERS = (file_settings, arr_settings, queue_settings, lib_settings)
SCHEMA = {name: fields for adapter in ADAPTERS for name, fields in adapter.SCHEMA.items()}
SOURCE = Path(__file__).with_name("preferences.json")


class Invalid(ValueError):
    """Safe, locally constructed diagnostic. Never include upstream input."""


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise Invalid("duplicate configuration key")
    return result


def validate(data, schema=SCHEMA, *, drift=False):
    if type(data) is not dict or data.keys() != schema.keys():
        raise Invalid("unexpected application set")
    for app, fields in schema.items():
        if type(data[app]) is not dict or data[app].keys() != fields.keys():
            raise Invalid(f"{app}: unexpected preference keys")
        for field, rule in fields.items():
            value = data[app][field]
            if rule is bool:
                valid = type(value) is bool
            elif isinstance(rule, range):
                valid = type(value) is int and (drift or value in rule)
            else:
                valid = any(type(value) is type(option) and (drift or value == option) for option in rule)
            if not valid:
                raise Invalid(f"{app}.{field}: unsupported value")
    return data


def encode(data):
    return json.dumps({"version": 1, "apps": validate(data)}, sort_keys=True, indent=2) + "\n"


def decode(text):
    document = json.loads(text, object_pairs_hook=unique)
    if (type(document) is not dict or document.keys() != {"version", "apps"}
            or type(document["version"]) is not int or document["version"] != 1):
        raise Invalid("unknown media preference format")
    return validate(document["apps"])


def read(adapter, *, drift=False):
    try:
        return validate(adapter.capture(), adapter.SCHEMA, drift=drift)
    except Invalid:
        raise
    except Exception as exc:
        raise Invalid(f"{adapter.__name__}: capture failed ({type(exc).__name__})") from None


def reconcile(desired, restarted=False):
    """Return true if the release must restart file-backed services and retry."""
    validate(desired)
    for adapter in ADAPTERS:
        # A native value outside the export ranges still needs repair.
        current = read(adapter, drift=True)
        changed = {app: desired[app] for app in current if desired[app] != current[app]}
        if not changed:
            continue
        if adapter is file_settings and restarted:
            raise Invalid("file preferences did not persist after restart")
        print("Restoring preferences for", ", ".join(sorted(changed)), flush=True)
        adapter.apply(changed)
        if adapter is file_settings:
            return True
        if read(adapter) != {app: desired[app] for app in current}:
            raise Invalid(f"{adapter.__name__}: native readback did not match")
    print(f"Verified Git preferences for {len(SCHEMA)} apps")
    return False


def local(command, snapshot):
    # A second independent schema check on the controller precedes all output.
    live = encode(decode(snapshot))
    if command == "config-export":
        sys.stdout.write(live)
        return
    baseline = encode(decode(SOURCE.read_text()))
    if command == "config-diff":
        sys.stdout.writelines(difflib.unified_diff(
            baseline.splitlines(True), live.splitlines(True), "Git preferences", "T320"))
        if live != baseline:
            raise SystemExit(1)
        return
    if SOURCE.is_symlink() or subprocess.check_output(
        ["git", "status", "--porcelain", "--", SOURCE.name], cwd=SOURCE.parent
    ):
        raise Invalid("commit or preserve local preference edits before capture")
    if live == baseline:
        print("Git preferences match T320")
        return
    with tempfile.TemporaryDirectory(dir=SOURCE.parent) as folder:
        path = Path(folder) / SOURCE.name
        path.write_text(live)
        path.replace(SOURCE)
    print("Updated preferences.json. Review the diff before committing.")


def main(command):
    if command in ("config-export", "config-diff", "config-capture"):
        return local(command, sys.stdin.read())
    if command == "export":
        for name in ("jellyfin-admin", "audiobookshelf-admin", "kavita-admin", "seerr-owner"):
            if not (common.STATE / name).is_file():
                raise Invalid("missing service credential")
        data = {app: fields for module in ADAPTERS for app, fields in read(module).items()}
        sys.stdout.write(encode(data))
        return
    desired = decode(SOURCE.read_text())
    if command == "validate":
        return
    if command not in ("apply", "finish"):
        raise Invalid("unknown action")
    # The API adapters rely on isolated loopback authentication. Never attempt
    # those calls against another app in a shared tunnel namespace.
    services = json.loads(Path("compose.json").read_text())["services"]
    if any(services[app]["network_mode"] != "none" for app in SCHEMA):
        print("Skipping offline preferences in shared VPN mode", file=sys.stderr)
        return
    if reconcile(desired, restarted=command == "finish"):
        raise SystemExit(10)


if __name__ == "__main__":
    try:
        main(sys.argv[1])
    except Invalid as error:
        print(error, file=sys.stderr)
        raise SystemExit(2)
    except Exception as error:
        print("Media preferences failed:", type(error).__name__, file=sys.stderr)
        raise SystemExit(2)
