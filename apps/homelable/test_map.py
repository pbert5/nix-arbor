import asyncio
import copy
import guard
import unittest
from unittest.mock import patch
from uuid import uuid4

import collect
import sync


def sample_data():
    def row(name, value, **fields):
        return {"metric": dict(__name__="arbor_container_" + name, engine="podman",
                               instance="t320-0", **fields), "value": [995, str(value)]}

    return [row("sample_seconds", 990), row("count", 1), row("attachment_count", 2),
            row("attachment", 1, container="romm", state="running", network="games", address="10.1.0.2"),
            row("attachment", 1, container="romm", state="running", network="storage")]


class Inventory(unittest.TestCase):
    def test_collection(self):
        with patch("collect.subprocess.check_output", side_effect=[
                "abc\n", '["/demo","exited","host",[null]]\n']) as run:
            text = collect.metrics("docker", collect.inventory("docker"), 900)
            self.assertIn('container="demo",state="exited",network="host",address=""', text)
            self.assertIn('arbor_container_count{engine="docker"} 1', text)
            for field in ("Config.Env", "Mounts", "Labels", "Secrets"):
                self.assertNotIn(field, str(run.call_args))
        self.assertIn('arbor_container_count{engine="podman"} 0', collect.metrics("podman", [], 900))

    def setUp(self):
        self.design = str(uuid4())
        self.hosts = sync.sample(sample_data(), {}, 1000)
        self.links = {"r640-0": {"host": [], "docker": {}},
                      "t320-0": {"host": [], "docker": {}, "podman": {"romm": [
                          dict(service_name="RomM", host="https://romm.arbor.home.arpa/")]}}}
        self.graph = sync.graph(self.design, self.hosts, self.links)

    def test_links(self):
        node = next(n for n in self.graph["nodes"] if n["type"] == "docker_container")
        self.assertEqual(node["services"][0]["host"], "https://romm.arbor.home.arpa")
        self.assertEqual(len([edge for edge in self.graph["edges"] if edge["target"] == node["id"]]), 2)
        self.assertEqual(sync.service(dict(service_name="Desktop", host="https://arbor.home.arpa/desktop/"))["path"],
                         "/desktop/")
        port_link = sync.service(dict(service_name="Homelable", host="https://home.arbor.home.arpa:3443/"))
        self.assertEqual(port_link["host"], "https://home.arbor.home.arpa:3443")
        with self.assertRaises(ValueError):
            sync.service(dict(service_name="forged", host="https://untrusted.invalid"))

    def test_missing_stale_partial_and_empty(self):
        for rows, now in [([], 1000), (sample_data(), 1280), (sample_data()[:-1], 1000)]:
            hosts = sync.sample(rows, self.hosts, now)
            self.assertIn("podman", hosts["t320-0"]["stale"])
            self.assertIn("romm", hosts["t320-0"]["data"]["podman"])
        empty = sample_data()[:3]
        empty[2]["value"][1] = "0"
        empty[1]["value"][1] = "0"
        fresh = sync.sample(empty, self.hosts, 1000)
        browser = copy.deepcopy(self.graph)
        for node in browser["nodes"]:
            node["custom_colors"]["collapsed"] = False
            node.update(status="unknown", container_mode=False, show_hardware=False,
                        top_handles=1, bottom_handles=1, show_port_numbers=False)
        result = sync.merge(browser, self.graph, sync.graph(self.design, fresh, self.links))
        self.assertFalse(result["edges"])
        self.assertFalse(any(n["label"] == "romm" for n in result["nodes"]))

    def test_edits_across_restart(self):
        current = copy.deepcopy(self.graph)
        manual = {"id": str(uuid4()), "type": "text", "label": "Review VLAN"}
        current["nodes"].append(manual)
        card = next(n for n in current["nodes"] if n["label"] == "romm")
        card["properties"][0]["icon"] = "star"
        card.update(notes="keep", pos_x=80)
        card["properties"].append(sync.prop("Asset", "personal"))
        data = sample_data()
        for row in data[3:]:
            row["metric"]["state"] = "exited"
        after = sync.graph(self.design, sync.sample(data, self.hosts, 1000), self.links)
        merged = sync.merge(current, self.graph, after)
        self.assertIn(manual, merged["nodes"])
        new = next(n for n in merged["nodes"] if n["id"] == card["id"])
        self.assertEqual((new["notes"], new["pos_x"]), ("keep", 80))
        self.assertEqual(new["properties"][0]["icon"], "star")
        self.assertEqual(new["properties"][0]["value"], "exited")
        self.assertEqual(new["properties"][-1]["value"], "personal")
        self.assertEqual(sync.merge(merged, after, after), merged)

    def test_manual_edge(self):
        current = copy.deepcopy(self.graph)
        edge = current["edges"][0]
        edge["marker_end"] = "arrow"
        result = sync.merge(current, self.graph, dict(nodes=[], edges=[]))
        self.assertEqual(result["edges"], [edge])
        self.assertTrue({edge["source"], edge["target"]} <= {n["id"] for n in result["nodes"]})

    def test_background_scan_can_stop(self):
        async def exercise():
            running = asyncio.Event()
            stopped = asyncio.Event()

            async def backend(scope, receive, send):
                await send(dict(type="http.response.start", status=200, headers=[]))
                await send(dict(type="http.response.body", body=b""))
                if scope["path"].endswith("/stop"):
                    stopped.set()
                else:
                    running.set()
                    await stopped.wait()

            async def send(message):
                pass

            app = guard.CanvasGuard(backend)
            scan = dict(type="http", method="POST", path="/api/v1/scan", headers=[])
            task = asyncio.create_task(app(scan, None, send))
            await running.wait()
            await asyncio.wait_for(app(dict(scan, path="/api/v1/scan/id/stop"), None, send), 1)
            await task

        asyncio.run(exercise())

    def test_concurrent_save(self):
        messages = []

        async def receive():
            raise AssertionError("No body needed")

        async def send(message):
            messages.append(message)

        async def backend(scope, receive, send):
            await send(dict(type="http.response.start", status=200, headers=[]))

        async def exercise():
            app = guard.CanvasGuard(backend)
            headers = [(b"x-mcp-service-key", b"fixture")]
            read = dict(type="http", path="/api/v1/canvas", method="GET", headers=headers)
            write = dict(type="http", path="/api/v1/canvas/save", method="POST", headers=[])
            await app(read, receive, send)
            version = dict(messages[-1]["headers"])[b"x-arbor-generation"]
            writer = dict(write, headers=headers + [(b"if-match", version)])
            await app(write, receive, send)  # Editor saves before the writer.
            await app(writer, receive, send)
            self.assertEqual(messages[-2]["status"], 412)
            await app(read, receive, send)
            writer["headers"][-1] = (b"if-match", dict(messages[-1]["headers"])[b"x-arbor-generation"])
            await app(writer, receive, send)
            self.assertEqual(messages[-1]["status"], 200)

        asyncio.run(exercise())


if __name__ == "__main__":
    unittest.main()
