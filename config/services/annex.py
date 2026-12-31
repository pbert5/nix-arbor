"""Serve only index metadata from explicitly named local annexes."""
from html import escape
from http.server import BaseHTTPRequestHandler
import json
import os
from pathlib import Path
import socket
import socketserver
import subprocess
import sys
from urllib.parse import parse_qs, urlencode, urlsplit
from uuid import UUID

PAGE = 100


def metadata(root):
    directory = Path(root) / ".git"
    index = directory / "index"
    config = directory / "config"
    if (directory.is_symlink() or not (directory / "annex").is_dir()
            or any(p.is_symlink() or not p.is_file() for p in (index, config))):
        raise ValueError
    uuid = UUID(subprocess.check_output(
        ["git", "config", "--no-includes", "--file", config, "--get", "annex.uuid"],
        stderr=subprocess.DEVNULL, timeout=5).decode().strip())
    paths = subprocess.check_output(
        ["git", "ls-files", "--cached", "-z"], env=dict(os.environ, GIT_INDEX_FILE=str(index)),
        stderr=subprocess.DEVNULL, timeout=15)
    return uuid, paths.decode(errors="replace").split("\0")[:-1]


def render(host, repos, version, query):
    def param(key):
        return query.get(key, [""])[0]

    def link(name, page, label):
        params = urlencode({"repo": name, "page": page})
        return f'<a href="?{escape(params)}">{escape(label)}</a>'

    html = f"""<!doctype html><html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Git-annex · {host}</title>
<style>
body {{font: 1rem/1.6 system-ui; margin: 3rem auto; padding: 0 1rem; max-width: 58rem;
background: #11242b; color: #edf5f8; overflow-wrap: anywhere}}
a {{color: #82e1ce; margin-right: 1rem}} small {{color: #aac7d1}}
li {{padding: .3rem; border-bottom: 1px solid #34505a; white-space: pre-wrap}}
</style><main><small>{host} · Git-annex {version}</small><h1>Repository index</h1>
<p>Read only. This viewer never syncs or transfers files.</p>"""
    if not repos:
        html += "<p>No repositories configured on this host.</p>"
    else:
        html += "<nav>" + "".join(link(name, 1, name) for name in repos) + "</nav>"
        name = param("repo") or next(iter(repos))
        if name in repos:
            html += f"<h2>{escape(name)}</h2>"
            try:
                uuid, paths = metadata(repos[name])
            except (OSError, ValueError, subprocess.SubprocessError):
                html += "<p>Annex unavailable. Check the mount, read permissions and Git index format.</p>"
            else:
                pages = max(1, (len(paths) + PAGE - 1) // PAGE)
                value = param("page")
                page = min(pages, max(1, int(value))) if value.isdecimal() and len(value) < 10 else 1
                start = (page - 1) * PAGE
                html += f"<small>UUID {uuid}</small><p>{len(paths):,} tracked paths · Page {page} of {pages}</p>"
                if page > 1:
                    html += link(name, page - 1, "Previous")
                if page < pages:
                    html += link(name, page + 1, "Next")
                html += "<ul>" + "".join(f"<li>{escape(p)}</li>" for p in paths[start:start + PAGE]) + "</ul>"
    return (html + "</main></html>").encode()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path != "/annex/":
            self.send_error(404)
            return
        body = render(host, repos, version, parse_qs(url.query))
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command == "GET":
            self.wfile.write(body)

    do_HEAD = do_GET


if __name__ == "__main__":
    host, filename, version = sys.argv[1:]
    repos = json.loads(Path(filename).read_text())
    with socketserver.UnixStreamServer(None, Handler, bind_and_activate=False) as server:
        server.socket.close()
        server.socket = socket.socket(fileno=3)
        server.serve_forever()
