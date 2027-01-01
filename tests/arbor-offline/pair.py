"""Import this form into the NixOS driver, with guest names alpha and beta."""
from concurrent.futures import ThreadPoolExecutor
import re
import shlex


def run_installed_pty(machine, python, phase, *args, user="operator"):
    command = shlex.join(["runuser", "-u", user, "--", python, "/etc/pty-test.py", phase, *args])
    status, output = machine.execute(command)
    if status:
        failure = re.fullmatch(r"Installed PTY failed (?:at [a-zA-Z0-9, \[\]-]+|handling local test I/O)\s*", output)
        raise AssertionError(output.strip() if failure else f"installed PTY phase failed: {phase}")
    value = output.strip()
    if phase in {"identity", "pair-offer", "pair-accept", "pair-confirm", "grant"}:
        assert re.fullmatch(r"[0-9a-f]{64}", value), f"invalid public readback in {phase}"
    else:
        assert not value, f"unexpected output in {phase}"
    return value


def pair_installed(alpha, beta, python):
    parent = run_installed_pty(alpha, python, "identity", "alpha")
    child = run_installed_pty(beta, python, "identity", "beta")
    assert parent != child, "same root fingerprint on both guests"
    with ThreadPoolExecutor(max_workers=2) as workers:
        accept = workers.submit(run_installed_pty, beta, python, "pair-accept", parent, child)
        offer = workers.submit(run_installed_pty, alpha, python, "pair-offer", parent, child)
        accepted, offered = accept.result(), offer.result()
    assert accepted == offered, "relationship digests differ"
    assert run_installed_pty(alpha, python, "pair-confirm") == accepted
    assert run_installed_pty(beta, python, "pair-confirm") == accepted
    return accepted
