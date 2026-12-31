"""Collect only fixed, anonymous application gauges for Node Exporter."""

import http.client
import json
import math
import os
import re
import sys
import time
from contextlib import closing
from html.parser import HTMLParser
from pathlib import Path

MAX_BYTES = 65536
LINKS = {"depot", "necromunda", "aos", "munda"}
# These two loopback widget responses contain only null placeholders.
WIDGET = {
    "alerts_24h": "/v1/alerts?limit=500&since=24h&with_decisions=false&include_capi=false",
    "active_bans": "/v1/alerts?decision_type=ban&include_capi=false&has_active_decision=1&with_decisions=false",
}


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
        limit = 2**21 if path == "/metrics" else MAX_BYTES
        body = response.read(limit + 1)
        if len(body) > limit:
            raise ValueError
        if path == "/metrics":
            return crowdsec_totals(body.decode("utf-8"))
        if path == "/":
            parser = Launcher()
            parser.feed(body.decode("utf-8"))
            parser.close()
            return {"links": len(parser.links)}
        data = json.loads(body)
        if path in WIDGET.values():
            if not isinstance(data, list) or any(item is not None for item in data):
                raise ValueError
            return len(data)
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


def crowdsec_totals(body):
    # Collapse all dimensions locally. Source labels can contain file paths.
    allowed = {
        "cs_info",
        "cs_filesource_hits_total",
        "cs_journalctlsource_hits_total",
        "cs_parser_hits_ok_total",
        "cs_parser_hits_ko_total",
        "cs_bucket_overflowed_total",
        "cs_alerts",
        "cs_active_decisions",
    }
    totals = {}
    for line in body.splitlines():
        match = re.fullmatch(r"(cs_[a-z_]+)(?:\{.*\})?\s+(\S+)", line)
        if not match or match[1] not in allowed:
            continue
        name, raw = match.groups()
        value = float(raw)
        if not math.isfinite(value) or not 0 <= value < 2**63 or not value.is_integer():
            raise ValueError
        totals[name] = totals.get(name, 0) + int(value)
    # On a quiet engine the only recognized sample may be cs_info (0).
    # Keep version labels private and never infer zero from absent gauges.
    if not totals:
        return None
    totals.pop("cs_info", None)
    return totals


def metrics(ports):
    if "crowdsec" in ports:
        try:
            totals = fetch(ports["crowdsec"], "/metrics")
        except (OSError, ValueError, http.client.HTTPException):
            totals = None
        for name, value in (totals or {}).items():
            yield f"arbor_{name} {value}\n"
        yield f'arbor_appdata_success{{service="crowdsec"}} {int(totals is not None)}\n'

    if "crowdsec_widget" in ports:
        for name, path in WIDGET.items():
            try:
                count = fetch(ports["crowdsec_widget"], path)
            except (OSError, ValueError, RecursionError, http.client.HTTPException):
                continue
            yield f"arbor_cs_{name} {count}\n"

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
