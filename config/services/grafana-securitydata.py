"""Publish only fixed labels and aggregate numbers. Omit unavailable measurements."""

import json
import os
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path


def query(*command):
    try:
        return subprocess.check_output(
            command, stderr=subprocess.DEVNULL, timeout=4
        ).decode("utf-8", errors="replace")
    except (OSError, subprocess.SubprocessError):
        return ""


def ssh_policy():
    # Match the default policy in observability-security.nix, without Match overrides.
    settings = query("sshd", "-T", "-f", "/etc/ssh/sshd_config").lower()
    for label, key, allowed in (
        ("pubkey", "pubkeyauthentication", ("yes",)),
        ("password", "passwordauthentication", ("no",)),
        ("keyboard_interactive", "kbdinteractiveauthentication", ("no",)),
        (
            "root_password",
            "permitrootlogin",
            ("no", "without-password", "prohibit-password"),
        ),
    ):
        values = re.findall(rf"^{key} (\S+)$", settings, re.MULTILINE)
        if len(values) == 1:
            yield label, int(values[0] in allowed)


def firewall(tool):
    rules = query(tool, "-S", "INPUT").splitlines()
    jump = int("-A INPUT -j nixos-fw" in rules) if rules else None
    # Count only terminal verdicts in this chain, never the preceding LOG rules.
    rows = query(tool, "-nvxL", "nixos-fw-refuse").splitlines()
    counts = []
    for row in rows:
        fields = row.split()
        if len(fields) >= 3 and fields[2] in ("DROP", "REJECT"):
            if not re.fullmatch("[0-9]{1,20}", fields[0]):
                return jump, None
            counts.append(int(fields[0]))
    return jump, sum(counts) if counts else None


def dropped(guard):
    data = query("nft", "-j", "list", "chain", "inet", f"arbor_{guard}", "ingress")
    try:
        counts = []
        for item in json.loads(data)["nftables"]:
            if "rule" not in item:
                continue
            expressions = item["rule"]["expr"]
            if any("drop" in expr for expr in expressions):
                # A partially upgraded chain must not appear to have zero drops.
                (counter,) = [
                    expr["counter"] for expr in expressions if "counter" in expr
                ]
                packets = counter["packets"]
                if type(packets) is not int or packets < 0:
                    return None
                counts.append(packets)
        return sum(counts) if counts else None
    except (KeyError, TypeError, ValueError):
        return None


def metrics(sample):
    def emit(name, help_text, values, label=None):
        kind = "counter" if name.endswith("_total") else "gauge"
        print(f"# HELP arbor_{name} {help_text}", file=sample)
        print(f"# TYPE arbor_{name} {kind}", file=sample)
        for key, value in values:
            if value is not None:
                suffix = f'{{{label}="{key}"}}' if label else ""
                print(f"arbor_{name}{suffix} {value}", file=sample)

    emit(
        "ssh_policy_pass",
        "Whether the default SSH policy passes.",
        ssh_policy(),
        "rule",
    )
    families = {"ipv4": firewall("iptables")}
    if "--ipv6" in sys.argv:
        families["ipv6"] = firewall("ip6tables")
    emit(
        "firewall_jump_present",
        "Whether INPUT jumps to nixos-fw.",
        ((k, v[0]) for k, v in families.items()),
        "family",
    )
    emit(
        "firewall_refused_packets_total",
        "Packets dropped or rejected by nixos-fw-refuse.",
        ((k, v[1]) for k, v in families.items()),
        "family",
    )
    guards = ["services", "node_exporter"] if "--remote" in sys.argv else ["services"]
    emit(
        "ingress_dropped_packets_total",
        "Packets dropped by the ingress guard.",
        ((guard, dropped(guard)) for guard in guards),
        "guard",
    )
    status = query("auditctl", "-s")
    for field, name, help_text in (
        ("backlog", "audit_backlog", "Records waiting in the kernel audit queue."),
        (
            "backlog_limit",
            "audit_backlog_limit",
            "Configured kernel audit queue limit.",
        ),
        ("lost", "audit_lost_total", "Audit records lost by the kernel."),
    ):
        values = re.findall(
            rf"^{field}[ \t]+([0-9]{{1,20}})[ \t]*$", status, re.MULTILINE
        )
        if len(values) == 1:
            emit(name, help_text, [(None, int(values[0]))])
    emit(
        "security_metrics_sample_timestamp_seconds",
        "Unix time of last sampling attempt.",
        [(None, int(time.time()))],
    )


directory = Path(os.environ["RUNTIME_DIRECTORY"])
with tempfile.NamedTemporaryFile(mode="w", dir=directory, delete=False) as sample:
    metrics(sample)
os.chmod(sample.name, 0o644)
os.replace(sample.name, directory / "controls.prom")
