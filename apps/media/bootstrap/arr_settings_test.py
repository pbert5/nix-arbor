"""Run with python3 -B apps/media/bootstrap/arr_settings_test.py."""
import unittest
from unittest.mock import patch

import arr_settings


class ArrSettingsTest(unittest.TestCase):
    def setUp(self):
        self.enterContext(patch("admin._manager_headers", create=True,
                                side_effect=lambda app: {"X-Api-Key": app}))
        self.request = self.enterContext(patch("common.request"))
        self.read = self.enterContext(patch("admin.request", side_effect=self.get))

    def get(self, app, method, path, headers):
        self.assertEqual(method, "GET")
        self.assertEqual(headers, {"X-Api-Key": app})
        version = "v1" if app in ("lidarr", "prowlarr") else "v3"
        self.assertTrue(path.startswith(f"/api/{version}/config/"))
        fields = {
            "ui": dict(theme="auto", firstDayOfWeek=0, enableColorImpairedMode=False,
                       showRelativeDates=True),
            "naming": dict(replaceIllegalCharacters=True, renameEpisodes=False,
                           renameMovies=False, renameScenes=False, renameTracks=False),
            "mediamanagement": dict(enableMediaInfo=True, copyUsingHardlinks=True),
        }
        return 200, dict(id=1, unmanaged="keep", **fields[path.split("/")[-1]]), {}

    def test_export_and_noop(self):
        captured = arr_settings.capture()
        self.assertEqual(self.read.call_count, 13)
        self.assertEqual(captured.keys(), arr_settings.SCHEMA.keys())
        for app, values in captured.items():
            self.assertEqual(values.keys(), arr_settings.SCHEMA[app].keys())
            self.assertNotIn("unmanaged", values)
            self.assertNotIn("id", values)
        self.assertNotIn("renameMovies", captured["sonarr"])
        self.assertNotIn("renameScenes", captured["radarr"])
        arr_settings.apply(captured)
        self.request.assert_not_called()

    def test_only_changed_resource_is_replaced(self):
        desired = arr_settings.capture()["whisparr"]
        desired["renameScenes"] = True
        self.request.return_value = (200, {}, {})
        arr_settings.apply({"whisparr": desired})
        self.request.assert_called_once_with(
            "whisparr", "PUT", "/api/v3/config/naming/1",
            dict(id=1, unmanaged="keep", replaceIllegalCharacters=True, renameEpisodes=False,
                 renameMovies=False, renameScenes=True, renameTracks=False),
            {"X-Api-Key": "whisparr"},
        )

    def test_invalid_resource_stops_before_put(self):
        desired = arr_settings.capture()["prowlarr"]
        self.read.side_effect = None
        for body in ({"id": 1}, dict(desired, id=2), "unexpected"):
            self.read.return_value = (200, body, {})
            with self.assertRaises(RuntimeError):
                arr_settings.apply({"prowlarr": desired})
        self.request.assert_not_called()

    def test_update_error_omits_payload(self):
        desired = arr_settings.capture()["prowlarr"]
        desired["theme"] = "dark"
        self.request.return_value = (400, "private response", {})
        with self.assertRaisesRegex(RuntimeError, "^prowlarr: ui update returned HTTP 400$"):
            arr_settings.apply({"prowlarr": desired})


if __name__ == "__main__":
    unittest.main()
