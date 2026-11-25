#!/usr/bin/env python3
"""Decode raw evdev records captured from the GM1901 touchscreen.

Shows EV_ABS (multitouch) and EV_KEY (BTN_TOUCH) traffic plus the coordinate
range actually used, which is what proves the panel maps to the display.
"""

from __future__ import annotations

import struct
import sys
from collections import Counter
from pathlib import Path

EV_SYN = 0
EV_KEY = 1
EV_ABS = 3

ABS_NAMES = {
    0x2F: "ABS_MT_SLOT",
    0x30: "ABS_MT_TOUCH_MAJOR",
    0x31: "ABS_MT_TOUCH_MINOR",
    0x35: "ABS_MT_POSITION_X",
    0x36: "ABS_MT_POSITION_Y",
    0x37: "ABS_MT_TOOL_TYPE",
    0x39: "ABS_MT_TRACKING_ID",
    0x3A: "ABS_MT_PRESSURE",
}
KEY_NAMES = {0x14A: "BTN_TOUCH", 0x145: "BTN_TOOL_FINGER", 0x14D: "BTN_TOOL_DOUBLETAP"}
RECORD = struct.Struct("<qqHHi")


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    raw = Path(argv[1]).read_bytes()
    whole = len(raw) // RECORD.size
    print(f"raw={len(raw)} bytes  records={whole}")

    xs: list[int] = []
    ys: list[int] = []
    slots: set[int] = set()
    tracking: list[int] = []
    counts: Counter[str] = Counter()
    btn_touch = 0

    for offset in range(0, whole * RECORD.size, RECORD.size):
        _sec, _usec, etype, code, value = RECORD.unpack_from(raw, offset)
        if etype == EV_ABS:
            name = ABS_NAMES.get(code, f"ABS_{code:#x}")
            counts[name] += 1
            if name == "ABS_MT_POSITION_X":
                xs.append(value)
            elif name == "ABS_MT_POSITION_Y":
                ys.append(value)
            elif name == "ABS_MT_SLOT":
                slots.add(value)
            elif name == "ABS_MT_TRACKING_ID":
                tracking.append(value)
        elif etype == EV_KEY:
            name = KEY_NAMES.get(code, f"KEY_{code:#x}")
            counts[name] += 1
            if code == 0x14A and value:
                btn_touch += 1

    for name, count in sorted(counts.items()):
        print(f"  {name:<20} {count} records")
    print(f"  BTN_TOUCH presses     {btn_touch}")
    print(f"  multitouch slots used {sorted(slots) if slots else 'none'}")
    print(f"  tracking ids          {len([t for t in tracking if t != -1])} contacts started")
    if xs and ys:
        print(f"  X range {min(xs)}..{max(xs)}")
        print(f"  Y range {min(ys)}..{max(ys)}")
    else:
        print("  no coordinates captured")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
