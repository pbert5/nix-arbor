"""Move completed local uploads within a single pool. Never follow or replace links."""
import ctypes
import errno
import fcntl
import os
import re
import signal
import stat
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

from imports import CATEGORIES, HOUSEHOLD, grant

VIDEO = set("mkv mp4 m4v avi mov mpg mpeg webm ts m2ts wmv flv ogv".split())
AUDIO = set("mp3 m4a m4b flac ogg opus wav wma aac alac aiff".split())
BOOK = {"pdf", "epub"}
SUBS = {"srt", "ass", "ssa", "vtt", "sub", "idx"}
ROMS = set(("zip 7z chd iso cso cue bin img gdi m3u rom nes sfc smc gbc gb gba nds 3ds cia "
            "n64 v64 z64 gen md sms gg pce a26 a52 a78 lynx lnx jag wud wux rvz wbfs "
            "gcm nsp xci pbp ecm adf d64 t64 tap prg").split())
EPISODE = re.compile(r"^(.+?)[ ._-]+s(\d{1,3})e\d{1,4}(?!\d)", re.I)
PLATFORM = re.compile(r"[a-z0-9][a-z0-9-]*")
LIBC = ctypes.CDLL(None, use_errno=True)
RENAME_NOREPLACE = 1
SETTLE = 90


def has_video(library, kind, stem):
    # A sidecar may finish a minute later than its movie. Look only inside
    # that title's destination, never perform a full library search.
    if library is None or not stem or stem.startswith("."):
        return False
    path = route(kind, (stem + ".mp4",))
    if path:
        try:
            with directory(library, path[:-1]) as target:
                return any(name.rpartition(".")[0] == stem and name.rpartition(".")[2].lower() in VIDEO
                           for name in os.listdir(target))
        except FileNotFoundError:
            pass
    return False


def route(kind, parts, video_stems=(), library=None):
    *folders, name = parts
    stem, _, ext = name.rpartition(".")
    ext = ext.lower()
    if not stem or any(p.startswith(".") or p.lower().endswith((".partial", ".part", ".tmp"))
                       for p in parts):
        return
    if kind == "roms":
        if folders and PLATFORM.fullmatch(folders[0]) and ext in ROMS:
            return parts
        return
    if kind in ("music", "audiobooks", "podcasts", "books"):
        if ext in (BOOK if kind == "books" else AUDIO):
            return (kind, *(folders or [stem]), name)
        return
    if ext not in VIDEO | SUBS:
        return
    if ext in SUBS and not folders:
        # Match the longest real sibling title before removing language or
        # accessibility suffixes. "The.Fly.en.srt" belongs to "The.Fly".
        while stem not in video_stems and not has_video(library, kind, stem):
            stem, separator, _ = stem.rpartition(".")
            if not separator:
                return
    episode = EPISODE.match(stem)
    if kind == "inbox":
        kind = "tv" if episode else "movies"
    if kind == "tv" and not folders:
        if not episode:
            return
        title = re.sub(r"[._]+", " ", episode[1]).strip(" -")
        if not title:
            return
        folders = [title, f"Season {int(episode[2]):02d}"]
    prefix = () if kind == "private" else (kind,)
    return (*prefix, *(folders or [stem]), name)


@contextmanager
def directory(root, parts, *, create=False, lock=False):
    fd = os.dup(root)
    try:
        device = os.fstat(root).st_dev
        for index, part in enumerate(parts):
            if not part or part in (".", "..") or "/" in part:
                raise ValueError("unsafe component")
            if create:
                try:
                    os.mkdir(part, 0o775, dir_fd=fd)
                except FileExistsError:
                    pass
            access = os.O_PATH if index + 1 < len(parts) else os.O_RDONLY
            child = os.open(part, access | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=fd)
            os.close(fd)
            fd = child
            if os.fstat(fd).st_dev != device:
                raise OSError(errno.EXDEV, "unexpected filesystem")
        if lock:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        yield fd
    finally:
        os.close(fd)


