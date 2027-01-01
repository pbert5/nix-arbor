"""Exercise both generated NixOS configurations in the build sandbox."""
import http.client
import http.server
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import threading
import time
from urllib.parse import parse_qs, urlencode, urlsplit

fixtures = json.loads(Path(sys.argv[1]).read_text())
hosts = fixtures["hosts"]
snapshot = fixtures["snapshot"]
processes = []
romm = snapshot["services"]["romm"]
romm_stats = {"PLATFORMS": 3, "ROMS": 24, "SAVES": 7, "STATES": 2}
grafana = snapshot["services"]["grafana"]
uids = {"Host metrics": "arbor-hosts", "Service health": "arbor-http", "Security controls": "arbor-security",
        "Registry & coordination": "arbor-registry"}
pages = {"Registry": "/arbor/registry", "Coordination": "/arbor/coordination"}
dashboard_urls = {title: grafana["url"] + "/d/" + uid for title, uid in uids.items()}


def start(*args, **kwargs):
    proc = subprocess.Popen(args, **kwargs)
    processes.append(proc)
    return proc


def ready(proc, port):
    for _ in range(200):
        assert proc.poll() is None, proc.args
        try:
            with socket.create_connection(("127.0.0.1", port), timeout=0.1):
                return
        except OSError:
            time.sleep(0.05)
    raise AssertionError(proc.args)


def dns(port, name, *options):
    return subprocess.check_output(
        ["dig", "@127.0.0.1", "-p", str(port), "+time=2", "+tries=1",
         name + ".", "A", *options], text=True)


def check_dns():
    for i, (host, cfg) in enumerate(hosts.items()):
        port = 21100 + i
        core = cfg["core"]
        assert f'bind {cfg["ip"]}' in core and "forward" not in core
        path = Path(host + ".core")
        path.write_text(core.replace(cfg["ip"], "127.0.0.1")
                        .replace("100.64.0.0/10", "127.0.0.1/32")
                        .replace(":53 ", f":{port} "))
        proc = start("coredns", "-conf", str(path))
        ready(proc, port)
        for name, addresses in snapshot["records"].items():
            for transport in ["+tcp", "+notcp"]:
                answer = dns(port, name, transport, "+short")
                assert sorted(answer.split()) == sorted(addresses), (name, answer)
        zone = snapshot["zone"]
        assert "status: REFUSED" in dns(port, "example.org")
        assert "status: NXDOMAIN" in dns(port, "unknown." + zone)
        assert "status: REFUSED" in dns(port, zone, "-b", "127.0.0.2")
        assert str(snapshot["ttl"]) in dns(port, zone, "+noall", "+answer").split()
        # Only one authority is running at a time.
        proc.terminate()
        proc.wait(timeout=10)


def check_storage_map(storage, html):
    # Run the shipped Grafana expressions with a tiny pool and an outage.
    # Grafana's classic variable parser sends multiline query_result strings
    # to the series endpoint instead of executing instant queries.
    readings = {v["name"]: v for v in storage["templating"]["list"] if v["name"].startswith("map_")}
    assert len(readings) == 11
    series = [{"series": 'up{job="node",instance="r640-0"}', "values": "1 0"}]
    # The duplicate paths share a device and must consume only one rank.
    for device, path, used in (("small", "small", 5), ("large", "large", 45),
                               ("medium", "a&b", 20), ("medium", "a&b-alias", 20)):
        labels = f'job="node",instance="r640-0",device="mypool/{device}",mountpoint="/mypool/{path}",fstype="zfs"'
        for name, gb in (("size", 50), ("free", 50 - used), ("avail", 49 - used)):
            series.append({"series": f"node_filesystem_{name}_bytes{{{labels}}}", "values": str(gb * 10**9)})
    expected = {
        "map_r640_0_mypool1": "92;/mypool/large · 45 / 50 GB · 92%",
        "map_r640_0_mypool2": "42;Other mount · 20 / 50 GB · 42%",
        "map_r640_0_mypool3": "12;/mypool/small · 5 / 50 GB · 12%",
    }
    cases = []
    for name, var in readings.items():
        assert var["hide"] == var["refresh"] == 2 and var["skipUrlSync"]
        assert "${" + name + ":text}" in html and "width:${" + name + ":raw}%" in html
        query = var["query"]
        assert query.startswith("query_result(") and query.endswith(")") and "\n" not in query
        for time, display in (("0m", expected.get(name, "0;No reading")), ("1m", "0;No reading")):
            cases.append({"expr": "count by (display) (" + query[13:-1] + ")", "eval_time": time,
                          "exp_samples": [{"labels": '{display="' + display + '"}', "value": 1}]})
    Path("storage-map.yml").write_text(json.dumps({"tests": [{"interval": "1m", "input_series": series,
                                                             "promql_expr_test": cases}]}))
    subprocess.run(["promtool", "test", "rules", "storage-map.yml"], check=True)


