"""Recover a synthetic link from the exact terminal cells and check TTY guards."""
import os
import subprocess
import sys

from PIL import Image
import zxingcpp

renderer = sys.argv[1]
link = "https://auth.arbor.home.arpa/if/flow/arbor-recovery/?flow_token=" + "fixture0" * 6
worker = f"other log\nARBOR: {link}\n".encode()
blocked = subprocess.run([renderer], input=worker, capture_output=True)
assert blocked.returncode and not blocked.stdout and link.encode() not in blocked.stderr
master, slave = os.openpty()
subprocess.run([renderer], input=worker, stdout=slave, stderr=slave, check=True)
os.close(slave)
raw = b""
while True:
    try:
        part = os.read(master, 8192)
    except OSError:
        break
    if not part:
        break
    raw += part
os.close(master)
lines = raw.decode().splitlines()
assert lines[0] == link and "Scan privately" in lines[1]
pixels = []
for line in lines[2:]:
    assert line.startswith("\033[38;2;0;0;0;48;2;255;255;255m") and line.endswith("\033[0m")
    cells = line.split("m", 1)[1][:-4]
    assert len(cells) == 53
    for bit in (2, 1):
        pixels.extend(0 if " ▄▀█".index(c) & bit else 255 for c in cells)
assert len(pixels) == 53 * 54
image = Image.new("L", (53, 54))
image.putdata(pixels)
decoded = zxingcpp.read_barcode(image.resize((530, 540), Image.Resampling.NEAREST))
assert decoded and decoded.text == link
