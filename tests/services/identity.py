"""Run the rendered HTTPS ingress against disposable outpost and app fixtures."""
import base64
import http.client
import http.server
import json
import os
from pathlib import Path
import socket
import socketserver
import ssl
import subprocess
import sys
import threading
import time
from urllib.parse import quote, urlsplit

hosts = json.loads(Path(sys.argv[1]).read_text())
root = Path.cwd()
staged = "homepage-only" in sys.argv
web = "web" in sys.argv
media = hosts["t320-0"].get("media", {})
media_groups = {group: "arbor-" + group for group in set(media.values())}
hydrus_users = {
    "owner": ("ash", "arbor-homepage|arbor-hydrus"),
    "builtin": ("akadmin", "authentik Admins|arbor-homepage|arbor-hydrus"),
    "renamed": ("other", "arbor-homepage|arbor-hydrus"),
    "reused": ("ash", "arbor-homepage|arbor-hydrus-extra|arbor-administrators"),
}
calls = []
recovery_requests = []
canary = "fixture-secret-never-log"
errors = root / "nginx-errors.log"
tape_uuid = "ba8a5550-3f23-4fe9-b071-344d745fa80a"


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.server is auth and self.path.startswith((
                "/if/flow/arbor-recovery", "/api/v3/flows/executor/arbor-recovery",
                "/recovery/use-token/", "/unrelated-log-control")):
            recovery_requests.append((self.command, self.path))
            if self.headers["Cookie"] == "disconnect":
                self.close_connection = True
                return
            path, _, query = self.path.partition("?")
            self.send_response(200 if path.endswith("/") else 301)
            if not path.endswith("/"):
                self.send_header("Location", path + "/?" + query)
            self.send_header("Referrer-Policy", "unsafe-url")
            self.send_header("Cache-Control", "public")
        elif self.server is auth:
            assert self.path == "/outpost.goauthentik.io/auth/nginx", self.path
            assert not self.headers.get("X-Arbor-Window")
            assert "auth=" not in self.headers["X-Original-URL"]
            assert self.headers["X-Original-URL"].startswith("https://" + self.headers["Host"] + "/")
            self.send_response({**dict.fromkeys(hydrus_users, 200), **dict.fromkeys(media_groups, 200), "all-apps": 200, "annex": 200, "admin": 200, "games": 200, "missing": 200, "yes": 200, "viewer": 200, "storage": 200, "denied": 200, "no": 403, "error": 500}.get(self.headers["Cookie"], 401))
            self.send_header("X-Authentik-Uid", "verified")
            if self.headers["Cookie"] != "missing":
                user = "ash" if "/registry-admin/" in self.headers["X-Original-URL"] else hydrus_users.get(self.headers["Cookie"], ("verified-user",))[0]
                self.send_header("X-Authentik-Username", user)
                token = base64.urlsafe_b64encode(json.dumps(dict(sub="1"*64, sid="2"*64)).encode()).decode()
                self.send_header("X-Authentik-Jwt", "test." + token + ".fixture")
            self.send_header("X-Authentik-Groups", {
                **media_groups, **{role: groups for role, (_, groups) in hydrus_users.items()},
                "all-apps": "|".join(["arbor-homepage", "authentik Admins", "arbor-grafana", "arbor-annex",
                                      "arbor-romm", "arbor-warhammer", "arbor-homelable", *media_groups.values()]),
                "annex": "arbor-homepage|arbor-annex",
                "admin": "arbor-homepage|authentik Admins",
                "games": "arbor-warhammer|arbor-homepage|arbor-romm",
                "viewer": "arbor-homepage|arbor-grafana",
                "storage": "arbor-grafana",
                "missing": "arbor-grafana|arbor-annex|authentik Admins",
            }.get(self.headers["Cookie"], "arbor-homepage|arbor-administrators|arbor-annex-extra|arbor-grafana-extra|xauthentik Admins|arbor-whisparr-extra"))
        elif getattr(self.server, "media_broker", False):
            assert self.headers["X-Arbor-Uid"] == "verified", self.headers["X-Arbor-Uid"]
            assert self.headers["X-Arbor-Username"] == "verified-user"
            assert not self.headers.get("Cookie")
            app = self.headers["X-Arbor-App"]
            assert "arbor-" + media[app] in self.headers["X-Arbor-Groups"].split("|")
            self.send_response(200)
            if app in ("recyclarr", "tautulli", "seerr"):
                assert self.headers["X-Arbor-Session"] == "internal"
                self.send_header("X-Arbor-Backend-Cookie", "native=" + app)
            else:
                assert self.headers["X-Arbor-Session"] in ("1", "check", "refresh")
                self.send_header("X-Fixture-App", app)
        elif self.path.startswith("/desktop/"):
            calls.append(self.headers)
            self.send_response(200)
        elif self.path.startswith("/api/profiles/") and self.command == "POST":
            # Warhammer derives the API scheme from the listener, even if
            # the outer gateway sets X-Forwarded-Proto on both ports.
            scheme = "https" if self.server is depot_https else "http"
            expected = scheme + "://" + self.headers["Host"]
            self.send_response(200 if self.headers["Origin"] == expected else 403)
        elif self.path == "/api/dashboards/uid/arbor-disks":
            self.send_response({"storage": 200, "viewer": 403}.get(self.headers["Cookie"], 401))
        elif self.path == "/api/dashboards/uid/arbor-registry":
            # Homepage's outpost cookie alone must never grant dashboard access.
            self.send_response({"viewer": 200, "denied": 403}.get(self.headers["Cookie"], 401))
        else:
            calls.append(self.headers)
            self.send_response(200)
            if self.headers["Host"] in ("arbor.home.arpa", "r640-0.arbor.home.arpa"):
                self.send_header("X-Arbor-User", "untrusted")
                self.send_header("X-Arbor-Admin", "untrusted")
                self.send_header("X-Arbor-Hydrus", "untrusted")
        self.end_headers()


    do_HEAD = do_GET
    do_POST = do_GET

    def log_message(self, *args):
        pass  # The synthetic Authentik fixture receives the raw query by design.


