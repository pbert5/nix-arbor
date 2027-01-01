"""Interactive remote browser and one-way downloads for rclone."""

import argparse
import json
import os
import shutil
import subprocess
import sys
import textwrap
from pathlib import Path

POOLS = (Path("/mypool"), Path("/big"), Path("/fast"))


def display(value):
    # Keep control characters out of the terminal and fzf's line protocol.
    return "".join(c if c.isprintable() else ascii(c)[1:-1] for c in str(value))


def choose(title, rows, context=""):
    """Return the original value, keeping display labels separate from paths."""
    lines = [f"{index}\t{display(label)}\n" for index, (_, label) in enumerate(rows)]
    width = max(20, shutil.get_terminal_size().columns - 10)
    header = "\n".join(
        textwrap.fill(line, width, subsequent_indent="  ")
        for line in (title + "\n" + context).splitlines()
    )
    args = [
        "fzf",
        "--layout=reverse",
        "--border=rounded",
        "--border-label= rclone ",
        "--border-label-pos=3",
        "--header-first",
        "--header-border=bottom",
        "--header=" + header,
        "--footer= ↑↓ Move    Enter Select    Esc Back",
        "--prompt= Filter › ",
        "--color=border:38,header:80,prompt:80,pointer:215,hl:215,hl+:215",
        "--pointer=▸",
        "--delimiter=\t",
        "--with-nth=2..",
        "--no-sort",
        "--wrap",
    ]
    result = subprocess.run(
        args,
        check=False,
        input="".join(lines),
        text=True,
        stdout=subprocess.PIPE,
        env={**os.environ, "FZF_DEFAULT_OPTS": "", "FZF_DEFAULT_OPTS_FILE": ""},
    )
    if result.returncode in (1, 130):
        return None
    result.check_returncode()
    return rows[int(result.stdout.split("\t", 1)[0])][0]


def query(*args):
    print("Reading from rclone…  Ctrl-C cancels", flush=True)
    data = subprocess.check_output(["rclone", *args])
    return json.loads(data)


def run(*args):
    result = subprocess.run(["rclone", *args], check=False)
    if result.returncode:
        print(f"rclone stopped with exit code {result.returncode}. See the message above.")
        return False
    return True


def remote_menu():
    remotes = query("listremotes", "--json")
    if not remotes:
        input("No remotes yet. Use Connect to add one.  [Enter]")
        return None
    return choose(
        "Choose a remote",
        [(item["name"] + ":", f"{item['name']}:    {item['type']}") for item in remotes],
    )


def connect():
    action = choose(
        "Connect",
        [
            ("config", "Add or manage remotes    Open the rclone configuration wizard"),
            ("reconnect", "Sign in again            Refresh an existing connection"),
        ],
    )
    if not action:
        return
    args = ["config"]
    if action == "reconnect":
        remote = remote_menu()
        if not remote:
            return
        args.extend(["reconnect", "--", remote])
    else:
        print("For OneDrive, choose n for a new remote, name it, then choose onedrive.")
    print(
        "On a server without a browser, answer n to the browser prompt.\n"
        "Run the displayed authorize command on a computer with a browser.\n"
        "Paste the secret result only into rclone's config_token prompt.",
        flush=True,
    )
    run(*args)
    input("Return to the menu  [Enter]")


def size_label(size):
    if size < 0:
        return "unknown"
    for unit in ("B", "KiB", "MiB", "GiB", "TiB", "PiB"):
        if size < 1024 or unit == "PiB":
            return f"{size:g} B" if unit == "B" else f"{size:.1f} {unit}"
        size /= 1024


def check_pool(path):
    for pool in POOLS:
        if path.is_relative_to(pool) and not pool.is_mount():
            raise ValueError(f"{pool} is not mounted. Choose another location or mount the pool.")


def destination_info(path):
    check_pool(path)
    check_pool(path.resolve())
    parent = path
    while not parent.exists():
        parent = parent.parent
    if not parent.is_dir():
        raise ValueError(f"{parent} is a file. Choose a directory.")
    return f"{size_label(shutil.disk_usage(parent).free)} free"


def location(start):
    current = start
    while not current.is_dir():
        current = current.parent
    while True:
        rows = [
            ("use", "Use this directory"),
            ("type", "Enter a path or new folder…"),
            ("up", "↑  Parent directory"),
            ("home", "~  Home"),
            ("root", "/  Filesystem root"),
        ]
        for pool in POOLS:
            if pool.is_mount():
                rows.append((pool, f"◆  {pool}"))
        try:
            folders = sorted(
                (p for p in current.iterdir() if p.is_dir()), key=lambda p: p.name.casefold()
            )
            rows.extend((p, f"   {p.name}/") for p in folders)
            status = destination_info(current)
        except (OSError, ValueError) as error:
            status = display(error)
        choice = choose("Local destination", rows, f"{display(current)}\n{status}")
        if choice is None:
            return None
        try:
            if choice in ("use", "type"):
                target = current
                if choice == "type":
                    value = input(
                        f"Path under {display(current)} or absolute path (blank cancels)\n› "
                    )
                    if not value:
                        continue
                    target = (current / Path(value).expanduser()).resolve()
                destination_info(target)
                return target
            if choice == "up":
                current = current.parent
            elif choice == "home":
                current = Path.home()
            elif choice == "root":
                current = Path("/")
            else:
                current = choice.resolve()
        except (OSError, ValueError, RuntimeError) as error:
            input(f"{display(error)}  [Enter]")


