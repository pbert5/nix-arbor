"""Report inodes with possible open writers, including outside our PID namespace."""
import fcntl
import os
import signal
import sys


def busy(path):
    # Acquiring a Linux read lease fails if any process has the inode open
    # for writing. Closing the descriptor releases the lease immediately.
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK | os.O_NOFOLLOW)
        try:
            fcntl.fcntl(fd, fcntl.F_SETLEASE, fcntl.F_RDLCK)
        finally:
            os.close(fd)
    except OSError:
        # Includes unsupported filesystems and insufficient ownership.
        return "1"
    return "0"


signal.signal(signal.SIGIO, signal.SIG_IGN)
sys.stdout.write("".join(busy(path) for path in sys.argv[1:]))