def backend():
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


auth, app, depot_https = backend(), backend(), backend()
processes = []
context = ssl.create_default_context(cafile="pki/ca.pem")
Path("depot.conf").write_text('proxy_set_header X-Arbor-Proxy-Key "fixture";\n')


def request(port, name, path, cookie, expected, method="GET", origin=None, contains=None, accept="*/*",
            authority=None):
    host = name + ".arbor.home.arpa" if name else "arbor.home.arpa"
    authority = authority or host
    with socket.create_connection(("127.0.0.1", port), timeout=5) as raw:
        conn = http.client.HTTPSConnection(host, context=context)
        conn.sock = context.wrap_socket(raw, server_hostname=host)
        conn.request(method, path, headers={"Host": authority, "Accept": accept, "Cookie": cookie,
                                          "X-MCP-Service-Key": "forged", "X-Api-Key": "fixture", "X-Api-User": "3",
                                          "X-Arbor-Session": "1", "X-Arbor-Uid": "forged",
                                          "X-Arbor-Username": "forged", "X-Arbor-Groups": "forged", "X-Arbor-Subject": "forged",
                                          "X-Desktop-Uid": "forged", "X-Desktop-Grant": "1", "X-Desktop-Admin": "1",
                                          **({"Origin": origin} if origin else {}),
                                          **({"Upgrade": "websocket"} if path.endswith("/websockify") else {}),
                                          "X-Authentik-Username": "ash", "X-Arbor-Admin": "forged",
                                          "X-Authentik-Groups": "arbor-annex|arbor-grafana|authentik Admins|arbor-whisparr|arbor-hydrus", "X-Arbor-Proxy-Key": "forged"})
        response = conn.getresponse()
        assert response.status == expected, (port, host, urlsplit(path).path, response.status)
        if name in ("", "r640-0") and expected == 200 and cookie != "missing" and not path.startswith(("/api/arbor/", "/annex/", "/desktop/", "/hydrus/", "/hydrui/")):
            assert response.headers.get_all("X-Arbor-User") == [hydrus_users.get(cookie, ("verified-user",))[0]]
            assert "no-store" in response.headers["Cache-Control"]
        else:
            assert "X-Arbor-User" not in response.headers
        if path.startswith("/annex/") and expected == 200:
            assert "no-store" in response.headers["Cache-Control"]
            assert response.headers["Referrer-Policy"] == "no-referrer"
            if contains:
                assert contains in response.read(), urlsplit(path).path
        if expected == 308:
            assert response.headers["Location"] == "https://arbor.home.arpa" + path
        elif name == "auth" and path.startswith("/trust/") and expected == 200:
            assert b"Trust Arbor on this device" in response.read()
        elif expected == 302 and name == "grafana" and path.startswith("/arbor/"):
            uid = "arbor-disks" if path == "/arbor/treemap" else "arbor-registry"
            assert response.headers["Location"].endswith("/login?redirectTo=/d/" + uid)
        elif expected == 302 and name == "plex" and cookie == "media":
            assert response.headers["Location"] == "https://plex.arbor.home.arpa/web/index.html"
        elif expected == 302:
            assert response.headers["Location"].startswith(f"https://{authority}/outpost.goauthentik.io/start?")
        conn.close()
        return response.headers