def transfer(source, destination, filename=None):
    skip = True
    limit = ""
    estimate = ""
    while True:
        try:
            space = destination_info(destination)
        except (OSError, ValueError) as error:
            space = display(error)
        policy = "Skip existing files" if skip else "Update changed files"
        target = destination / filename if filename else destination
        details = f"From  {display(source)}\nTo    {display(target)}\n{space}" + (
            f"   •   {estimate}" if estimate else ""
        )
        action = choose(
            "Download file" if filename else "Download folder contents",
            [
                ("path", "Choose local directory…"),
                ("size", "Calculate source size"),
                ("preview", "Preview changes    Dry run"),
                ("copy", "Download now       Show progress"),
                ("check", "Verify local copy  Compare size and available hashes"),
                ("policy", f"Existing files     {policy}  ↔"),
                ("limit", f"Bandwidth          {limit or 'Unlimited'}"),
            ],
            details,
        )
        if not action:
            return
        try:
            if action == "path":
                destination = location(destination) or destination
                continue
            if action == "size":
                info = query("size", "--json", "--", source)
                estimate = f"{info['count']:,} files • {size_label(info['bytes'])}"
                if info.get("sizeless"):
                    estimate += f" ({info['sizeless']} unknown)"
                continue
            if action == "policy":
                skip = not skip
                continue
            if action == "limit":
                rate = choose(
                    "Download speed",
                    [
                        (rate, rate + "iB/s" if rate else "Unlimited")
                        for rate in ("", "1M", "5M", "10M", "50M")
                    ],
                )
                if rate is not None:
                    limit = rate
                continue
            options = [f"--bwlimit={limit}"] if limit else []
            if action == "check":
                destination_info(destination)
                if run(
                    "check", "--one-way", "--progress", *options, "--", source, str(destination)
                ):
                    print("Verification passed.")
            else:
                if skip:
                    options.extend(["--ignore-existing", "--no-update-dir-modtime"])
                if not filename:
                    options.append("--create-empty-src-dirs")
                if action == "preview":
                    options.extend(["--dry-run", "--verbose"])
                else:
                    confirm = choose(
                        "Start download?",
                        [
                            (False, "Back to review"),
                            (True, f"Download    {policy}"),
                        ],
                        details,
                    )
                    if not confirm:
                        continue
                    options.append("--progress")
                destination_info(destination)
                if run("copy", *options, "--", source, str(destination)):
                    print("Preview complete." if action == "preview" else "Copy complete.")
            input("Return to download options  [Enter]")
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            input(f"{display(error)}  [Enter]")
        except KeyboardInterrupt:
            print("\nCanceled.")


def browse(remote):
    if remote[:-1] in ("", ".", "..") or "/" in remote:
        raise ValueError("Choose a remote with a valid local directory name.")
    base = Path.home() / "Downloads" / remote[:-1]
    parts = []
    while True:
        source = remote + "/".join(parts)
        try:
            items = query("lsjson", "--no-mimetype", "--no-modtime", "--", source)
        except subprocess.CalledProcessError:
            if not parts:
                raise
            input("Could not open this folder. Return to parent  [Enter]")
            parts.pop()
            continue
        rows = [("folder", "↓  Download this folder" if parts else "↓  Download entire remote")]
        if parts:
            rows.append(("up", "↑  Parent directory"))
        items.sort(key=lambda item: (not item["IsDir"], item["Name"].casefold()))
        for item in items:
            name = item["Name"]
            if name in ("", ".", "..") or "/" in name:
                raise ValueError("Unexpected remote entry. Cannot construct a safe local path.")
            label = f"▸  {name}/" if item["IsDir"] else f"   {name}    {size_label(item['Size'])}"
            rows.append((item, label))
        selected = choose("Browse  /  " + display(source), rows, f"{len(items):,} entries")
        if selected in (None, "up"):
            if not parts:
                return
            parts.pop()
        elif selected == "folder":
            transfer(source, base.joinpath(*parts))
        elif selected["IsDir"]:
            parts.append(selected["Name"])
        else:
            file = remote + "/".join([*parts, selected["Name"]])
            transfer(file, base.joinpath(*parts), selected["Name"])


def main():
    parser = argparse.ArgumentParser(prog="rclone-tui", description=__doc__)
    parser.parse_args()
    if not (sys.stdin.isatty() and sys.stdout.isatty()):
        parser.error("Open rclone-tui in an interactive terminal.")
    while True:
        try:
            action = choose(
                "Cloud storage",
                [
                    ("connect", "Connect             Add a remote or sign in again"),
                    ("browse", "Browse & download   Explore files, preview a copy or verify it"),
                    ("quit", "Quit"),
                ],
            )
            if action in (None, "quit"):
                return
            if action == "connect":
                connect()
            else:
                remote = remote_menu()
                if remote:
                    browse(remote)
        except (OSError, ValueError, subprocess.CalledProcessError) as error:
            input(f"{display(error)}  [Enter]")
        except KeyboardInterrupt:
            print("\nCanceled.")


if __name__ == "__main__":
    try:
        main()
    except (EOFError, KeyboardInterrupt):
        print()
