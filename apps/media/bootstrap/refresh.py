"""Coalesce imports and retry failed local Jellyfin scans on the next pass."""
from pathlib import Path

from libraries import management


def refresh(changed, scanned):
    if not changed.exists():
        return
    stamp = str(changed.lstat().st_mtime_ns)
    if scanned.exists() and scanned.read_text() == stamp:
        return
    management("jellyfin")("/Library/Refresh", {})
    scanned.write_text(stamp)


if __name__ == "__main__":
    refresh(Path("/var/lib/arbor-media-import-public/changed"),
            Path("/var/lib/arbor-media-refresh/scanned"))