def check_dashboards():
    provider = Path(fixtures["grafanaDashboards"])
    details = {}
    for path in provider.glob("*.json"):
        board = json.loads(path.read_text())
        for panel in board["panels"]:
            if panel["type"] == "state-timeline":
                # Grafana's default thresholds override mapped outage colors.
                defaults = panel["fieldConfig"]["defaults"]
                assert defaults.get("color", {}).get("mode") != "thresholds"
                assert defaults["mappings"][0]["options"]
        if not path.name.startswith("arbor-"):
            continue
        assert board["uid"] == path.stem and len(path.stem) <= 40
        assert board["title"] not in details
        details[board["title"]] = board
        cells = set()
        for panel in board["panels"]:
            g = panel["gridPos"]
            for x in range(g["x"], g["x"] + g["w"]):
                for y in range(g["y"], g["y"] + g["h"]):
                    assert 0 <= x < 24 and (x, y) not in cells, path
                    cells.add((x, y))
    storage = details["Disks & storage"]
    assert storage["uid"] == "arbor-disks" and "arbor" in storage["tags"]
    layout, = [panel for panel in storage["panels"] if panel["type"] == "text"]
    assert layout["options"]["mode"] == "html"
    check_storage_map(storage, layout["options"]["content"])
    for host in ("r640-0", "t320-0"):
        assert f'/d/arbor-disks/disks-storage?var-machine={host}&amp;var-drive=' in layout["options"]["content"]
    tiles, = [panel for panel in storage["panels"] if panel.get("repeat") == "machine"]
    for name in ("usedGB", "totalGB"):
        assert "{{" + name + "}}" in tiles["targets"][0]["legendFormat"]
        assert 'group_left(' + name + ')' in tiles["targets"][0]["expr"]
    treemap, = [link for link in storage["links"] if link["title"] == "Open treemap"]
    assert treemap["url"] == grafana["url"] + "/arbor/treemap" and treemap["targetBlank"]
    controls = {"arbor-ingress-guard", "auditd", "clamav-staging-scan", "clamav-update",
                "crowdsec", "fail2ban-sshd", "host-firewall", "lynis", "node-exporter-ingress-guard",
                "ssh-key-only", "tailscale", "vulnix"}
    services = set(snapshot["services"]) | {f"homepage-{host}" for host in snapshot["homepages"]}
    for kind, names in (("control", controls), ("service", services),
                        ("monitor", {"prometheus", "alertmanager", "blackbox"})):
        for name in names:
            label = {"control": "check", "service": "service", "monitor": "instance"}[kind]
            board, = [d for d in details.values() if d["uid"].startswith(f"arbor-{kind}-")
                      and f'{label}="{name}"' in d["panels"][0]["targets"][0]["expr"]]
            assert board["tags"] == ["arbor-control" if kind == "control" else "arbor-service"]
            expressions = [t["expr"] for p in board["panels"] for t in p.get("targets", [])]
            assert len(expressions) >= 5
            assert any(p["type"] == "state-timeline" for p in board["panels"])
    for filename in ("hosts.json", "services.json", "security.json", "registry.json"):
        dashboard = json.loads((provider / filename).read_text())
        assert dashboard["uid"] == uids[dashboard["title"]]
        links = {link["url"]: link["keepTime"] for link in dashboard["links"]}
        expected = {page["url"]: False for page in snapshot["homepages"].values()}
        if filename == "registry.json":
            expected.update({grafana["url"] + path: False for path in pages.values()})
            assert all(link["targetBlank"] for link in dashboard["links"] if "/arbor/" in link["url"])
            expressions = [t["expr"] for p in dashboard["panels"] for t in p["targets"]]
            assert all("arbor_registry_sample_seconds" in expr for expr in expressions)
            for key in ("parents", "peers", "connections", "sync_state", "quarantined", "accepted"):
                assert any("arbor_registry_" + key in expr for expr in expressions)
        assert links == ({url: True for title, url in dashboard_urls.items() if title != dashboard["title"]}
                         | expected)
        if filename == "security.json":
            for scanner in ("lynis", "vulnix"):
                panel, = [p for p in dashboard["panels"]
                          if p.get("targets") and f'check="{scanner}"' in p["targets"][0]["expr"]]
                target, = panel["targets"]
                assert panel["type"] == "stat" and target["instant"] and not target["range"]
                assert "arbor_audit_findings" in target["expr"]
                assert "arbor_security_check_state == 1" in target["expr"]
        if filename == "services.json":
            assert dashboard["panels"][0]["links"] == [
                {"title": service["homepage"]["name"], "url": service["url"]}
                for name, service in snapshot["services"].items()
                if name != "grafana" and service["homepage"]["enable"]
            ]


