"""Serve the two Arbor inventory counts expected by Homepage's Grafana widget."""

from contextlib import closing
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import re
import sys
from urllib.parse import urlencode


LISTEN_PORT, GRAFANA_PORT = map(int, sys.argv[1:3])
DASHBOARD_UIDS = set(sys.argv[3:])
DATASOURCE_UID = "arbor-prometheus"
STATS_PATH = "/api/admin/stats"
MAX_BYTES = 65536


def grafana(path, token, allow_missing=False):
    # Fixed loopback destination. http.client does not follow redirects.
    with closing(http.client.HTTPConnection("127.0.0.1", GRAFANA_PORT, timeout=3)) as conn:
        conn.request("GET", path, headers={"Authorization": f"Bearer {token}"})
        response = conn.getresponse()
        if allow_missing and response.status == 404:
            return None
        if response.status != 200:
            raise ValueError("Grafana request failed")
        body = response.read(MAX_BYTES + 1)
        if len(body) > MAX_BYTES:
            raise ValueError("Grafana response exceeded size limit")
        data = json.loads(body)
        if data is None:
            raise ValueError("Empty Grafana response")
        return data


def counts():
    token_file = Path(os.environ["CREDENTIALS_DIRECTORY"]) / "grafana-token"
    token = token_file.read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[A-Za-z0-9_-]+", token):
        raise ValueError("Invalid Grafana token")
    query = urlencode({"type": "dash-db", "dashboardUIDs": sorted(DASHBOARD_UIDS)}, doseq=True)
    dashboards = grafana(f"/api/search?{query}", token)
    datasource = grafana(f"/api/datasources/uid/{DATASOURCE_UID}", token, allow_missing=True)
    if not isinstance(dashboards, list) or not all(
        isinstance(item, dict) and isinstance(item.get("uid"), str) for item in dashboards
    ):
        raise ValueError("Invalid Grafana dashboard list")
    if datasource is not None and (
        not isinstance(datasource, dict) or datasource.get("uid") != DATASOURCE_UID
    ):
        raise ValueError("Invalid Grafana data source")
    return {
        "dashboards": len(DASHBOARD_UIDS.intersection(item["uid"] for item in dashboards)),
        "datasources": int(datasource is not None),
    }


class WidgetHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != STATS_PATH:
            self.send_error(404)
            return
        try:
            data = json.dumps(counts()).encode("utf-8")
        except (OSError, ValueError, http.client.HTTPException):
            self.send_error(503, "Grafana widget unavailable")
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *_args):
        # Keep request paths and upstream error messages out of the journal.
        return


HTTPServer(("127.0.0.1", LISTEN_PORT), WidgetHandler).serve_forever()