def start_annex(name, cfg):
    home = root / name
    home.mkdir()
    repo = home / "archive"
    env = dict(os.environ, PATH=cfg["annex"] + ":" + os.environ["PATH"], HOME=str(home),
               GIT_AUTHOR_NAME="test", GIT_AUTHOR_EMAIL="test@example.org",
               GIT_COMMITTER_NAME="test", GIT_COMMITTER_EMAIL="test@example.org")
    uuid = cfg["repos"][name].get("uuid", "new")
    if uuid != "new":
        def git(*args):
            return subprocess.check_output(["git", "-C", repo, *args], env=env)
        repo.mkdir()
        git("init", "-q")
        git("annex", "init", name)
        git("config", "annex.uuid", uuid)
        # Force opposite preferences on synthetic content. Both automatic
        # operations should disappear without rewriting the saved rule.
        (repo / "present").write_text("present")
        (repo / "missing").write_text("missing")
        git("annex", "add", "present", "missing")
        git("commit", "-qm", "fixture")
        git("annex", "drop", "--force", "missing")
        git("annex", "wanted", ".", "include=missing")
        get = ("annex", "find", "--want-get", "--not", "--in", ".")
        drop = ("annex", "find", "--want-drop", "--in", ".")
        assert git(*get).strip() == b"missing" and git(*drop).strip() == b"present"
        env["ARBOR_ANNEX_PRESENT"] = uuid
        assert not git(*get) and not git(*drop)
        assert git("annex", "wanted", ".").strip() == b"include=missing"
        if name == "big":
            # An explicit Sync Now should service a new peer's request while
            # leaving the automatic startup scan and work tree watcher off.
            peer = home / "peer"
            git("clone", "-q", repo, peer)
            git("-C", peer, "annex", "init", "peer")
            git("remote", "add", "peer", peer)
            git("annex", "sync", "--no-content", "peer")
            git("annex", "wanted", "peer", "include=present")
            assert not (peer / "present").exists()
        git("config", "remote.test-tape.annex-uuid", tape_uuid)
        git("config", "remote.test-tape.annex-externaltype", "ltfs")
        git("config", "remote.test-tape.annex-ignore", "true")
        git("config", "remote.test-tape.annex-sync", "false")
        (repo / "untracked").write_text("untouched")
    path = str(home / "app.sock")
    with socket.socket(socket.AF_UNIX) as listener:
        listener.bind(path)
        listener.listen()
        listener.setblocking(False)
        fd = listener.fileno()
        processes.append(subprocess.Popen(
            ["bash", "-c", f'exec 3<&{fd}; export LISTEN_PID=$$ LISTEN_FDS=1; exec bash "$@"',
             "webapp", cfg["start"], name, repo, uuid], pass_fds=[fd], env=env))
    return path


def test_annex(port, host, cfg):
    for route in ["/annex/", "/annex/source.tar.gz"]:
        for cookie, status in [("", 302), ("yes", 403), ("no", 403), ("missing", 403),
                               ("admin", 403), ("error", 500), ("annex", 200)]:
            request(port, host, route, cookie, status, contains=host.encode() if route.endswith("/") else None)
    for name in cfg["repos"]:
        prefix = f"/annex/{name}/"
        for cookie, status in [("", 302), ("yes", 403), ("admin", 403), ("missing", 403)]:
            request(port, host, prefix + "config", cookie, status)
        location = urlsplit(request(port, host, prefix, "annex", 303)["Location"])
        assert location.path == prefix and location.query.startswith("auth=")
        query = "?" + location.query
        request(port, host, prefix + query, "annex", 200, contains=b"Background automation is paused")
        request(port, host, prefix + "config" + query, "annex", 200, contains=prefix.encode())
        request(port, host, prefix + "static/css/bootstrap.css", "annex", 200)
        action = prefix + "start-automation"
        request(port, host, action + query, "admin", 403, "POST")
        request(port, host, action, "annex", 401, "POST")
        request(port, host, prefix + query, "annex", 200, contains=b"Background automation is paused")
        if name == "local":
            request(port, host, action + query, "annex", 303, "POST")
            request(port, host, prefix + query, "annex", 200, contains=b"Background automation is active")
        else:
            repo = root / name / "archive"
            config_before = (repo / ".git/config").read_bytes()
            remote = f'UUID "{tape_uuid}"'
            for url in ["sync/enable/" + quote("RepoUUID (" + remote + ")"),
                        "edit/" + quote('RepoName "test-tape"'), "syncnow/" + quote(remote)]:
                request(port, host, prefix + "config/repository/" + url + query, "annex", 403)
            assert (repo / ".git/config").read_bytes() == config_before
            if name == "big":
                peer = root / name / "peer"
                peer_uuid = subprocess.check_output(
                    ["git", "-C", peer, "config", "annex.uuid"], text=True).strip()
                sync = prefix + "config/repository/syncnow/" + quote(f'UUID "{peer_uuid}"')
                time.sleep(3)
                assert not (peer / "present").exists()
                request(port, host, sync + query, "annex", 303)
                for _ in range(150):
                    if (peer / "present").exists():
                        break
                    time.sleep(0.1)
                assert (peer / "present").read_text() == "present"
                request(port, host, prefix + query, "annex", 200, contains=b"Background automation is paused")
            sentinel = repo / "untracked"
            assert not sentinel.is_symlink() and sentinel.read_text() == "untouched"
            assert (repo / "present").read_text() == "present" and not (repo / "missing").exists()