class GrafanaViewerFixture(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path)
        if self.headers.get("Authorization") != "Bearer fixture-viewer":
            self.send_error(401)
            return
        if path.path == "/api/search":
            assert parse_qs(path.query) == {"type": ["dash-db"], "dashboardUIDs": sorted(uids.values())}
            payload = [{"uid": uid} for uid in [*uids.values(), "unrelated"]]
        elif path.path == "/api/datasources/uid/arbor-prometheus":
            assert not path.query
            payload = {"uid": "arbor-prometheus", "url": "http://secret-backend:9090"}
        else:
            self.send_error(403)
            return
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(json.dumps(payload).encode())


def start_widget():
    fixture = http.server.ThreadingHTTPServer(("127.0.0.1", 0), GrafanaViewerFixture)
    threading.Thread(target=fixture.serve_forever, daemon=True).start()
    credentials = Path("widget-credentials").resolve()
    credentials.mkdir()
    port = 21700
    adapter = start(sys.executable, sys.argv[2], str(port), str(fixture.server_port), *uids.values(),
                    env=dict(os.environ, CREDENTIALS_DIRECTORY=str(credentials)))
    ready(adapter, port)
    assert get(port, "localhost", "/api/admin/stats")[0] == 503
    token = credentials / "grafana-token"
    token.write_text("revoked-token\n")
    assert get(port, "localhost", "/api/admin/stats")[0] == 503
    token.write_text("fixture-viewer\n")
    assert get(port, "localhost", "/api/admin/stats?unexpected")[0] == 404
    assert get(port, "localhost", "/api/datasources/uid/arbor-prometheus")[0] == 404
    status, data = get(port, "localhost", "/api/admin/stats")
    assert status == 200 and json.loads(data) == {"dashboards": len(uids), "datasources": 1}
    return port, token


