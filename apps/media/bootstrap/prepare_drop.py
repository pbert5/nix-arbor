"""Restore the private receiver's access on ash's SFTP uploads only."""
import os
import stat
import subprocess
from contextlib import closing

from imports import PRIVATE, grant


def prepare(root):
    with closing(os.fwalk(root, follow_symlinks=False)) as tree:
        for path, dirs, files, parent in tree:
            if path.count("/") - root.count("/") >= 16:
                dirs.clear()
            for name in dirs + files:
                try:
                    item = os.stat(name, dir_fd=parent, follow_symlinks=False)
                    folder = stat.S_ISDIR(item.st_mode)
                    if not folder and not (stat.S_ISREG(item.st_mode) and item.st_nlink == 1):
                        continue
                    if item.st_uid != os.getuid():
                        continue
                    fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=parent)
                    try:
                        actual = os.fstat(fd)
                        if not os.path.samestat(item, actual) or (not folder and actual.st_nlink != 1):
                            continue
                        # In-pool moves may lack the named entry entirely. Do
                        # not refresh ctime every pass while waiting to sort.
                        acl = subprocess.check_output(
                            ["getfacl", "-cpn", f"/proc/self/fd/{fd}"], pass_fds=(fd,), text=True)
                        rights = "rwx" if folder else "rw-"
                        if f"user:{PRIVATE}:{rights}" not in acl.splitlines() or (
                                actual.st_mode & 0o070 != (0o070 if folder else 0o060)):
                            grant(fd, f"u:{PRIVATE}:{rights},g::---,m::{rights},o::---")
                    finally:
                        os.close(fd)
                except FileNotFoundError:
                    continue
                except (OSError, subprocess.CalledProcessError):
                    print("Could not prepare one private upload", flush=True)


if __name__ == "__main__":
    prepare("/big/arbor-media/drop/private")
