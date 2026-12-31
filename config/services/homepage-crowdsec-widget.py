"""Keep local CrowdSec credentials and individual alerts out of Homepage."""

from contextlib import closing
from datetime import datetime, timedelta, timezone
import http.client
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import sys

import yaml


listen_port, api_address, version = sys.argv[1:]
credentials = Path(os.environ["CREDENTIALS_DIRECTORY"]) / "crowdsec.yaml"
paths = {
    "/v1/alerts?limit=500&since=24h&with_decisions=false&include_capi=false",
    "/v1/alerts?decision_type=ban&include_capi=false&has_active_decision=1&with_decisions=false",
}


def request(method, path, headers, body=None):
    with closing(http.client.HTTPConnection(api_address, timeout=4)) as conn:
        # LAPI requires client/version and records the version on the shared machine.
        headers["User-Agent"] = f"arbor-homepage/v{version}-linux"
        conn.request(method, path, body, headers)
        response = conn.getresponse()
        if response.status == 401:
            raise PermissionError
        if response.status != 200:
            raise ValueError
        return json.load(response)


def login():
    settings = yaml.safe_load(credentials.read_text())
    body = json.dumps({"machine_id": settings["login"], "password": settings["password"], "scenarios": []})
    return request("POST", "/v1/watchers/login", {"Content-Type": "application/json"}, body)["token"]


class Handler(BaseHTTPRequestHandler):
    def reply(self, data):
        payload = json.dumps(data).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_POST(self):
        if self.path != "/v1/watchers/login":
            self.send_error(404)
            return
        # Homepage expects a session even though this local counts endpoint is public.
        expire = datetime.now(timezone.utc) + timedelta(hours=1)
        self.reply({"token": "counts-only", "expire": expire.isoformat()})

    def do_GET(self):
        if self.path not in paths:
            self.send_error(404)
            return
        try:
            for attempt in range(2):
                if not self.server.token:
                    self.server.token = login()
                try:
                    alerts = request("GET", self.path, {"Authorization": f"Bearer {self.server.token}"})
                    break
                except PermissionError:
                    self.server.token = None
                    if attempt:
                        raise
            if alerts is not None and not isinstance(alerts, list):
                raise ValueError
        except (OSError, ValueError, KeyError, TypeError, http.client.HTTPException, yaml.YAMLError):
            self.send_error(503, "CrowdSec widget unavailable")
            return
        # The native widget reads only array lengths.
        self.reply([None] * len(alerts or []))

    def log_message(self, *_args):
        pass


server = HTTPServer(("127.0.0.1", int(listen_port)), Handler)
server.token = None
server.serve_forever()
