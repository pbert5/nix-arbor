"""Reconcile one Homelable design using only Arbor's local Prometheus."""
import json
import os
from pathlib import Path
import sys
import time
from urllib.error import URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener
from uuid import uuid5, UUID

TITLE = "Arbor · Container networks"
ENGINES = {"r640-0": ["docker"], "t320-0": ["docker", "podman"]}


class LocalOnly(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def request(url, key=None, body=None, method=None, version=None):
    headers = {"Content-Type": "application/json"}
    if version:
        headers["If-Match"] = version
    if key:
        headers["X-MCP-Service-Key"] = key
    req = Request(url, json.dumps(body).encode() if body else None, headers, method=method)
    with build_opener(ProxyHandler({}), LocalOnly()).open(req, timeout=15) as res:
        if res.status == 204:
            return None
        data = json.load(res)
        if res.headers.get("X-Arbor-Generation"):
            data["generation"] = res.headers["X-Arbor-Generation"]
        return data


def sample(result, previous, now):
    """Missing, stale or truncated scrapes must never look like mass removal."""
    hosts = {}
    for host, engines in ENGINES.items():
        data = {}
        stale = []
        for engine in engines:
            rows = {}
            stamp = count = attachments = None
            for row in result:
                labels = row["metric"]
                if (labels["instance"], labels["engine"]) != (host, engine):
                    continue
                value = float(row["value"][1])
                match labels["__name__"]:
                    case "arbor_container_sample_seconds":
                        stamp = value
                    case "arbor_container_count":
                        count = value
                    case "arbor_container_attachment_count":
                        attachments = value
                    case "arbor_container_attachment":
                        item = rows.setdefault(labels["container"], dict(state=labels["state"], networks={}))
                        item["networks"][labels["network"]] = labels.get("address", "")
            if (stamp is None or not -30 <= now - stamp <= 180 or len(rows) != count
                    or sum(len(c["networks"]) for c in rows.values()) != attachments):
                stale.append(engine)
                rows = previous.get(host, {}).get("data", {}).get(engine, {})
            data[engine] = rows
        hosts[host] = dict(data=data, stale=stale)
    return hosts


def service(entry):
    url = urlsplit(entry["host"])
    host = url.hostname or ""
    if (url.scheme != "https" or url.username is not None
            or not (host == "arbor.home.arpa" or host.endswith(".arbor.home.arpa"))):
        raise ValueError("Expected an Arbor HTTPS ingress")
    return dict(service_name=entry["service_name"], protocol="tcp",
                host="https://" + url.netloc, path=url.path or "/")


def graph(design, hosts, links):
    nodes, edges = [], []

    def uid(*parts):
        return str(uuid5(UUID(design), json.dumps(parts)))

    def node(key, kind, name, x, y, color, **fields):
        item = dict(id=uid(*key), type=kind, label=name, pos_x=x, pos_y=y,
                    custom_colors=dict(border=color, icon=color, show_services=True),
                    check_method="none", **fields)
        nodes.append(item)
        return item

    for index, (host, record) in enumerate(sorted(hosts.items())):
        color = ["#38bdf8", "#c084fc"][index]
        title = host.upper()
        if record["stale"]:
            title += "   ·   stale " + ", ".join(record["stale"])
        zone = node([host], "groupRect", title, index * 1660, 0, color, width=1610)
        zone["custom_colors"].update(background=["#10243a", "#251c39"][index],
                                      text_color=color, border_width=3, text_size=32)
        parent = zone["id"]
        node([host, "services"], "server", "Host services", 35, 75, color,
             parent_id=parent, services=list(map(service, links[host]["host"])), width=275)
        y = 280
        for engine, containers in record["data"].items():
            # Each container appears once, beside its first network. Dashed
            # edges show additional memberships within this engine and host.
            networks = {n: [] for c in containers.values() for n in c["networks"]}
            for name, facts in sorted(containers.items()):
                networks[min(facts["networks"])].append(name)
            # Pair small networks so a host with many Compose projects stays compact.
            paired = False
            for network, members in sorted(networks.items(), key=lambda pair: (-len(pair[1]), pair[0])):
                small = len(members) <= 1
                x = 825 if paired else 35
                key = [host, engine, "network", network]
                isolated = network == "none"
                node(key, "generic" if isolated else "switch",
                     "Networking disabled" if isolated else network, x, y, color,
                     parent_id=parent, width=275, height=110, left_handles=1, right_handles=1,
                     properties=[prop("Engine", engine), prop("Containers", str(sum(network in c["networks"] for c in containers.values())))])
                for i, name in enumerate(members):
                    facts = containers[name]
                    state = "stale" if engine in record["stale"] else facts["state"]
                    accent = {"running": "#34d399", "stale": "#94a3b8"}.get(state, "#fb923c")
                    container = node([host, engine, "container", name], "docker_container",
                                     name, x + 315 + (i % 4) * 310, y + (0 if small else 55) + (i // 4) * 205,
                                     accent, parent_id=parent, width=285, height=190, left_handles=1,
                                     properties=[prop("State", state), prop("Engine", engine)] +
                                     [prop(n, ip or ("isolated" if n == "none" else "attached")) for n, ip in sorted(facts["networks"].items())],
                                     services=list(map(service, links[host][engine].get(name, []))))
                    for net in sorted(facts["networks"]):
                        if net == "none":
                            continue
                        source = uid(host, engine, "network", net)
                        target = container["id"]
                        edges.append(dict(id=uid(source, target), source=source, target=target,
                                          type="ethernet", source_handle="right", target_handle="left" if small else "top",
                                          label=None if net == network else net, custom_color=color,
                                          line_style="solid" if net == network else "dashed"))
                paired = small and not paired
                if not paired:
                    y += 205 if small else ((len(members) + 3) // 4) * 205 + 65
            if paired:
                y += 205
        zone["height"] = y + 25
    return dict(nodes=nodes, edges=edges)


def prop(key, value):
    return dict(key=key, value=value, icon=None, visible=True)


def edited(item, base):
    """Compare all editable fields, allowing upstream's default readback values."""
    defaults = dict(status="unknown", top_handles=1, bottom_handles=1,
                    left_handles=0, right_handles=0, services=[], properties=[],
                    animated="none", marker_start="none", marker_end="none",
                    show_hardware=False, show_port_numbers=False, container_mode=False)
    generated = {"created_at", "updated_at", "design_id", "device_id",
                 "last_seen", "last_scan", "response_time_ms"}
    # CanvasSerializer writes an explicit false flag even for untouched cards.
    if item.get("custom_colors") and item["custom_colors"].get("collapsed") is False:
        item = dict(item, custom_colors={k: v for k, v in item["custom_colors"].items()
                                         if k != "collapsed"})
    return any(value != base.get(key, defaults.get(key)) for key, value in item.items()
               if key not in generated)


def merge(current, before, desired):
    """Three-way merge. Keep manual elements, moves, notes and style overrides."""
    result = dict(current)
    old_edges = {edge["id"]: edge for edge in before.get("edges", [])}
    protected = set()
    for edge in current["edges"]:
        base = old_edges.get(edge["id"])
        if not base or edited(edge, base):
            protected.update((edge["source"], edge["target"]))
    for kind in ("edges", "nodes"):
        old = {n["id"]: n for n in before.get(kind, [])}
        new = {n["id"]: n for n in desired[kind]}
        items = []
        for item in current[kind]:
            ident = item["id"]
            base = old.get(ident)
            want = new.pop(ident, None)
            if base is None:
                items.append(item)
                continue
            if want is None:
                # Keep an annotated or manually connected node even after removal.
                if ident in protected or edited(item, base):
                    items.append(item)
                continue
            updated = dict(item)
            for k, value in want.items():
                if item.get(k) == base.get(k):
                    updated[k] = value
                elif k == "custom_colors":
                    # A browser save adds its own collapse flag.
                    colors = dict(item[k] or {})
                    for name, color in value.items():
                        if colors.get(name) == base[k].get(name):
                            colors[name] = color
                    updated[k] = colors
                elif k == "properties":
                    # Keep manually added metadata and visibility preferences.
                    prior = {p["key"]: p for p in base[k]}
                    present = {p["key"]: p for p in item[k]}
                    updated[k] = [dict(present.get(p["key"], p), value=p["value"]) for p in value]
                    updated[k] += [p for p in item[k] if p["key"] not in prior
                                   and p["key"] not in {v["key"] for v in value}]
            items.append(updated)
        items.extend(new.values())
        result[kind] = items
    return result


def sync(state, api, hosts, links):
    design = state["design"]
    path = "/canvas?design_id=" + design
    current = api(path)
    desired = graph(design, hosts, links)
    updated = merge(current, state.get("graph", {}), desired)
    if updated != current:
        # The backend checks this generation inside the same lock as editor writes.
        version = updated.pop("generation")
        original = {node["id"]: node for node in current["nodes"]}
        for node in updated["nodes"]:
            if node.get("device_id"):
                node["changed_facts"] = [field for field in ("properties", "services")
                                         if original[node["id"]][field] != node[field]]
        api("/canvas/save", dict(updated, design_id=design), version=version)
    return dict(design=design, hosts=hosts, graph=desired)


def save(file, state):
    tmp = file.with_suffix(".tmp")
    tmp.write_text(json.dumps(state))
    tmp.replace(file)


def main():
    file = Path(os.environ["STATE_DIRECTORY"]) / "map.json"
    key = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "writer").read_text().strip()
    if len(key) != 64:
        raise RuntimeError("Invalid writer credential")

    def api(path, body=None, method=None, version=None):
        return request("http://127.0.0.1:3084/api/v1" + path, key, body, method, version)

    try:
        designs = api("/designs")
    except URLError as error:
        if not isinstance(error.reason, (ConnectionError, TimeoutError)):
            raise
        print("Homelable backend is starting or unavailable. The timer will retry.", file=sys.stderr)
        return
    if file.exists():
        state = json.loads(file.read_text())
        if not any(d["id"] == state["design"] and d["design_type"] == "network" for d in designs):
            raise RuntimeError("Review missing managed design")
    else:
        if any(d["name"] == TITLE for d in designs):
            raise RuntimeError("Refusing to adopt an existing design by name")
        state = dict(design=api("/designs", dict(name=TITLE))["id"])
        save(file, state)
        # The upstream first-run canvas shows demo devices until saved.
        # Open our map first on a fresh install, leaving other orders alone.
        if len(designs) == 1 and designs[0]["name"] == "Network Topology" and not any(
                designs[0][k] for k in ("node_count", "group_count", "text_count")):
            api("/designs/order", dict(ids=[state["design"], designs[0]["id"]]), "PUT")
    query = '{job="node",__name__=~"arbor_container_(attachment|attachment_count|count|sample_seconds)"}'
    try:
        response = request(f"http://127.0.0.1:{sys.argv[2]}/api/v1/query?" + urlencode({"query": query}))
        samples = response["data"]["result"]
    except (OSError, ValueError, KeyError):
        samples = []
    hosts = sample(samples, state.get("hosts", {}), time.time())
    save(file, sync(state, api, hosts, json.loads(Path(sys.argv[1]).read_text())))


if __name__ == "__main__":
    main()
