"""Run with python3 -B apps/media/bootstrap/admin_test.py."""
import json
import os
import sqlite3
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
            self.assertEqual(admin._manager_auth("sonarr", False, offline), original)

    def test_qt_formats(self):
        for section, key in (("Preferences", "WebUI\\LocalHostAuth"), ("WebUI", "LocalHostAuth")):
            initial = f"[{section}]\nPassword=keep\n[Other]\nKey=keep\n"
            offline = admin._loopback(initial, True)
            self.assertIn(key + "=false", offline)
            self.assertEqual(admin._loopback(offline, True), offline)
            self.assertEqual(admin._loopback(offline, False), offline.replace("=false", "=true"))
            self.assertEqual(offline.replace(key + "=false\n", ""), initial)

    def test_tdarr_existing_users(self):
        db = self.base / "tdarr-server/Tdarr/DB2/SQL/database.db"
        db.parent.mkdir(parents=True)
        with sqlite3.connect(db) as conn:
            conn.execute("CREATE TABLE usersjsondb(id INTEGER)")
            original = '{"auth":true,"seededApiKey":"keep"}'
            offline = admin._tdarr(original, True)
            self.assertEqual(admin._tdarr(offline, True), offline)
            self.assertEqual(json.loads(admin._tdarr(offline, False)), json.loads(original))
            conn.execute("INSERT INTO usersjsondb VALUES (1)")
        with self.assertRaises(RuntimeError):
            admin._tdarr(original, True)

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
