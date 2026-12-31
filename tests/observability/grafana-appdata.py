"""Exercise the collector against synthetic loopback responses only."""

import json
import os
import subprocess
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory
from threading import Thread

collector = Path(__file__).resolve().parents[2] / "config/services/grafana-appdata.py"
requests = []
responses = {
    "/metrics": (
        200,
        'cs_alerts{path="secret"} 3\ncs_alerts{source="other"} 4\ncs_private 9\n',
    ),
    "/api/stats": (
        200,
        '{"ROMS":2,"PLATFORMS":1,"SAVES":0,"STATES":3,"FILESIZE":50,"TOTAL_FILESIZE_BYTES":60}',
    ),
    "/api/stats/gang-count": (200, '{"count":4}'),
    "/api/stats/campaign-count": (200, '{"count":5}'),
    "/api/ready": (200, '{"ok":true}'),
    "/": (
        200,
        "".join(
            f'<a id="{key}" href="/">x</a>'
            for key in ("depot", "aos", "munda", "necromunda", "aos", "secret")
        ),
    ),
}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        requests.append(self.path)
        assert not self.headers.get("Authorization") and not self.headers.get("Cookie")
        status, body = responses[self.path]
        self.send_response(status)
        if status == 302:
            self.send_header("Location", "/private")
        self.end_headers()
        self.wfile.write(body.encode())

    def log_message(self, *_):
        pass


def sample():
    requests.clear()
    subprocess.run(
        [sys.executable, "-I", collector, ports],
        env=dict(os.environ, RUNTIME_DIRECTORY=directory),
        check=True,
        timeout=10,
    )
    assert sorted(requests) == sorted(responses)
    data = (Path(directory) / "appdata.prom").read_text()
    assert "secret" not in data
    return {
        name: int(value) for name, value in (line.split() for line in data.splitlines())
    }


with HTTPServer(("127.0.0.1", 0), Handler) as server, TemporaryDirectory() as directory:
    Thread(target=server.serve_forever, daemon=True).start()
    ports = Path(directory) / "ports.json"
    services = ["crowdsec", "depot", "romm", "munda", "launcher"]
    ports.write_text(json.dumps(dict.fromkeys(services, server.server_port)))
    values = sample()
    assert values.pop("arbor_appdata_timestamp_seconds") > 0
    for service in services:
        assert values.pop(f'arbor_appdata_success{{service="{service}"}}') == 1
    assert values == {
        "arbor_cs_alerts": 7,
        "arbor_romm_roms": 2,
        "arbor_romm_platforms": 1,
        "arbor_romm_saves": 0,
        "arbor_romm_states": 3,
        "arbor_romm_filesize_bytes": 60,
        "arbor_munda_gangs": 4,
        "arbor_munda_campaigns": 5,
        "arbor_depot_ready": 1,
        "arbor_launcher_links": 4,
    }
    responses["/api/stats"] = (
        200,
        '{"ROMS":true,"SAVES":-1,"STATES":"secret","FILESIZE":12}',
    )
    responses["/api/stats/gang-count"] = (200, '{"count":null}')
    responses["/api/ready"] = (503, '{"ok":false}')
    responses["/"] = (302, "secret")
    values = sample()
    assert values["arbor_depot_ready"] == 0
    assert values["arbor_romm_filesize_bytes"] == 12
    assert values["arbor_munda_campaigns"] == 5
    assert "arbor_munda_gangs" not in values and "arbor_launcher_links" not in values
    for service in ("romm", "munda", "launcher"):
        assert values[f'arbor_appdata_success{{service="{service}"}}'] == 0
    responses["/metrics"] = (200, "cs_alerts NaN")
    responses["/api/stats"] = (200, '{"ROMS":2}' + " " * 65536)
    responses["/api/ready"] = (200, '{"ok":1}')
    responses["/api/stats/campaign-count"] = (200, "not JSON")
    assert all(name.startswith("arbor_appdata_") for name in sample())
    server.shutdown()
