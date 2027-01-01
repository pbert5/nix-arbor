"""Prepare only our own directories, pinned to the verified mount."""

import os
import pwd
import sys
from contextlib import contextmanager

KINDS = ("movies", "tv", "music", "books", "audiobooks", "podcasts")
FLAGS = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY
MARKER = ".arbor-collections-v1"


@contextmanager
def directory(parent, name, owner, *, create):
    if create:
        os.mkdir(name, 0o755 if owner == 0 else 0o700, dir_fd=parent)
    fd = os.open(name, FLAGS, dir_fd=parent)
    try:
        info = os.fstat(fd)
        if info.st_dev != os.fstat(parent).st_dev:
            raise ValueError(f"unexpected filesystem at {name}")
        if create and owner:
            os.fchown(fd, owner, -1)
        elif info.st_uid != owner or info.st_mode & 0o022:
            raise ValueError(f"unexpected owner or permissions at {name}")
        yield fd
    finally:
        os.close(fd)


def prepare(root, device, uid):
    info = os.fstat(root)
    if info.st_dev != device or info.st_uid != 0 or info.st_mode & 0o022:
        raise ValueError("wrong device or unsafe filesystem root")
    try:
        os.stat("arbor-media", dir_fd=root, follow_symlinks=False)
        create = False
    except FileNotFoundError:
        create = True
    with directory(root, "arbor-media", 0, create=create) as media:
        # Never adopt an existing tree or silently repair a partial setup.
        if not create:
            with directory(media, MARKER, 0, create=False):
                pass
        for section in ("imports", "library"):
            with directory(media, section, 0, create=create) as group:
                for kind in KINDS:
                    with directory(group, kind, uid, create=create):
                        pass
        if create:
            os.mkdir(MARKER, 0o700, dir_fd=media)


if __name__ == "__main__":
    disk, mount = sys.argv[1:]
    prepare(os.open(mount, FLAGS), os.stat(disk).st_rdev, pwd.getpwnam("ash").pw_uid)