def start_registry():
    import server as registry
    def local(service, packet, body=b""):
        assert service == "verify"
        if "challenge" in packet:
            assert len(packet.pop("challenge")) == 43
            assert packet.pop("assertion") == {"fixture": True}
        assert packet == {"username":"ash", "uid":"1"*64, "sid":"2"*64}
        return True
    registry.call = local
    registry.AUDIT = root / "fixture-audit"
    registry_socket = str(root / "registry-web.sock")
    endpoint = registry.WebServer(registry_socket, registry.Handler)
    threading.Thread(target=endpoint.serve_forever, daemon=True).start()
    return registry_socket


def test_registry(port):
    window = ""
    def send(host, path, cookie, status, body=None):
        conn = http.client.HTTPSConnection(host, context=context)
        with socket.create_connection(("127.0.0.1", port), timeout=5) as raw:
            conn.sock = context.wrap_socket(raw, server_hostname=host)
            conn.request("POST" if body else "GET", path, body=body,
                         headers={"Cookie":cookie, "Origin":"https://arbor.home.arpa",
                                  "X-Arbor-Window":window, "X-Arbor-Token":"forged", "X-Arbor-User":"akadmin",
                                  "X-Arbor-Groups":"authentik Admins", "X-Arbor-Request":"1",
                                  "Content-Type":"application/json"})
            res = conn.getresponse()
            assert res.status == status, (path, res.status)
            assert not res.headers.get("X-Arbor-Token")
            content = res.read()
            conn.close()
            return content
    host = "arbor.home.arpa"
    send(host, "/registry-admin/", "", 401)
    send(host, "/registry-admin/", "viewer", 403)
    send(host, "/registry-admin/", "missing", 403)
    assert b"Approve with passkey" in send(host, "/registry-admin/", "admin", 200)
    send(host, "/registry-admin/activity", "admin", 403, b"{}")
    challenge = json.loads(send(host, "/registry-admin/entry", "admin", 200, b"{}"))["challenge"]
    assertion = json.dumps(dict(challenge=challenge, assertion={"fixture": True})).encode()
    window = json.loads(send(host, "/registry-admin/unlock", "admin", 200, assertion))["window"]
    assert send(host, "/registry-admin/activity", "admin", 200, b"{}") == b"[]"
    for file in ("verify.html", "verify.js", "style.css"):
        assert send("auth." + host, "/registry-verify/" + file, "", 200)


def test_recovery(port):
    def private(headers):
        assert headers.get_all("Cache-Control") == ["no-store"]
        assert headers.get_all("Referrer-Policy") == ["no-referrer"]

    for route, query in [
        ("/if/flow/arbor-recovery", "?flow_token=" + canary),
        ("/api/v3/flows/executor/arbor-recovery", "?query=flow_token%3D" + canary),
        ("/recovery/use-token/" + canary, "?fixture=1"),
    ]:
        for slash in ("", "/"):
            path = route + slash + query
            connection = http.client.HTTPConnection("127.0.0.1", 23080, timeout=4)
            connection.request("GET", path, headers={"Host": "auth.arbor.home.arpa"})
            response = connection.getresponse()
            assert response.status == 308
            assert response.headers["Location"] == "https://auth.arbor.home.arpa" + path
            private(response.headers)
            connection.close()
            headers = request(port, "auth", path, "", 200 if slash else 301)
            private(headers)
            assert recovery_requests[-1] == ("GET", path)
            if not slash:
                assert headers["Location"] == route + "/" + query
            private(request(port, "auth", path, "disconnect", 502))
    path = "/api/v3/flows/executor/arbor-recovery/?query=flow_token%3D" + canary
    private(request(port, "auth", path, "", 200, method="POST"))
    assert recovery_requests[-1] == ("POST", path)
    # Positive control proves the harness captures ordinary upstream failures.
    request(port, "auth", "/unrelated-log-control", "disconnect", 502)


