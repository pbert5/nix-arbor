import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import refresh
import sort_inbox as inbox


class Sort(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.enterContext(patch.object(inbox, "grant"))
        for kind in (*inbox.CATEGORIES, "inbox"):
            (self.root / "public/imports" / kind).mkdir(parents=True)
            if kind != "inbox":
                (self.root / "public/library" / kind).mkdir(parents=True)
        for path in ("drop/private", "private/imports", "private/library",
                     "incoming/manual/gba", "roms/gba"):
            (self.root / path).mkdir(parents=True)
        self.src = self.root / "public/imports"
        self.dst = self.root / "public/library"

    def run_sort(self, domain="public", cutoff=1e12):
        return inbox.process(self.root, domain, cutoff)["moved"]

    def test_routes_and_quiet_period(self):
        cases = {
            "inbox/Show.Name.S01E02.mkv": "tv/Show Name/Season 01/Show.Name.S01E02.mkv",
            "inbox/Film (2020).mp4": "movies/Film (2020)/Film (2020).mp4",
            "inbox/Film (2020).en.srt": "movies/Film (2020)/Film (2020).en.srt",
            "movies/The.Fly.en.srt": "movies/The.Fly/The.Fly.en.srt",
            "movies/The.Fly.mkv": "movies/The.Fly/The.Fly.mkv",
            "tv/Series/Season 01/episode.mp4": "tv/Series/Season 01/episode.mp4",
            "music/Artist/Album/song.flac": "music/Artist/Album/song.flac",
            "audiobooks/Author/book.m4b": "audiobooks/Author/book.m4b",
            "books/Author/book.epub": "books/Author/book.epub",
            "podcasts/Show/audio.mp3": "podcasts/Show/audio.mp3",
        }
        for name in cases:
            path = self.src / name
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_text(name)
        self.assertEqual(self.run_sort(cutoff=0), 0)
        self.assertEqual(self.run_sort(), len(cases))
        self.assertEqual(self.run_sort(), 0)
        for name, dest in cases.items():
            self.assertEqual((self.dst / dest).read_text(), name)
            self.assertFalse((self.src / name).exists())

    def test_subtitle_after_video(self):
        (self.src / "inbox/The.Fly.mkv").write_text("video")
        self.assertEqual(self.run_sort(), 1)
        (self.src / "inbox/The.Fly.en.srt").write_text("subs")
        self.assertEqual(self.run_sort(), 1)
        self.assertEqual((self.dst / "movies/The.Fly/The.Fly.en.srt").read_text(), "subs")

    def test_no_overwrite_and_no_partial_uploads(self):
        for name in ("inbox/movie.mp4.part", "inbox/.tmp.mp4", "inbox/test.sh",
                     "tv/unknown.mkv", "inbox/.hidden/movie.mp4", "inbox/x.partial/x.mp4"):
            path = self.src / name
            path.parent.mkdir(exist_ok=True, parents=True)
            path.write_text("not ready")
        path = self.src / "movies/Example.mkv"
        with path.open("w") as writer:
            writer.write("first")
            writer.flush()
            self.assertEqual(self.run_sort(), 0)
        self.assertEqual(self.run_sort(), 1)
        path.write_text("second")
        self.assertEqual(self.run_sort(), 0)
        self.assertEqual(path.read_text(), "second")
        self.assertEqual((self.dst / "movies/Example/Example.mkv").read_text(), "first")

    def test_boundaries(self):
        outside = self.root / "outside"
        outside.mkdir()
        (outside / "A.mp4").write_text("other")
        (self.src / "movies/subdir").symlink_to(outside)
        (self.src / "movies/symlink.mp4").symlink_to(outside / "A.mp4")
        os.link(outside / "A.mp4", self.src / "movies/hard.mp4")
        (self.dst / "movies/bad").symlink_to(outside)
        (self.src / "movies/bad.mp4").write_text("bad")
        (self.root / "drop/private/Test.mp4").write_text("private")
        (self.root / "incoming/manual/gba/Example.gba").write_text("game")
        (self.root / "incoming/manual/Loose.gba").write_text("loose")
        (self.root / "incoming/manual/unknown").mkdir()
        (self.root / "incoming/manual/unknown/Unknown.gba").write_text("unknown")
        self.assertEqual(self.run_sort(), 0)
        self.assertFalse((outside / "bad.mp4").exists())
        self.assertEqual(self.run_sort("private"), 1)
        self.assertEqual((self.root / "private/library/Test/Test.mp4").read_text(), "private")
        self.assertEqual(self.run_sort("roms"), 1)
        self.assertEqual((self.root / "roms/gba/Example.gba").read_text(), "game")
        self.assertFalse((self.root / "roms/unknown").exists())

    def test_refresh_retries_then_coalesces(self):
        changed, scanned = self.root / "changed", self.root / "scanned"
        with patch.object(refresh, "management") as login:
            refresh.refresh(changed, scanned)
            login.assert_not_called()
            changed.touch()
            login.return_value.side_effect = [RuntimeError(), None]
            with self.assertRaises(RuntimeError):
                refresh.refresh(changed, scanned)
            refresh.refresh(changed, scanned)
            refresh.refresh(changed, scanned)
            self.assertEqual(login.call_count, 2)


if __name__ == "__main__":
    unittest.main()
