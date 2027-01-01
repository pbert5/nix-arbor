"""Run with python3 -B apps/media/bootstrap/queue_settings_test.py."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.parse import parse_qsl

import admin
import common
import queue_settings as queues


class QueueSettingsTest(unittest.TestCase):
    def setUp(self):
        state = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(admin, "STATE", state))
        self.baz = state / "bazarr/config/config.yaml"
        self.baz.parent.mkdir(parents=True)
        self.baz.write_text(f"other:\n  apikey: {'c'*32}\nauth:\n  apikey: {'a'*32}\n")
        self.writes = []
        self.enterContext(patch.object(common, "request", self.request))

    def request(self, app, method, path, data, headers):
        fields = dict(parse_qsl(data)) if data else {}
        if method == "POST":
            self.assertEqual(headers["Content-Type"], "application/x-www-form-urlencoded")
            self.writes.append((app, path, fields.copy()))
        if app in admin.QUEUES:
            if method == "GET":
                self.assertEqual(path, "/api/v2/app/preferences")
                return 200, {**dict.fromkeys(queues.SCHEMA[app], True),
                             "refresh_interval": 1500, "web_ui_api_key": "secret"}, {}
            return 200, "", {}
        if app == "bazarr":
            self.assertEqual(headers["X-API-KEY"], "a"*32)
            self.assertEqual(path, "/api/system/settings")
            if method == "GET":
                return 200, {"general": {"theme": "auto", "page_size": 25, "debug": False}}, {}
            return 204, "", {}
        self.fail("unexpected service")

    def test_capture_and_noop(self):
        desired = queues.capture()
        self.assertEqual(set(desired), {"qbittorrent", "privatequeue", "bazarr"})
        self.assertNotIn("secret", json.dumps(desired))
        self.assertNotIn("debug", desired["bazarr"])
        queues.apply(desired)
        self.assertEqual(self.writes, [])

    def test_write_only_changed_fields(self):
        desired = queues.capture()
        desired["privatequeue"]["refresh_interval"] = 2500
        desired["bazarr"]["page_size"] = 100
        queues.apply(desired)
        self.assertCountEqual(self.writes, [
            ("privatequeue", "/api/v2/app/setPreferences", {"json": json.dumps({"refresh_interval": 2500})}),
            ("bazarr", "/api/system/settings", {"settings-general-page_size": "100"}),
        ])

    def test_fail_closed_on_bad_credentials_or_api_error(self):
        self.baz.write_text(f"other:\n  apikey: {'c'*32}\n")
        with self.assertRaisesRegex(RuntimeError, "missing or ambiguous"):
            queues.capture()
        with patch.object(common, "request", return_value=(403, "secret", {})):
            with self.assertRaisesRegex(RuntimeError, "^qbittorrent: preferences API returned HTTP 403$"):
                queues.capture()
        self.assertEqual(self.writes, [])


if __name__ == "__main__":
    unittest.main()
