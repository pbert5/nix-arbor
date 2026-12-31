"""Render only the worker's private enrollment result, entirely in memory."""
import sys

import qrcode


def draw(link):
    code = qrcode.QRCode(border=4, error_correction=qrcode.constants.ERROR_CORRECT_M)
    code.add_data(link)
    rows = code.get_matrix()
    # Two square modules per terminal cell. Explicit colors preserve the
    # white quiet zone even in dark terminals. Pad the last half-row white.
    rows.append([False] * len(rows))
    for top, bottom in zip(rows[::2], rows[1::2]):
        line = "".join(" ▄▀█"[2 * a + b] for a, b in zip(top, bottom))
        print("\033[38;2;0;0;0;48;2;255;255;255m" + line + "\033[0m")


def main():
    if not sys.stdout.isatty() or not sys.stderr.isatty():
        raise SystemExit("Use a private interactive terminal")
    sys.stdout.reconfigure(encoding="utf-8")
    for line in sys.stdin:
        if not line.startswith("ARBOR: "):
            continue
        result = line.removeprefix("ARBOR: ").rstrip("\n")
        if result.startswith("https://auth.arbor.home.arpa/if/flow/arbor-recovery/?flow_token="):
            print(result)
            print("Scan privately and open once in a signed-out browser.")
            draw(result)
        else:
            # The worker emits fixed enrollment diagnostics on refusal.
            print(result)


if __name__ == "__main__":
    main()
