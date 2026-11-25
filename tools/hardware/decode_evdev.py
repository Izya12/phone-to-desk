#!/usr/bin/env python3
"""Decode raw Linux ``input_event`` records captured from an evdev node.

The raw file is produced on the device by ``cat /dev/input/eventN`` (bounded
with ``timeout`` or ``head -c``) and streamed to the host without any console
re-encoding, so the bytes stay exactly as the kernel wrote them.

Usage:
    python tools/hardware/decode_evdev.py <raw-file> [--json <out.json>]

The record layout is the 64-bit one used on aarch64:
``struct input_event { struct timeval time; __u16 type; __u16 code; __s32 value; }``
i.e. two 64-bit longs followed by u16, u16, s32 = 24 bytes.
"""

from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

EV_SYN = 0
EV_KEY = 1

KEY_NAMES = {
    114: "KEY_VOLUMEDOWN",
    115: "KEY_VOLUMEUP",
    116: "KEY_POWER",
}
VALUE_NAMES = {0: "release", 1: "press", 2: "autorepeat"}

RECORD = struct.Struct("<qqHHi")


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2

    raw_path = Path(argv[1])
    if not raw_path.is_file():
        print(f"missing raw capture: {raw_path}", file=sys.stderr)
        return 2

    raw = raw_path.read_bytes()
    whole = len(raw) // RECORD.size
    tail = whole * RECORD.size
    print(f"raw={len(raw)} bytes  complete_records={whole}  record_size={RECORD.size}")
    if len(raw) - tail:
        print(f"trailing partial record ignored: {len(raw) - tail} bytes")

    keys: list[dict] = []
    for offset in range(0, tail, RECORD.size):
        sec, usec, etype, code, value = RECORD.unpack_from(raw, offset)
        if etype != EV_KEY:
            continue
        entry = {
            "t": f"{sec}.{usec:06d}",
            "code": code,
            "name": KEY_NAMES.get(code, f"code={code}"),
            "value": value,
            "action": VALUE_NAMES.get(value, str(value)),
        }
        keys.append(entry)
        print(f"{entry['t']}  EV_KEY  {entry['name']:<16} {entry['action']}")

    presses = sum(1 for e in keys if e["value"] == 1)
    releases = sum(1 for e in keys if e["value"] == 0)
    repeats = sum(1 for e in keys if e["value"] == 2)
    print(f"summary: press={presses} release={releases} autorepeat={repeats}")
    for name in sorted({e["name"] for e in keys}):
        n_press = sum(1 for e in keys if e["name"] == name and e["value"] == 1)
        n_release = sum(1 for e in keys if e["name"] == name and e["value"] == 0)
        print(f"  {name}: press={n_press} release={n_release}")

    if len(argv) > 3 and argv[2] == "--json":
        Path(argv[3]).write_text(
            json.dumps({"raw_bytes": len(raw), "records": whole, "keys": keys}, indent=2),
            encoding="utf-8",
        )
        print(f"json written: {argv[3]}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
