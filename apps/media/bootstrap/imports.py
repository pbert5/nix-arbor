"""Create operator drop folders without walking existing media or game collections."""
import os
import pwd
import subprocess
from contextlib import contextmanager

CATEGORIES = ("movies", "tv", "music", "books", "audiobooks", "podcasts")
HOUSEHOLD = 34760
PRIVATE = 34761
FLAGS = os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY


@contextmanager
def directory(parent, name, uid, create=False):
    # The applications have write access to their own data. Never follow a
    # substituted symlink or apply privileges to a different filesystem.
    if create:
        try:
            os.mkdir(name, 0o700, dir_fd=parent)
        except FileExistsError:
            pass
        else:
            # Do not chown a replacement path after mkdir in an app-owned tree.
            # The new directory must still be an empty, private root directory.
            with directory(parent, name, 0) as new:
                if os.listdir(new) or os.fstat(new).st_mode & 0o077:
                    raise RuntimeError("Unexpected new import directory")
                os.fchown(new, uid, uid)
                os.fchmod(new, 0o770)
    fd = os.open(name, FLAGS, dir_fd=parent)
    try:
        info = os.fstat(fd)
        if info.st_uid != uid or info.st_dev != os.fstat(parent).st_dev:
            raise RuntimeError(f"Check owner and filesystem of {name}")
        yield fd
    finally:
        os.close(fd)


def grant(fd, acl):
    subprocess.run(["setfacl", "-m", acl, f"/proc/self/fd/{fd}"], pass_fds=(fd,), check=True)


def provision(pool="/big"):
    ash = pwd.getpwnam("ash").pw_uid
    base = os.open(pool, FLAGS)
    try:
        with directory(base, "arbor-media", 0) as media:
            # Traverse only. Do not grant access to private media or app state.
            grant(media, f"u:{ash}:--x,u:{PRIVATE}:--x")
            with directory(media, "public", HOUSEHOLD) as public:
                grant(public, f"u:{ash}:r-x")
                for kind in ("imports", "library"):
                    with directory(public, kind, HOUSEHOLD, create=kind == "imports") as root:
                        grant(root, f"u:{ash}:r-x")
                        for category in CATEGORIES:
                            with directory(root, category, HOUSEHOLD, create=True) as target:
                                grant(target, f"u:{ash}:rwx,d:u:{ash}:rwx,d:u:{HOUSEHOLD}:rwx,d:o::---")
            with directory(media, "private", PRIVATE) as private:
                with directory(private, "imports", PRIVATE, create=True):
                    pass
    finally:
        os.close(base)


if __name__ == "__main__":
    provision()