class CrowdSecFixture(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        assert self.headers["User-Agent"] == "arbor-homepage/v1.8.2-linux"
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path != "/v1/watchers/login" or body != {
            "machine_id": "local", "password": "fixture-secret", "scenarios": []
        }:
            self.send_error(401)
            return
        self.send_response(200)
        self.end_headers()
        self.wfile.write(b'{"token":"private-token"}')

    def do_GET(self):
        assert self.headers["Authorization"] == "Bearer private-token"
        url = urlsplit(self.path)
        query = parse_qs(url.query)
        assert url.path == "/v1/alerts" and query["include_capi"] == ["false"]
        if "since" in query:
            assert query["since"] == ["24h"]
            count = 3
        else:
            assert query["decision_type"] == ["ban"] and query["has_active_decision"] == ["1"]
            count = 1
        self.send_response(200)
        self.end_headers()
        self.wfile.write(json.dumps([{"source": "private-address"}] * count).encode())


def start_crowdsec():
    fixture = http.server.ThreadingHTTPServer(("127.0.0.1", 0), CrowdSecFixture)
    threading.Thread(target=fixture.serve_forever, daemon=True).start()
    credentials = Path("widget-credentials").resolve()
    path = credentials / "crowdsec.yaml"
    path.write_text("login: local\npassword: invalid\n")
    port = snapshot["infrastructure"]["homepageCrowdsecWidget"]
    adapter = start(sys.executable, sys.argv[3], str(port), f"127.0.0.1:{fixture.server_port}", "1.8.2",
                    env=dict(os.environ, CREDENTIALS_DIRECTORY=str(credentials)))
    ready(adapter, port)
    assert get(port, "localhost", "/v1/alerts")[0] == 404
    alerts = "/v1/alerts?limit=500&since=24h&with_decisions=false&include_capi=false"
    assert get(port, "localhost", alerts)[0] == 503
    path.write_text("login: local\npassword: fixture-secret\n")


upload_started = threading.Event()
download_started = threading.Event()
chunk = b"x" * 65536


class Fixture(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_POST(self):
        assert self.rfile.read(len(chunk)) == chunk
        upload_started.set()
        assert self.rfile.read(31 * len(chunk)) == chunk * 31
        self.send_response(200)
        self.send_header("Content-Length", str(32 * len(chunk)))
        self.end_headers()
        self.wfile.write(chunk)
        assert download_started.wait(5)
        self.wfile.write(chunk * 31)

    def do_GET(self):
        if self.server.name == "grafana" and self.path in (
                "/api/dashboards/uid/arbor-registry", "/api/dashboards/uid/arbor-disks"):
            assert "Authorization" not in self.headers
            cookie = self.headers.get("Cookie")
            self.send_response({"session=viewer": 200, "session=denied": 403}.get(cookie, 401))
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        if self.headers.get("Upgrade") == "websocket":
            assert self.headers["Connection"].lower() == "upgrade"
            self.send_response(101)
            self.send_header("Connection", "Upgrade")
            self.send_header("Upgrade", "websocket")
            self.end_headers()
            self.close_connection = True
            return
        if self.server.name == "romm" and self.path == "/api/stats":
            data = json.dumps(romm_stats).encode()
        else:
            data = json.dumps([self.server.name, self.path, dict(self.headers)]).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def get(port, host, path="/", source="127.0.0.1", **headers):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10, source_address=(source, 0))
    conn.request("GET", path, headers={"Host": host, **headers})
    response = conn.getresponse()
    data = response.read()
    conn.close()
    return response.status, data


def stream(port, host):
    # Neither end sends the remaining bytes before its peer reads a chunk.
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    conn.putrequest("POST", "/stream", skip_host=True)
    conn.putheader("Host", host)
    conn.putheader("Content-Length", str(32 * len(chunk)))
    conn.endheaders()
    conn.send(chunk)
    assert upload_started.wait(5)
    conn.send(chunk * 31)
    response = conn.getresponse()
    assert response.status == 200 and response.read(len(chunk)) == chunk
    download_started.set()
    assert response.read() == chunk * 31
    conn.close()


def check_http():
    widget_port, widget_token = start_widget()
    start_crowdsec()
    backends = {}
    for name, service in snapshot["services"].items():
        if service["proxy"]["enable"]:
            server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Fixture)
            server.name = name
            threading.Thread(target=server.serve_forever, daemon=True).start()
            backends[service["upstreamUrl"]] = f"http://127.0.0.1:{server.server_port}"
    for i, (host, cfg) in enumerate(hosts.items()):
        ip = cfg["ip"]
        port = 21200 + i
        home_port = 21300 + i
        dashboard = Path(host).resolve()
        dashboard.mkdir()
        if host in snapshot["homepages"]:
            for name, source in cfg["dashboard"].items():
                (dashboard / name).write_bytes(Path(source).read_bytes())
            yaml = (dashboard / "services.yaml").read_text()
            widget_upstream = f"127.0.0.1:{snapshot['infrastructure']['homepageGrafanaWidget']}"
            yaml = yaml.replace(widget_upstream, f"127.0.0.1:{widget_port}")
            for service in snapshot["services"].values():
                if service["homepage"]["enable"]:
                    assert service["url"] in yaml and service["healthUrl"] in yaml
                    if service["direct"]:
                        assert service["directUrl"] in yaml
            yaml = yaml.replace("url: " + romm["directUrl"], "url: " + backends[romm["upstreamUrl"]])
            (dashboard / "services.yaml").write_text(yaml)
            home = start("homepage", env=dict(os.environ, HOMEPAGE_CONFIG_DIR=str(dashboard),
                         NIXPKGS_HOMEPAGE_CACHE_DIR=str(dashboard / "cache"),
                         HOMEPAGE_ALLOWED_HOSTS=cfg["allowedHosts"], HOSTNAME="127.0.0.1",
                         PORT=str(home_port), LOG_TARGETS="stdout"))
            ready(home, home_port)
        else:
            assert not cfg["dashboard"]
        conf = Path(cfg["nginx"]).read_text()
        listeners = [line.strip() for line in conf.splitlines() if line.strip().startswith("listen ")]
        assert listeners and all(line.startswith(f"listen {ip}:80") for line in listeners)
        conf = (conf.replace(f"listen {ip}:80", f"listen 127.0.0.1:{port}")
                .replace("100.64.0.0/10", "127.0.0.1/32")
                .replace("worker_processes auto;", "worker_processes 1;")
                .replace("/run/nginx/nginx.pid", str(dashboard / "nginx.pid"))
                .replace("http {", "http {\n    access_log off;")
                .replace("127.0.0.1:3080", f"127.0.0.1:{home_port}"))
        for url, local in backends.items():
            conf = conf.replace(url, local)
        assert "/arbor-grafana-widget" not in conf
        path = dashboard / "nginx.conf"
        path.write_text(conf)
        proc = start("nginx", "-e", "stderr", "-c", str(path))
        ready(proc, port)
        assert get(port, "unknown.invalid")[0] == 404
        if host in snapshot["homepages"]:
            assert get(port, ip, source="127.0.0.2")[0] == 403
            for alias in cfg["allowedHosts"].split(","):
                status, data = get(port, alias)
                assert status == 200 and b"html" in data, (alias, status, data[:200])
            home_fqdn = snapshot["homepages"][host]["fqdn"]
            status, data = get(port, home_fqdn, "/api/services")
            assert status == 200
            groups = {group["name"]: group["services"] for group in json.loads(data)}
            assert {card["name"]: card["href"] for card in groups["Observability"]} == dashboard_urls
            assert {card["name"]: card["href"] for card in groups["Nix Arbor"]} == {
                name: grafana["url"] + path for name, path in pages.items()
            }
            assert {card["name"]: card["href"] for card in groups["IP fallbacks"]} == {
                service["homepage"]["name"]: service["directUrl"] for service in snapshot["services"].values()
                if service["homepage"]["enable"] and service["direct"] and service["url"] != service["directUrl"]
            }
            security, = groups["Security"]
            assert security["name"] == "CrowdSec" and security["description"] == host
            widget, = security["widgets"]
            assert widget["type"] == "crowdsec" and widget["fields"] == ["alerts", "bans"]
            assert not {"url", "username", "password"}.intersection(widget)
            for endpoint, count in [("alerts", 3), ("bans", 1)]:
                query = urlencode({"group": "Security", "service": "CrowdSec", "endpoint": endpoint, "index": 0})
                status, data = get(port, home_fqdn, "/api/services/proxy?" + query)
                assert status == 200 and json.loads(data) == [None] * count, (status, data)
            card = next(card for card in groups["Gaming"] if card["name"] == "RomM")
            assert card["href"] == romm["url"]
            widget, = card["widgets"]
            assert widget["type"] == "romm" and widget["fields"] == ["platforms", "totalRoms", "saves", "states"]
            query = urlencode({"group": "Gaming", "service": "RomM", "endpoint": "statistics", "index": 0})
            status, data = get(port, home_fqdn, "/api/services/proxy?" + query)
            assert status == 200 and json.loads(data) == romm_stats, (status, data)
            card = next(card for card in groups["Services"] if card["name"] == "Grafana")
            assert card["href"] == grafana["url"] and card["siteMonitor"] == grafana["healthUrl"]
            widget, = card["widgets"]
            assert widget["type"] == "grafana" and widget["version"] == 2 and widget["alerts"] == "stats"
            assert widget["fields"] == ["dashboards", "datasources"] and widget["hide_errors"]
            assert not {"url", "headers", "username", "password"}.intersection(widget)
            query = urlencode({"group": "Services", "service": "Grafana", "endpoint": "stats", "index": 0})
            status, data = get(port, home_fqdn, "/api/services/proxy?" + query)
            assert status == 200 and json.loads(data) == {"dashboards": len(uids), "datasources": 1}, (status, data)
            widget_token.unlink()
            status, data = get(port, home_fqdn, "/api/services/proxy?" + query)
            assert status == 503 and b"fixture-viewer" not in data and b"secret-backend" not in data
            assert get(port, home_fqdn)[0] == 200
            status, data = get(port, home_fqdn, "/api/services")
            assert status == 200 and grafana["healthUrl"].encode() in data
            widget_token.write_text("fixture-viewer\n")
            if host == grafana["host"]:
                fqdn = grafana["fqdn"]
                assert get(port, fqdn, "/arbor/access", Cookie="session=viewer")[0] == 404
                assert get(port, fqdn, "/arbor/treemap-access", Cookie="session=viewer")[0] == 404
                for page in [*pages.values(), "/arbor/treemap"]:
                    uid, js = ("arbor-disks", "treemap.js") if page == "/arbor/treemap" else ("arbor-registry", "status.js")
                    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
                    conn.request("GET", page, headers={"Host": fqdn, "Authorization": "spoof"})
                    login = conn.getresponse()
                    assert login.status == 302
                    assert login.getheader("Location").endswith("/login?redirectTo=/d/" + uid)
                    conn.close()
                    assert get(port, fqdn, page, Cookie="session=denied")[0] == 403
                    assert get(port, fqdn, page, "127.0.0.2", Cookie="session=viewer")[0] == 403
                    status, data = get(port, fqdn, page, Cookie="session=viewer")
                    assert status == 200 and f"/d/{uid}".encode() in data and f"/arbor/{js}".encode() in data
                    assert get(port, fqdn, "/arbor/" + js)[0] == 401
                    status, script = get(port, fqdn, "/arbor/" + js, Cookie="session=viewer")
                    assert status == 200 and b"/api/datasources/proxy/uid/arbor-prometheus/" in script
        else:
            assert get(port, snapshot["zone"])[0] == 404
        for name, service in snapshot["services"].items():
            if not service["proxy"]["enable"]:
                continue
            fqdn = service["fqdn"]
            origin = "http://" + fqdn
            status, data = get(port, fqdn, "/test?q=1", Origin=origin,
                               **{"X-Forwarded-For": "spoof", "Forwarded": "spoof"})
            if service["host"] != host:
                assert status == 404
                continue
            assert status == 200, (name, status, data[:200])
            backend, path, headers = json.loads(data)
            assert (backend, path) == (name, "/test?q=1")
            assert headers["Host"] == fqdn and headers["Origin"] == origin
            assert headers["X-Forwarded-For"] == "127.0.0.1" and "Forwarded" not in headers
            assert headers["X-Forwarded-Proto"] == "http"
            assert get(port, fqdn, source="127.0.0.2")[0] == 403
            if name == "romm":
                stream(port, fqdn)
            if service["proxy"]["websockets"]:
                assert get(port, fqdn, Connection="Upgrade", Upgrade="websocket")[0] == 101


try:
    check_dashboards()
    check_dns()
    check_http()
finally:
    for process in processes:
        if process.poll() is None:
            process.terminate()
            process.wait(timeout=10)
