# /tmp/shared is the isolated test driver's 9p exchange. Only age ciphertext
# and public recipients cross it. Omega has no network interfaces except loopback.
def recovery_step(node, action):
    node.succeed("bash /etc/restore.sh " + action + " >/dev/null 2>&1 || { cat /run/restore-error; exit 1; }")


def recovery_unseal(node):
    recovery_step(node, "request")
    recovery_step(omega, "release " + node.name)
    recovery_step(node, "unseal")
    node.wait_until_succeeds("arbor-bao-local health | grep -q ready", timeout=45)


def recovery_reboot(node):
    node.shutdown()
    node.start()
    node.wait_for_unit("arbor-bao.service")
    node.wait_until_succeeds("arbor-bao-local health | grep -q sealed")
    node.fail("systemctl is-active --quiet demo")
    recovery_unseal(node)


def recovery_deposit(node):
    recovery_step(omega, "prepare " + node.name)
    recovery_step(node, "deposit")
    recovery_step(omega, "receive " + node.name)


def recovery_beta():
    recovery_deposit(beta)
    recovery_reboot(beta)
    beta.wait_for_unit("arbor-registry.service")


def recovery_checkpoint():
    recovery_deposit(alpha)
    recovery_step(alpha, "capture earlier")
    alpha.succeed("systemctl start arbor-bao")
    alpha.wait_until_succeeds("arbor-bao-local health | grep -q sealed")
    recovery_unseal(alpha)
    recovery_step(alpha, "resume")
    alpha.wait_for_unit("arbor-registry.service")


def recovery_restore():
    recovery_step(alpha, "capture latest")
    recovery_step(omega, "witness")
    recovery_step(alpha, "request")
    recovery_step(omega, "authorize")
    recovery_step(alpha, "replace")
    recovery_reboot(alpha)
    alpha.wait_until_succeeds("bash /etc/restore.sh verify >/dev/null 2>&1", timeout=45)
    recovery_step(alpha, "resume")
    alpha.wait_for_unit("arbor-registry.service")
    alpha.fail("systemctl is-active --quiet demo")
