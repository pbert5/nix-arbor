"""Run with python3 -B apps/media/bootstrap/lib_settings_test.py."""

import unittest
from unittest.mock import Mock, call, patch

import lib_settings as settings


class LibrarySettings(unittest.TestCase):
    def setUp(self):
        self.jellyfin = {
            "EnableFolderView": False,
            "EnableGroupingMoviesIntoCollections": False,
            "EnableGroupingShowsIntoCollections": False,
            "DisplaySpecialsWithinSeasons": True,
            "MinResumeDurationSeconds": 300,
        }
        self.kavita = {"coverImageSize": 1, "pdfRenderResolution": 1}
        self.abs = {"homeBookshelfView": 1, "bookshelfView": 1, "sortingIgnorePrefix": False}
        self.seerr = {"hideAvailable": False, "hideBlocklisted": False, "hideRequested": False}
        self.clients = {
            "jellyfin": Mock(return_value={**self.jellyfin, "ServerName": "local"}),
            "kavita": Mock(return_value={**self.kavita, "oidcConfig": {"enabled": False}}),
            "audiobookshelf": Mock(return_value={
                "user": {"token": "private"},
                "serverSettings": {**self.abs, "allowedOrigins": ["local"]},
            }),
        }
        self.enterContext(patch.object(settings.libraries, "management", self.clients.__getitem__))
        self.enterContext(patch.object(settings.requests_stack, "_owner", return_value="cookie"))
        self.requests = self.enterContext(patch.object(
            settings.requests_stack, "_seerr", return_value=({**self.seerr, "apiKey": "private"}, {})
        ))

    def test_capture_and_noop(self):
        desired = settings.capture()
        self.assertEqual(desired, {
            "jellyfin": self.jellyfin, "kavita": self.kavita,
            "audiobookshelf": self.abs, "seerr": self.seerr,
        })
        settings.apply(desired)
        for app, read in (
            ("jellyfin", call("/System/Configuration")),
            ("kavita", call("/api/settings")),
            ("audiobookshelf", call("/api/authorize", {})),
        ):
            self.assertEqual(self.clients[app].call_args_list, [read, read])
        self.assertEqual(self.requests.call_args_list, [call("GET", "/settings/main", cookie="cookie")] * 2)

    def test_preserve_unmanaged_fields_in_full_updates(self):
        settings.apply({
            "jellyfin": {**self.jellyfin, "EnableFolderView": True},
            "kavita": {**self.kavita, "coverImageSize": 3},
        })
        self.clients["jellyfin"].assert_called_with(
            "/System/Configuration", {**self.jellyfin, "EnableFolderView": True, "ServerName": "local"}
        )
        self.clients["kavita"].assert_called_with(
            "/api/settings", {**self.kavita, "coverImageSize": 3, "oidcConfig": {"enabled": False}}
        )
        self.clients["audiobookshelf"].assert_not_called()
        self.requests.assert_not_called()

    def test_partial_updates_send_only_changed_preferences(self):
        settings.apply({
            "seerr": {**self.seerr, "hideRequested": True},
            "audiobookshelf": {**self.abs, "bookshelfView": 0},
        })
        self.clients["audiobookshelf"].assert_called_with("/api/settings", {"bookshelfView": 0}, "PATCH")
        self.requests.assert_called_with("POST", "/settings/main", {"hideRequested": True}, "cookie")

    def test_missing_native_field_stops_before_write(self):
        del self.clients["kavita"].return_value["pdfRenderResolution"]
        with self.assertRaises(KeyError):
            settings.apply({"kavita": {**self.kavita, "coverImageSize": 3}})
        self.clients["kavita"].assert_called_once_with("/api/settings")


if __name__ == "__main__":
    unittest.main()
