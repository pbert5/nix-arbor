import copy
import unittest
from unittest.mock import patch
from uuid import uuid4

import collect
import sync


def sample_data():
    def row(name, value, **fields):
        return {"metric": dict(__name__="arbor_container_" + name, engine="podman",
                               instance="t320-0", **fields), "value": [995, str(value)]}

    return [row("sample_seconds", 990), row("count", 1),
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
        with self.assertRaises(ValueError):
            sync.service(dict(service_name="forged", host="https://untrusted.invalid"))

    def test_missing_stale_partial_and_empty(self):
        for rows, now in [([], 1000), (sample_data(), 1280), (sample_data()[:2], 1000)]:
            hosts = sync.sample(rows, self.hosts, now)
            self.assertIn("podman", hosts["t320-0"]["stale"])
            self.assertIn("romm", hosts["t320-0"]["data"]["podman"])
        empty = sample_data()[:2]
        empty[1]["value"][1] = "0"
        fresh = sync.sample(empty, self.hosts, 1000)
        result = sync.merge(self.graph, self.graph, sync.graph(self.design, fresh, self.links))
        self.assertFalse(result["edges"])
        self.assertFalse(any(n["label"] == "romm" for n in result["nodes"]))

    def test_edits_across_restart(self):
        current = copy.deepcopy(self.graph)
        manual = {"id": str(uuid4()), "type": "text", "label": "Review VLAN"}
        current["nodes"].append(manual)
        card = next(n for n in current["nodes"] if n["label"] == "romm")
        card.update(notes="keep", pos_x=80)
        card["properties"].append(sync.prop("Asset", "personal"))
        data = sample_data()
        for row in data[2:]:
            row["metric"]["state"] = "exited"
        after = sync.graph(self.design, sync.sample(data, self.hosts, 1000), self.links)
        merged = sync.merge(current, self.graph, after)
        self.assertIn(manual, merged["nodes"])
        new = next(n for n in merged["nodes"] if n["id"] == card["id"])
        self.assertEqual((new["notes"], new["pos_x"]), ("keep", 80))
        self.assertEqual([p["value"] for p in new["properties"]][::4], ["exited", "personal"])
        self.assertEqual(sync.merge(merged, after, after), merged)

    def test_concurrent_save(self):
        def changing_api(path):
            self.assertEqual(path, "/canvas?design_id=" + self.design)
            return dict(nodes=[], edges=[], viewport=dict(revision=str(uuid4())))
        with self.assertRaisesRegex(RuntimeError, "changed"):
            sync.sync(dict(design=self.design), changing_api, self.hosts, self.links)


if __name__ == "__main__":
    unittest.main()
