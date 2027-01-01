"""Run with python3 -B apps/media/bootstrap/admin_test.py."""
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import admin


class AdminTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        for field in ("RELEASE", "STATE"):
            self.enterContext(patch.object(admin, field, self.base))

    def test_native_auth_is_restored(self):
        for method in ("None", "Forms", "Basic"):
            original = (f"<Config><AuthenticationMethod>{method}</AuthenticationMethod>"
                        "<ApiKey>keep</ApiKey><!-- preserve --></Config>")
            offline = admin._manager_auth("sonarr", True, original)
            self.assertIn(">External<", offline)
            self.assertEqual(admin._manager_auth("sonarr", True, offline), offline)
            self.assertEqual(admin._manager_auth("sonarr", False, offline),
                             original.replace(">None<", ">Forms<"))
        fresh = admin._manager_auth("radarr", True, None)
        self.assertIn(">Forms<", admin._manager_auth("radarr", False, fresh))

    def test_qt_formats(self):
        for section, key in (("Preferences", "WebUI\\LocalHostAuth"), ("WebUI", "LocalHostAuth")):
            initial = f"[{section}]\nPassword=keep\n[Other]\nKey=keep\n"
            offline = admin._loopback(initial, True)
            self.assertIn(key + "=false", offline)
            self.assertEqual(admin._loopback(offline, True), offline)
            self.assertEqual(admin._loopback(offline, False), offline.replace("=false", "=true"))
            self.assertEqual(offline.replace(key + "=false\n", ""), initial)

    def test_tdarr_native_auth(self):
        original = '{"auth":false,"seededApiKey":"keep"}'
        native = admin._tdarr_auth(original)
        self.assertEqual(admin._tdarr_auth(native), native)
        self.assertEqual(json.loads(native), {"auth": True, "seededApiKey": "keep"})

    @patch("admin.request")
    def test_tdarr_existing_users(self, request):
        self.enterContext(patch.object(admin.common, "STATE", self.base))
        request.return_value = (401, {"setupAdmin": False}, {})
        with self.assertRaises(RuntimeError):
            admin._provision_tdarr()
        request.assert_called_once_with("tdarr", "GET", admin.TDARR_VERIFY)
        self.assertFalse((self.base / "tdarr-admin").exists())

    @patch("admin.request")
    def test_tdarr_registration_and_login(self, request):
        self.enterContext(patch.object(admin.common, "STATE", self.base))
        request.side_effect = [
            (401, {"setupAdmin": True}, {}), (201, {}, {}),
            (200, {"token": "one"}, {}), (200, {"roles": ["admin"], "localAuth": True}, {}),
            (200, {"token": "two"}, {}), (200, {"roles": [], "localAuth": True}, {}),
        ]
        admin._provision_tdarr()
        self.assertEqual(request.call_args_list[1].args[3], request.call_args_list[2].args[3])
        with self.assertRaises(RuntimeError):
            admin.tdarr_session()

    @patch("admin.subprocess.run")
    def test_unchanged_config_and_symlinks(self, stop):
        path = self.base / "sonarr" / "config.xml"
        path.parent.mkdir()
        path.write_text(admin._manager_auth("sonarr", True, None))
        transform = lambda xml: admin._manager_auth("sonarr", True, xml)
        admin._edit("sonarr", "config.xml", transform)
        path.unlink()
        path.symlink_to("/dev/null")
        with self.assertRaises(OSError):
            admin._edit("sonarr", "config.xml", transform)
        stop.assert_not_called()

    @patch("admin.request")
    def test_recyclarr_reuses_and_renews_session(self, request):
        self.enterContext(patch.dict(os.environ, CREDENTIALS_DIRECTORY=str(self.base)))
        self.enterContext(patch.object(admin, "_cookie", None))
        self.enterContext(patch.object(admin, "_checked", 0))
        (self.base / "recyclarr-password").write_text("test")
        request.side_effect = [
            (200, {"username": "admin"}, {"Set-Cookie": "recyclarr_session=one; HttpOnly"}),
            (401, {}, {}),
            (200, {"username": "admin"}, {"Set-Cookie": "recyclarr_session=two; HttpOnly"}),
        ]
        self.assertEqual(admin.recyclarr_cookie(), "recyclarr_session=one")
        self.assertEqual(admin.recyclarr_cookie(), "recyclarr_session=one")
        admin._checked -= 30
        self.assertEqual(admin.recyclarr_cookie(), "recyclarr_session=two")
        self.assertEqual(request.call_count, 3)


if __name__ == "__main__":
    unittest.main()