def move(parent, name, target, kind, before):
    # A read lease fails when another process still has this inode open for
    # writing, even if a slow transfer has been idle longer than SETTLE.
    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
    try:
        fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_RDLCK)
        current = os.fstat(fd)
        if (not os.path.samestat(before, current) or current.st_nlink != 1
                or before.st_ctime_ns != current.st_ctime_ns):
            return False
        if kind not in ("private", "roms"):
            # SFTP clients may have masked the inherited app ACL with mode 0600.
            grant(fd, f"u:{HOUSEHOLD}:rw-,g::---,m::rw-,o::---")
        elif kind == "roms":
            os.fchmod(fd, 0o664)
        if not os.path.samestat(current, os.stat(name, dir_fd=parent, follow_symlinks=False)):
            return False
        raw = os.fsencode(name)
        if LIBC.renameat2(parent, raw, target, raw, RENAME_NOREPLACE):
            code = ctypes.get_errno()
            raise OSError(code, os.strerror(code))
        return True
    finally:
        os.close(fd)


def scan(source, library, kind, cutoff, counts, folders=()):
    names = os.listdir(source)
    video_stems = {name.rpartition(".")[0] for name in names
                   if name.rpartition(".")[2].lower() in VIDEO}
    for name in names:
        if name.startswith("."):
            continue
        try:
            item = os.stat(name, dir_fd=source, follow_symlinks=False)
            parts = (*folders, name)
            if stat.S_ISDIR(item.st_mode) and len(parts) <= 16:
                with directory(source, [name]) as child:
                    scan(child, library, kind, cutoff, counts, parts)
                continue
            dest = route(kind, parts, video_stems, library)
            if not (dest and stat.S_ISREG(item.st_mode) and item.st_size and item.st_nlink == 1
                    and max(item.st_ctime, item.st_mtime) <= cutoff):
                continue
            # The category/platform itself must already exist. The helper
            # uses the same lock while publishing directly to a library.
            base = 0 if kind == "private" else 1
            with directory(library, dest[:base], lock=True) as category:
                with directory(category, dest[base:-1], create=True) as target:
                    try:
                        os.stat(name, dir_fd=target, follow_symlinks=False)
                    except FileNotFoundError:
                        if move(source, name, target, kind, item):
                            counts["moved"] += 1
                    else:
                        counts["conflicts"] += 1
        except (FileNotFoundError, BlockingIOError):
            continue
        except OSError as error:
            counts["errors"] += 1
            print("Deferred upload:", errno.errorcode.get(error.errno, "unknown"), flush=True)


def process(root, domain, cutoff):
    counts = dict(moved=0, conflicts=0, errors=0)
    if domain == "public":
        jobs = [(("public", "imports", kind), ("public", "library"), kind)
                for kind in (*CATEGORIES, "inbox")]
    elif domain == "private":
        jobs = [(src, ("private", "library"), "private")
                for src in (("drop", "private"), ("private", "imports"))]
    elif domain == "roms":
        jobs = [(("incoming", "manual"), ("roms",), "roms")]
    else:
        raise ValueError("invalid import domain")
    base = os.open(root, os.O_PATH | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        for src, dst, kind in jobs:
            try:
                with directory(base, src, lock=True) as source, directory(base, dst) as library:
                    scan(source, library, kind, cutoff, counts)
            except BlockingIOError:
                continue
    finally:
        os.close(base)
    return counts


if __name__ == "__main__":
    signal.signal(signal.SIGIO, signal.SIG_IGN)
    domain = sys.argv[1]
    root, pool = (("/fast/GameLibrary", "fast") if domain == "roms"
                  else ("/big/arbor-media", "big"))
    if subprocess.check_output(["findmnt", "-rn", "--nofsroot", "-T", root,
                                "-t", "zfs", "-o", "SOURCE"], text=True).strip() != pool:
        raise RuntimeError("missing import pool")
    counts = process(root, domain, time.time() - SETTLE)
    if domain == "public" and counts["moved"]:
        Path("/var/lib/arbor-media-import-public/changed").touch()
    if any(counts.values()):
        print(counts)
