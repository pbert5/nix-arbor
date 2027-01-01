"""No root, ZFS or app data needed for directory boundary tests."""
import os
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch

import imports


class Imports(unittest.TestCase):
    def setUp(self):
        self.pool = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.media = self.pool / "arbor-media"
        (self.media / "public/library").mkdir(parents=True)
        (self.media / "private").mkdir()
        self.enterContext(patch.object(imports.pwd, "getpwnam", return_value=SimpleNamespace(pw_uid=123)))
        self.entries = {}

    def test_operator_can_browse_and_drop_without_private_library_access(self):
        # Simulate the ownership seen by root while keeping every real path
        # and descriptor open, including no-follow and same-device checks.
        original = os.fstat
        owners = {}

        def stat(fd):
            info = original(fd)
            path = Path(os.readlink(f"/proc/self/fd/{fd}"))
            owner = owners.get(path, {
                self.media / "public": 34760, self.media / "public/library": 34760,
                self.media / "private": 34761,
            }.get(path, 0))
            return SimpleNamespace(st_dev=info.st_dev, st_mode=info.st_mode, st_uid=owner)

        def chown(fd, uid, gid):
            self.assertEqual(uid, gid)
            owners[Path(os.readlink(f"/proc/self/fd/{fd}"))] = uid

        def grant(fd, acl):
            self.entries[Path(os.readlink(f"/proc/self/fd/{fd}"))] = acl

        with patch.object(os, "fstat", stat), patch.object(os, "fchown", chown), patch.object(imports, "grant", grant):
            imports.provision(self.pool)
            existing = self.media / "public/imports/movies/existing"
            existing.write_text("keep")
            imports.provision(self.pool)
            self.assertEqual(existing.read_text(), "keep")
            self.assertEqual(owners[self.media / "private/imports"], 34761)
            self.assertEqual({path for path, rule in self.entries.items() if "u:123:rwx" in rule},
                             {self.media / "public" / tree / kind
                              for tree in ("imports", "library") for kind in imports.CATEGORIES}
                             | {self.media / "public/imports/inbox", self.media / "drop/private"})
            self.assertIn("u:123:r-x", self.entries[self.media])
            self.assertTrue((self.media / "drop/movies").samefile(self.media / "public/imports/movies"))
            self.assertEqual(os.readlink(self.media / "drop/roms"), "/fast/GameLibrary/incoming/manual")
            self.assertFalse(any(path.is_relative_to(self.media / "private") for path in self.entries))

    def test_symlink_and_foreign_owner_are_rejected(self):
        parent = os.open(self.pool, imports.FLAGS)
        self.addCleanup(os.close, parent)
        (self.pool / "redirect").symlink_to(self.media)
        with self.assertRaises(OSError), imports.directory(parent, "redirect", os.getuid()):
            self.fail("followed a symlink")
        with self.assertRaises(RuntimeError), imports.directory(parent, "arbor-media", os.getuid() + 1):
            self.fail("accepted unexpected owner")


if __name__ == "__main__":
    unittest.main()
