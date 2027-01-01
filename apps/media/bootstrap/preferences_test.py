"""Exercise the checked-in settings as a restore contract without live credentials."""
import copy
import io
import json
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest.mock import patch

import admin
import file_settings
import preferences as prefs


class Preferences(unittest.TestCase):
    def setUp(self):
        self.source = prefs.SOURCE.read_text()
        self.settings = prefs.decode(self.source)
        self.output = self.enterContext(redirect_stdout(io.StringIO()))

    def test_closed_format(self):
        self.assertEqual(prefs.encode(self.settings), self.source)
        self.assertEqual(len(self.settings), 17)
        for key, value in (("token", "sensitive"), ("theme", "sensitive"),
                           ("firstDayOfWeek", True), ("firstDayOfWeek", 40),
                           ("showRelativeDates", 1)):
            unsafe = copy.deepcopy(self.settings)
            unsafe["radarr"][key] = value
            with self.assertRaises(prefs.Invalid) as exc:
                prefs.local("config-export", json.dumps({"version": 1, "apps": unsafe}))
            self.assertNotIn("sensitive", str(exc.exception))
        with self.assertRaises(prefs.Invalid):
            prefs.decode(self.source.replace('"version": 1', '"version": 1, "version": 1'))
        self.assertEqual(self.output.getvalue(), "")

    def test_worktree_capture_and_diff(self):
        directory = self.enterContext(tempfile.TemporaryDirectory())
        target = Path(directory) / "preferences.json"
        target.write_text(self.source)
        self.enterContext(patch.object(prefs, "SOURCE", target))
        value = self.settings["radarr"]["showRelativeDates"]
        self.settings["radarr"]["showRelativeDates"] = not value
        snapshot = prefs.encode(self.settings)
        with self.assertRaises(SystemExit) as exc:
            prefs.local("config-diff", snapshot)
        self.assertEqual(exc.exception.code, 1)
        self.assertIn("showRelativeDates", self.output.getvalue())
        with patch("subprocess.check_output", return_value=b"M"):
            with self.assertRaises(prefs.Invalid):
                prefs.local("config-capture", snapshot)
        self.assertEqual(target.read_text(), self.source)
        with patch("subprocess.check_output", return_value=b""):
            prefs.local("config-capture", snapshot)
        self.assertEqual(target.read_text(), snapshot)
        prefs.local("config-diff", snapshot)

    def test_reconcile_drift_and_failed_readback(self):
        calls = []
        native = copy.deepcopy(self.settings)
        for module in prefs.ADAPTERS:
            def capture(mod=module):
                return {app: native[app] for app in mod.SCHEMA}
            def apply(changes):
                calls.extend(changes)
                native.update(copy.deepcopy(changes))
            self.enterContext(patch.object(module, "capture", capture))
            self.enterContext(patch.object(module, "apply", apply))
        self.assertFalse(prefs.reconcile(self.settings))
        self.assertEqual(calls, [])
        native["tautulli"]["date_format"] = "custom"
        native["privatequeue"]["refresh_interval"] = 900
        with self.assertRaises(prefs.Invalid):
            prefs.read(file_settings)
        self.assertTrue(prefs.reconcile(self.settings))
        self.assertFalse(prefs.reconcile(self.settings, restarted=True))
        self.assertEqual(calls, ["tautulli", "privatequeue"])
        native["jellyfin"]["EnableFolderView"] = not native["jellyfin"]["EnableFolderView"]
        with patch.object(prefs.lib_settings, "apply"):
            with self.assertRaises(prefs.Invalid):
                prefs.reconcile(self.settings)

    def test_intermediate_symlink_rejected(self):
        root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(admin, "STATE", root))
        (root / "plex").mkdir()
        (root / "other/config").mkdir(parents=True)
        (root / "plex/Library").symlink_to(root / "other")
        with self.assertRaises(OSError):
            admin._edit("plex", "Library/config/settings.xml", lambda data: data)

    def test_kometa_inline_and_missing_order(self):
        order = {"run_order": "metadata,operations,collections,overlays"}
        for settings in ("settings: {}", "settings:\n  cache: true",
                         "settings: {run_order: [operations, metadata, collections, overlays]}",
                         "libraries: {}"):
            text = settings + "\nplex:\n  token: keep\n"
            self.assertEqual(file_settings.kometa(text, None)["run_order"], ",".join(file_settings.STEPS))
            result = file_settings.kometa(text, order)
            self.assertIn("token: keep", result)
            self.assertEqual(file_settings.kometa(result, None), order)

    def test_file_roundtrip_preserves_unmanaged_values(self):
        ini = "[General]\n" + "".join(
            f"{k} = {int(v) if isinstance(v, bool) else v}\n"
            for k, v in self.settings["tautulli"].items())
        for app, text, field, value in (
            ("plex", '<Preferences MachineIdentifier="keep"/>', "TranscoderQuality", "2"),
            ("kometa", "settings:\n  run_order:\n" +
             "".join("    - " + step + "\n" for step in file_settings.STEPS) +
             "plex:\n  token: keep\n", "run_order", "metadata,operations,collections,overlays"),
            ("tdarr", '{"logLevel":"INFO","maxLogSizeMB":10,"authSecretKey":"keep"}', "maxLogSizeMB", 20),
            ("sabnzbd", "[misc]\nweb_color = Auto\nqueue_limit = 20\nhistory_limit = 10\napi_key = keep\n",
             "queue_limit", 30),
            ("tautulli", ini + "[Advanced]\napi_key = keep\n", "home_refresh_interval", 17),
        ):
            original = file_settings.transform(app, text)
            desired = original | {field: value}
            result = file_settings.transform(app, text, desired)
            self.assertIn("keep", result)
            self.assertEqual(file_settings.transform(app, result), desired)
            restored = file_settings.transform(app, result, original)
            self.assertEqual(file_settings.transform(app, restored), original)


if __name__ == "__main__":
    unittest.main()