try:
    for i, (host, cfg) in enumerate(hosts.items()):
        port = 23443 + i
        guard = Path(cfg["guard"]).read_text()
        if not staged:
            assert guard.index("fib daddr type local tcp dport") < guard.index('iifname { "lo", "tailscale0" }')
        assert ("19096" if not i else "8095") in guard
        if not i and not staged:
            assert "19099" in guard
        conf = Path(cfg["nginx"]).read_text()
        assert ("/run/arbor-annex-" in conf) == web
        assert ("/run/arbor-registry-web.sock" in conf) == (web and not i)
        if web and not i:
            conf = conf.replace("/run/arbor-registry-web.sock", start_registry())
        if web:
            for name in cfg["repos"]:
                conf = conf.replace(f"/run/arbor-annex-{name}.sock", start_annex(name, cfg))
        if not i and web:
            sock = str(root / "desktop.sock")
            desktop = socketserver.UnixStreamServer(sock, Handler)
            threading.Thread(target=desktop.serve_forever, daemon=True).start()
            conf = conf.replace("/var/lib/arbor-nginx/desktop.sock", sock)
        assert ("/run/arbor-hydrus/" in conf) == (not i and web)
        if not i and web:
            sock = str(root / "hydrus.sock")
            server = socketserver.UnixStreamServer(sock, Handler)
            threading.Thread(target=server.serve_forever, daemon=True).start()
            conf = conf.replace("/run/arbor-hydrus/desktop.sock", sock)
            conf = conf.replace("/run/arbor-hydrus/web/hydrui.sock", sock)
        if i and web:
            sock = str(root / "issuer.sock")
            server = socketserver.UnixStreamServer(sock, Handler)
            server.media_broker = True
            threading.Thread(target=server.serve_forever, daemon=True).start()
            conf = conf.replace("/run/arbor-media-identity.sock", sock)
            for name in media:
                sock = str(root / f"{name}.sock")
                server = socketserver.UnixStreamServer(sock, Handler)
                threading.Thread(target=server.serve_forever, daemon=True).start()
                conf = conf.replace(f"/run/arbor-media/{name}.sock", sock)
        else:
            assert "/run/arbor-media/" not in conf
        assert ("127.0.0.1:3080" in conf) == (i == 0)
        if i and not staged:
            assert "proxy_cookie_flags ~ secure;" in conf
        assert all(line.strip().startswith("listen " + cfg["ip"] + ":")
                   for line in conf.splitlines() if line.strip().startswith("listen "))
        homelable_port = 23446
        homelable_authority = "home.arbor.home.arpa:3443"
        conf = (conf.replace(cfg["ip"] + ":443", f"127.0.0.1:{port}")
                .replace(cfg["ip"] + ":3443", f"127.0.0.1:{homelable_port}")
                .replace(cfg["ip"] + ":80", f"127.0.0.1:{23080+i}")
                .replace("https://100.110.27.100", "https://127.0.0.1:23443")
                .replace("100.97.17.20", "127.0.0.1")
                .replace("100.64.0.0/10", "127.0.0.0/8")
                .replace("worker_processes auto;", "worker_processes 1;")
                .replace("/run/nginx/nginx.pid", str(root / f"{host}.pid"))
                .replace("/var/log/nginx/access.log", str(root / "access.log"))
                .replace("/var/lib/arbor-identity/ca.pem", str(root / "pki/ca.pem"))
                .replace("/var/lib/arbor-identity/public/", str(root / "central/public") + "/")
                .replace("/var/lib/arbor-identity/", str(root / "pki" / host) + "/")
                .replace("/run/arbor-identity/depot.conf", str(root / "depot.conf"))
                .replace("127.0.0.1:9000", f"127.0.0.1:{auth.server_port}"))
        conf = conf.replace("127.0.0.1:19099", f"127.0.0.1:{depot_https.server_port}")
        for upstream in (3080, 3081, 3082, 3083, 3084, 3200, 19095, 19097, 19096, 8095):
            conf = conf.replace(f"127.0.0.1:{upstream}", f"127.0.0.1:{app.server_port}")
        # On the primary, simulate a distinct peer address for local browser requests.
        if not i:
            conf = conf.replace("127.0.0.1 $http_x_original_url;", "127.0.0.2 $http_x_original_url;")
        else:
            conf = conf.replace("proxy_ssl_verify on;", "proxy_bind 127.0.0.2; proxy_ssl_verify on;")
        conf = conf.replace("allow 127.0.0.1;", "allow 127.0.0.2;")
        file = root / f"{host}.conf"
        file.write_text(conf)
        with errors.open("ab") as stderr:
            proc = subprocess.Popen(["nginx", "-e", "stderr", "-c", str(file)], stderr=stderr)
        processes.append(proc)
        for _ in range(100):
            assert proc.poll() is None
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.1):
                    break
            except OSError:
                time.sleep(0.05)
        for domain in ["arbor.home.arpa", "home.arbor.home.arpa"]:
            connection = http.client.HTTPConnection("127.0.0.1", 23080+i, timeout=4)
            connection.request("GET", "/?a=1", headers={"Host":domain})
            response = connection.getresponse()
            assert response.status == 308 and response.headers["Location"] == "https://arbor.home.arpa/?a=1"
            connection.close()
        request(port, "home", "/?a=1", "", 308)
        if not i:
            if web:
                headers = request(homelable_port, "home", "/", "", 302, authority=homelable_authority)
                assert headers["Location"].endswith("?rd=https://" + homelable_authority + "/")
                request(homelable_port, "r640-0", "/", "", 421)
                connection = http.client.HTTPConnection("127.0.0.1", 23080, timeout=4)
                connection.request("GET", "/?a=1", headers={"Host": "homelable.arbor.home.arpa"})
                response = connection.getresponse()
                assert response.status == 308
                assert response.headers["Location"] == "https://" + homelable_authority + "/?a=1"
                connection.close()
            request(port, "auth", "/trust/", "", 200)
            test_recovery(port)
            request(port, "", "/", "yes", 200, method="HEAD")
            request(port, host, "/", "", 302, method="HEAD")
            connection = http.client.HTTPConnection("127.0.0.1", 23080, timeout=4)
            connection.request("GET", "/trust/", headers={"Host":"auth.arbor.home.arpa"})
            response = connection.getresponse()
            assert response.status == 200 and b"Trust Arbor on this device" in response.read()
            for filename, mime_type in [
                ("Arbor-Home-CA.cer", "application/x-x509-ca-cert"),
                ("arbor-home-ca.crt", "application/x-pem-file"),
            ]:
                connection.request("GET", "/trust/" + filename, headers={"Host": "auth.arbor.home.arpa"})
                response = connection.getresponse()
                assert response.status == 200, (filename, response.status)
                assert response.headers["Content-Type"] == mime_type
                assert response.headers["Cache-Control"] == "no-store"
                assert response.read() == (root / "guide" / filename).read_bytes()
            connection.close()
        if web:
            test_annex(port, host, cfg)
        if not i and web:
            test_registry(port)
            request(port, "", "/desktop/", "anonymous", 302)
            request(port, "", "/desktop/status", "no", 403)
            for cookie, grant, admin in [("admin", "1", "1"), ("yes", "1", "0"), ("missing", "0", "1")]:
                request(port, "", "/desktop/status", cookie, 200)
                assert calls[-1].get_all("X-Desktop-Uid") == ["verified"]
                assert calls[-1].get_all("X-Desktop-Grant") == [grant]
                assert calls[-1].get_all("X-Desktop-Admin") == [admin]
                assert "Cookie" not in calls[-1] and "X-Authentik-Username" not in calls[-1]
            origin = "https://r640-0.arbor.home.arpa"
            for cookie, status in [("", 302), ("yes", 403), ("reused", 403), ("renamed", 403),
                                   ("missing", 403), ("error", 500), ("admin", 200),
                                   ("owner", 200), ("builtin", 200)]:
                for path in ("/hydrus/", "/hydrus/app/ui.js", "/hydrus/websockify"):
                    before = len(calls)
                    request(port, host, path, cookie, status, origin=origin)
                    assert len(calls) == before + (status == 200)
                    if status == 200:
                        assert "Cookie" not in calls[-1] and "X-Authentik-Username" not in calls[-1]
                        assert ("Upgrade" in calls[-1]) == path.endswith("websockify")
                for path in ("/hydrui/", "/hydrui/assets/index.js", "/hydrui/hydrus/get_services",
                             "/hydrui/login", "/hydrui/hydrus/add_tags/add_tags"):
                    before = len(calls)
                    method = "POST" if path.endswith(("/login", "/add_tags")) else "GET"
                    request(port, host, path, cookie, status, method=method, origin=origin)
                    assert len(calls) == before + (status == 200)
                    if status == 200:
                        assert calls[-1]["Cookie"] == "hydrui-session="
                        assert "X-Authentik-Username" not in calls[-1] and "X-Api-Key" not in calls[-1]
            for source in (None, "https://other.invalid"):
                request(port, host, "/hydrui/hydrus/add_tags/add_tags", "owner", 403, "POST", origin=source)
                request(port, host, "/hydrus/websockify", "owner", 403, origin=source)
            for name in ("", host):
                for role in (*hydrus_users, "admin", "yes", "missing"):
                    headers = request(port, name, "/", role, 200, "HEAD")
                    cards = json.loads(headers.get("X-Arbor-Hydrus", "[]"))
                    expected = [origin + "/hydrui/", origin + "/hydrus/"] if role in ("owner", "builtin", "admin") else []
                    assert [card["href"] for card in cards] == expected
                for cookie, expected in [("yes", []), ("missing", []), ("admin", ["Admin"]),
                                         ("annex", ["Annex"]), ("games", ["Games", "RomM"]), ("viewer", ["Grafana"])]:
                    headers = request(port, name, "/", cookie, 200, "HEAD")
                    assert [key for key in ("Admin", "Annex", "Games", "RomM", "Grafana")
                            if "X-Arbor-" + key in headers] == expected, headers
                    if cookie == "missing":
                        assert "X-Arbor-Desktop" not in headers
                    else:
                        assert json.loads(headers["X-Arbor-Desktop"])[0]["href"] == "https://arbor.home.arpa/desktop/"
                    if cookie == "annex":
                        assert [c["href"] for c in json.loads(headers["X-Arbor-Annex"])] == [
                            f"https://{h}.arbor.home.arpa/annex/" for h in hosts]
                    if cookie == "viewer":
                        cards = json.loads(headers["X-Arbor-Grafana"])
                        for page in ("registry", "coordination"):
                            assert any(c["href"] == "https://grafana.arbor.home.arpa/arbor/" + page for c in cards)
                    assert "X-Arbor-Homelable" not in headers
                if web:
                    headers = request(port, name, "/", "all-apps", 200, "HEAD")
                    assert json.loads(headers["X-Arbor-Homelable"])[0]["href"] == "https://" + homelable_authority
                    for path in ("/", "/api/v1/designs"):
                        request(homelable_port, "home", path, "no", 403, authority=homelable_authority)
                        request(homelable_port, "home", path, "all-apps", 200, authority=homelable_authority)
                        assert calls[-1]["X-Forwarded-Host"] == homelable_authority
                        assert calls[-1]["X-Forwarded-Port"] == "3443"
                        assert "X-MCP-Service-Key" not in calls[-1]
                sections = {"Media": "media", "Requests": "media-requests",
                            "MediaAdmin": "media-admins", "PrivateMedia": "whisparr"}
                for role in ("all-apps", "yes", "admin", *media_groups):
                    headers = request(port, name, "/", role, 200, "HEAD")
                    for key, group in sections.items():
                        cards = json.loads(headers.get("X-Arbor-" + key, "[]"))
                        expected = {f"https://{k}.arbor.home.arpa/" for k, g in media.items()
                                    if g == group and role in ("all-apps", group)}
                        assert {card["href"] for card in cards} == expected, (key, role, cards)
                for widget, role in [("stats", "viewer"), ("alerts", "admin"), ("bans", "admin")]:
                    url = "/api/arbor/" + widget
                    before = len(calls)
                    for cookie, status in [("", 401), ("yes", 403), ("missing", 403), ("error", 500),
                                           ("viewer" if role == "admin" else "admin", 403)]:
                        request(port, name, url, cookie, status)
                    assert len(calls) == before
                    assert "no-store" in request(port, name, url + "?override=1", role, 200)["Cache-Control"]
                    assert len(calls) == before + 1 and "Cookie" not in calls[-1]
        if not i and not staged:
            request(port, "grafana", "/arbor/treemap-access", "storage", 404)
            request(port, "grafana", "/arbor/treemap", "yes", 302)
            request(port, "grafana", "/arbor/treemap.js", "yes", 401)
            for path in ["/arbor/treemap", "/arbor/treemap.js"]:
                request(port, "grafana", path, "viewer", 403)
                headers = request(port, "grafana", path, "storage", 200)
                assert "no-store" in headers["Cache-Control"]
                if web:
                    request(port, "grafana", path, "no", 403)
            if web:
                for suffix in ("page", "js"):
                    request(port, "grafana", "/arbor/internal/treemap/" + suffix, "storage", 404)
            for path in ["/arbor/registry", "/arbor/coordination"]:
                request(port, "grafana", path, "yes", 302)
                request(port, "grafana", path, "denied", 403)
                request(port, "grafana", path, "viewer", 200)
                if web:
                    request(port, "grafana", path, "no", 403)
        apps = [] if i or staged else ["depot", "launcher", "munda"]
        if web:
            apps += ["romm"] if i else ["grafana"]
            for name in apps:
                domain = name + ".arbor.home.arpa"
                connection = http.client.HTTPConnection("127.0.0.1", 23080+i, timeout=4)
                connection.request("GET", "/?a=1", headers={"Host":domain})
                response = connection.getresponse()
                assert response.status == 308 and response.headers["Location"] == f"https://{domain}/?a=1"
                connection.close()
        if i:
            request(port, "", "/", "yes", 404)
            request(port, host, "/?a=1", "", 308)
        if i and web:
            assert {name for name, group in media.items() if group == "whisparr"} == {"whisparr", "privatequeue"}
            assert media["recyclarr"] == "media-admins"
            before = len(calls)
            for path in ("/", "/web", "/web/"):
                for role, code in [("", 302), ("admin", 403), ("media", 302)]:
                    request(port, "plex", path, role, code, accept="text/html,application/xhtml+xml")
            assert len(calls) == before
            request(port, "plex", "/", "media", 200, accept="application/xml")
            for path in ("/web/index.html", "/:/timeline", "/?query=1"):
                request(port, "plex", path, "media", 200, accept="text/html")
            assert len(calls) == before + 4
            for name, grant in media.items():
                before = len(calls)
                request(port, name, "/", "", 302)
                request(port, name, "/api/services", "", 401)
                for denied in {"admin", "yes", "no", "error", *media_groups} - {grant}:
                    request(port, name, "/", denied, 500 if denied == "error" else 403)
                assert len(calls) == before
                response = request(port, name, "/api/services", grant, 200, "POST")
                assert "X-Arbor-Backend-Cookie" not in response
                assert len(calls) == before + 1
                if name in ("tautulli", "recyclarr", "seerr"):
                    assert calls[-1]["Cookie"] == "native=" + name
                    request(port, name, "/_arbor/credentials", grant, 404)
                    if name == "seerr":
                        assert not calls[-1].get("X-Api-Key") and not calls[-1].get("X-Api-User")
                        request(port, name, "/api/services", "all-apps", 200)
                        assert calls[-1]["X-Api-Key"] == "fixture" and calls[-1]["X-Api-User"] == "3"
                    else:
                        assert calls[-1]["X-Api-Key"] == "fixture"
                if name in ("jellyfin", "kavita", "audiobookshelf", "tdarr"):
                    request(port, name, "/_arbor/session", "admin", 403)
                    headers = request(port, name, "/_arbor/session", grant, 200)
                    assert headers["X-Fixture-App"] == name
                    if name == "audiobookshelf":
                        assert calls[-1]["X-Arbor-Uid"] == "verified"
                        assert calls[-1]["X-Arbor-Elevated"] == "0"
                        request(port, name, "/api/me", "all-apps", 200)
                        assert calls[-1]["X-Arbor-Elevated"] == "1"
                        result = request(port, name, "/auth/refresh", grant, 200, "POST")
                        assert result["X-Fixture-App"] == name
                assert calls[-1]["Host"] == name + ".arbor.home.arpa"
                assert not calls[-1].get("X-Authentik-Groups")
        for name in ([] if i else ["", host]) + apps:
            before = len(calls)
            request(port, name, "/", "", 302)
            request(port, name, "/api/services", "", 401)
            request(port, name, "/api/services", "no", 403)
            request(port, name, "/api/services", "error", 500)
            assert len(calls) == before
            request(port, name, "/api/services", "yes", 200)
            assert len(calls) == before + 1
            if name == "depot":
                assert calls[-1].get_all("X-Arbor-Subject") == (None if web else ["verified"])
                assert calls[-1].get_all("X-Arbor-Proxy-Key") == (None if web else ["fixture"])
                request(port, name, "/api/depot-lan-access", "yes", 404)
                select = "/api/profiles/00000000-0000-0000-0000-000000000003/select"
                origin = "https://depot.arbor.home.arpa"
                request(port, name, select, "", 401, "POST", origin)
                request(port, name, select, "no", 403, "POST", origin)
                request(port, name, select, "yes", 200, "POST", origin)
                request(port, name, select, "yes", 403, "POST", "https://other.invalid")
finally:
    for proc in processes:
        proc.terminate()
        proc.wait(timeout=5)

for log in (errors, root / "access.log"):
    contents = log.read_text()
    assert "/unrelated-log-control" in contents, log
    assert canary not in contents and "?auth=" not in contents, log
