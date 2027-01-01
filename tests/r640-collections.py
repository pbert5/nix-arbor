"""Run as a normal user with unshare --user --map-auto --map-root-user python3 -B tests/r640-collections.py."""

import os
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "config/machines/r640-0"))
from prepare_collections import FLAGS, KINDS, prepare


class Collections(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.mount = Path(tmp.name)
        self.media = self.mount / "arbor-media"
        self.fd = os.open(self.mount, FLAGS)
        self.addCleanup(os.close, self.fd)
        self.device = self.mount.stat().st_dev

    def test_setup_and_restart(self):
        unrelated = self.mount / "old"
        unrelated.write_text("untouched")
        prepare(self.fd, self.device, 1000)
        os.chmod(self.mount, 0o755)
        os.seteuid(1000)
        try:
            for section in ("imports", "library"):
                for kind in KINDS:
                    (self.media / section / kind / "sample").touch()
        finally:
            os.seteuid(0)
        prepare(self.fd, self.device, 1000)
        self.assertEqual(len(list(self.media.glob("*/*/sample"))), 12)
        self.assertEqual(unrelated.read_text(), "untouched")

    def test_wrong_device(self):
        with self.assertRaises(ValueError):
            prepare(self.fd, self.device + 1, 1000)
        self.assertFalse(self.media.exists())

    def test_collision_and_link(self):
        self.media.mkdir()
        with self.assertRaises(FileNotFoundError):
            prepare(self.fd, self.device, 1000)
        self.media.rmdir()
        self.media.symlink_to(self.mount)
        with self.assertRaises(NotADirectoryError):
            prepare(self.fd, self.device, 1000)
        self.assertFalse((self.mount / "imports").exists())

    def test_replaced_leaf(self):
        prepare(self.fd, self.device, 1000)
        leaf = self.media / "library/movies"
        os.chown(leaf, 0, 0)
        with self.assertRaises(ValueError):
            prepare(self.fd, self.device, 1000)
        leaf.rmdir()
        leaf.symlink_to(self.mount)
        with self.assertRaises(NotADirectoryError):
            prepare(self.fd, self.device, 1000)


if __name__ == "__main__":
    unittest.main()
