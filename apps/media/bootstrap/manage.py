"""Switch-time app initialization. Never log upstream bodies or secret values."""
import os
import pwd
import stat
import sys

import admin
import common
import libraries
import requests_stack


def handoff():
    user = pwd.getpwnam("arbor-media-identity")
    for path in common.STATE.iterdir():
        meta = path.lstat()
        if not stat.S_ISREG(meta.st_mode) or meta.st_nlink != 1:
            raise RuntimeError("unexpected credential entry")
        os.chown(path, user.pw_uid, user.pw_gid, follow_symlinks=False)


def run(phase):
    errors = []
    for module in (admin, libraries, requests_stack):
        action = getattr(module, phase, None)
        if action is None:
            continue
        try:
            action()
            print(module.__name__, phase, "OK", flush=True)
        except Exception as exc:
            last = exc.__traceback__
            while last.tb_next:
                last = last.tb_next
            print(module.__name__, phase, "failed", type(exc).__name__,
                  last.tb_frame.f_code.co_name, last.tb_lineno, file=sys.stderr, flush=True)
            errors.append(module.__name__)
    handoff()
    if errors:
        raise SystemExit("Media bootstrap failed for " + ", ".join(errors))


if __name__ == "__main__":
    assert sys.argv[1] in ("prepare", "provision")
    run(sys.argv[1])
