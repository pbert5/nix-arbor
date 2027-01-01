"""Attended local counterpart for browser pairing on a node without the UI."""

import argparse
import io
import json
import os
import secrets
import sys

import broker

INPUTS = {"accept": "offer", "approve": "request", "finish": "approval", "confirm": "certificate"}
OUTPUTS = {"offer": "offer", "accept": "request", "approve": "approval", "finish": "certificate"}


def receive(field, terminal):
    print(f"Paste the public {field} JSON from the other node.", file=terminal, flush=True)
    raw = ""
    while len(raw) < broker.MAX_BYTES:
        line = sys.stdin.readline(broker.MAX_BYTES - len(raw))
        if not line:
            break
        raw += line
        try:
            item = json.loads(raw)
        except json.JSONDecodeError:
            continue
        return item[field] if field in item else item
    raise ValueError("invalid bundle")


def perform(action, parent, child, terminal):
    actor = os.environ.get("SUDO_USER")
    if actor not in ("ash", "akadmin"):
        raise ValueError("not an operator")
    op = "pairing/" + action
    data = dict(parent=parent, child=child)

    def call(operation, payload):
        reply = broker.dispatch(dict(actor=actor, operation=operation, data=payload), b"")
        if not reply["ok"]:
            raise ValueError("operation rejected")
        return reply["result"]

    if action == "status":
        return call(op, data)
    if action in INPUTS:
        field = INPUTS[action]
        data[field] = receive(field, terminal)
    preview = call("preview", dict(operation=op, data=data))
    print(json.dumps(preview, indent=2), file=terminal)
    print("Verify the identities, direction, realm and fingerprints independently on both nodes.", file=terminal)
    print(f"Approve {op} on this node? [y/N] ", end="", file=terminal, flush=True)
    if terminal.readline(8).strip().lower() not in ("y", "yes"):
        raise ValueError("declined")
    result = call(op, dict(data, requestId=secrets.token_hex(16), expectedRevision=preview["revision"]))
    if action in OUTPUTS:
        field = OUTPUTS[action]
        print(f"Transfer this public {field} to the other operator over an authenticated channel.", file=terminal)
        if result.get("digest"):
            print("Compare the final digest on both nodes.", result["digest"], file=terminal)
        return result[field]
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=(*INPUTS, "offer", "status", "cancel", "probe"))
    parser.add_argument("parent")
    parser.add_argument("child")
    args = parser.parse_args()
    try:
        with io.TextIOWrapper(open("/dev/tty", "rb+", buffering=0), encoding="utf-8") as terminal:
            print(json.dumps(perform(args.action, args.parent, args.child, terminal)))
    except (Exception, KeyboardInterrupt):
        print("Pairing declined or unavailable. Inspect pairing status on both nodes.", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
