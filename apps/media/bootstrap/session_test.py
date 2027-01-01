"""Offline grant, token isolation, and credential persistence tests."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import bindings
import broker
import common


class Sessions(unittest.TestCase):
    def setUp(self):
        state = tempfile.TemporaryDirectory()
        self.addCleanup(state.cleanup)
        self.enterContext(patch.object(common, "STATE", Path(state.name)))

    def test_grants(self):
        grants = {"jellyfin": "media"}
        headers = {"X-Arbor-App": "jellyfin", "X-Arbor-Username": "akadmin",
                   "X-Arbor-Groups": "authentik Admins|arbor-media-extra", "X-Arbor-Uid": "u1"}
        with self.assertRaises(PermissionError):
            broker.identity(headers, grants)
        headers["X-Arbor-Groups"] = "arbor-media"
        self.assertFalse(broker.identity(headers, grants)[-1])
        headers["X-Arbor-Groups"] += "|authentik Admins|arbor-media-admins"
        self.assertTrue(broker.identity(headers, grants)[-1])
        for key in headers:
            with self.assertRaises(PermissionError):
                broker.identity({k: v for k, v in headers.items() if k != key}, grants)

    def test_account_change_and_demotions(self):
        bindings.remember("jellyfin", "first", True, {"AccessToken": "issued"})
        for headers in [{"X-Arbor-Authorization": 'MediaBrowser Token="issued"'},
                        {"X-Arbor-Emby": 'MediaBrowser Token="issued"'},
                        {"X-Arbor-Token": "issued"},
                        {"X-Arbor-Original-URI": "/videos?api_key=issued"}]:
            bindings.check(headers, "jellyfin", "first", True)
            for uid, admin in [("first", False), ("second", True)]:
                with self.assertRaises(PermissionError):
                    bindings.check(headers, "jellyfin", uid, admin)
        bindings.remember("kavita", "first", True, {"user": {"token": "jwt"}})
        with self.assertRaises(PermissionError):
            bindings.check({"X-Arbor-Authorization": "Bearer jwt"}, "kavita", "second", True)

    def test_cookie_rotation(self):
        bindings.remember("audiobookshelf", "first", False,
                          {"_access_cookie": "access", "_refresh_cookie": "refresh"})
        headers = {"X-Arbor-Access": "access", "X-Arbor-Refresh": "refresh"}
        for uid in ("first", "second"):
            self.assertEqual(bool(bindings.check(headers, "audiobookshelf", uid, False)), uid == "first")

    def test_abs_refresh(self):
        headers = {"X-Arbor-Refresh-Header": "first-refresh"}
        bindings.remember("audiobookshelf", "u1", True, {"_refresh_cookie": "first-refresh"})
        with patch.object(common, "request") as req:
            for user, role in [("u1", False), ("u2", True)]:
                with self.assertRaises(PermissionError):
                    bindings.refresh_abs(headers, user, role)
            req.assert_not_called()
            req.return_value = (200, {"user": {"accessToken": "next", "refreshToken": "new"}}, {})
            bindings.refresh_abs(headers, "u1", True)
            for token in ("next", "new"):
                with self.assertRaises(PermissionError):
                    bindings.check({"X-Arbor-Authorization": "Bearer " + token}, "audiobookshelf", "u2", True)

    def test_secrets(self):
        first = common.secret("first")
        self.assertEqual(common.secret("first"), first)
        self.assertNotEqual(common.secret("another"), first)
        with self.assertRaises(ValueError):
            common.secret("../other")
        (common.STATE / "first").chmod(0o644)
        with self.assertRaises(RuntimeError):
            common.secret("first")


if __name__ == "__main__":
    unittest.main()
