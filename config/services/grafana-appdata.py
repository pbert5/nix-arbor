"""Collect only fixed, anonymous application gauges for Node Exporter."""

import http.client
import json
import os
import sys
import time
from contextlib import closing
from html.parser import HTMLParser
from pathlib import Path

MAX_BYTES = 65536
LINKS = {"depot", "necromunda", "aos", "munda"}


class Launcher(HTMLParser):
    def __init__(self):
        super().__init__()
        self.links = set()

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == "a" and attrs.get("href") and attrs.get("id") in LINKS:
            self.links.add(attrs["id"])


def fetch(port, path):
    # Direct connection, no proxy, redirect handling, cookies or credentials.
    with closing(http.client.HTTPConnection("127.0.0.1", port, timeout=3)) as conn:
        conn.request("GET", path)
        response = conn.getresponse()
        unavailable = path == "/api/ready" and response.status == 503
        if response.status != 200 and not unavailable:
            raise ValueError
        body = response.read(MAX_BYTES + 1)
        if len(body) > MAX_BYTES:
            raise ValueError
        if path == "/":
            parser = Launcher()
            parser.feed(body.decode("utf-8"))
            parser.close()
            return {"links": len(parser.links)}
        data = json.loads(body)
        if not isinstance(data, dict) or (unavailable and data.get("ok") is not False):
            raise ValueError
        return data


# Each field maps to one or more accepted keys, in preference order.
ROUTES = {
    "romm": {
        "/api/stats": {
            "roms": ("ROMS",),
            "platforms": ("PLATFORMS",),
            "saves": ("SAVES",),
            "states": ("STATES",),
            "filesize_bytes": ("TOTAL_FILESIZE_BYTES", "FILESIZE"),
        },
    },
    "munda": {
        "/api/stats/gang-count": {"gangs": ("count",)},
        "/api/stats/campaign-count": {"campaigns": ("count",)},
    },
    "depot": {"/api/ready": {"ready": ("ok",)}},
    "launcher": {"/": {"links": ("links",)}},
}


def metrics(ports):
    for service, routes in ROUTES.items():
        if service not in ports:
            continue
        complete = True
        for path, fields in routes.items():
            try:
                data = fetch(ports[service], path)
            except (OSError, ValueError, RecursionError, http.client.HTTPException):
                complete = False
                continue
            for name, keys in fields.items():
                value = next((data[k] for k in keys if k in data), None)
                if service == "depot" and type(value) is bool:
                    value = int(value)
                elif (
                    service == "depot"
                    or type(value) is not int
                    or not 0 <= value < 2**63
                ):
                    complete = False
                    continue
                yield f"arbor_{service}_{name} {value}\n"
        yield f'arbor_appdata_success{{service="{service}"}} {int(complete)}\n'
    yield f"arbor_appdata_timestamp_seconds {int(time.time())}\n"


if __name__ == "__main__":
    ports = json.loads(Path(sys.argv[1]).read_text())
    directory = Path(os.environ["RUNTIME_DIRECTORY"])
    temporary = directory / ".appdata.tmp"
    temporary.write_text("".join(metrics(ports)), encoding="ascii")
    temporary.chmod(0o644)
    temporary.replace(directory / "appdata.prom")
