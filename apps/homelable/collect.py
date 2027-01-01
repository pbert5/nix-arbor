"""Publish a complete, atomic snapshot per local engine. Never export inspect JSON."""
import json
from pathlib import Path
import subprocess
import sys
import time

# Select fields inside the CLI. No image config, labels, mounts or environment.
FORMAT = ('[{{json .Name}},{{json .State.Status}},{{json .HostConfig.NetworkMode}},'
          '[{{range $name,$net := .NetworkSettings.Networks}}'
          '[{{json $name}},{{json $net.IPAddress}}],{{end}}null]]')


def inventory(engine):
    def run(*args):
        return subprocess.check_output([engine, *args], text=True).splitlines()

    ids = run("ps", "-aq", "--no-trunc")
    if not ids:
        return []
    rows = run("container", "inspect", "--format", FORMAT, *ids)
    if len(rows) != len(ids):
        raise ValueError("Incomplete container inspection")
    return [json.loads(row) for row in rows]


def metrics(engine, rows, now):
    lines = []
    for name, state, mode, networks in rows:
        for network, ip in networks[:-1] or [(mode or "none", "")]:
            labels = dict(engine=engine, container=name.lstrip("/"), state=state,
                          network=network, address=ip or "")
            attrs = ",".join(f"{k}={json.dumps(v, ensure_ascii=False)}" for k, v in labels.items())
            lines.append(f"arbor_container_attachment{{{attrs}}} 1")
    lines += [f'arbor_container_attachment_count{{engine="{engine}"}} {len(lines)}',
              f'arbor_container_count{{engine="{engine}"}} {len(rows)}',
              f'arbor_container_sample_seconds{{engine="{engine}"}} {int(now)}']
    return "\n".join(lines) + "\n"


if __name__ == "__main__":
    directory = Path(sys.argv[1])
    failed = False
    for engine in sys.argv[2:]:
        try:
            rows = inventory(engine)
            tmp = directory / (engine + ".tmp")
            tmp.write_text(metrics(engine, rows, time.time()))
            tmp.replace(tmp.with_suffix(".prom"))
        except (ValueError, subprocess.CalledProcessError):
            failed = True  # Leave the last complete sample with its original time.
    sys.exit(failed)
