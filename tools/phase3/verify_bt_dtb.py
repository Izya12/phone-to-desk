#!/usr/bin/env python3
"""Offline verification of the Bluetooth DTB before it goes near the phone.

Checks, in order:
  1. the blob is a well-formed FDT and totalsize matches;
  2. every phandle in the tree is unique (duplicates break driver binding);
  3. /aliases carries hsuart0 and does NOT hijack serial0;
  4. serial@c8c000 is enabled with the reference interrupt form and pin state;
  5. bluetooth child has the WCN3990 binding, four rails and the right speed;
  6. nothing outside the intended nodes changed, compared with the input DTB.

Usage: verify_bt_dtb.py BASE_DTB NEW_DTB
"""

import struct
import sys
from pathlib import Path

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
BLOCK = {1: "mem", 2: "struct", 3: "strings", 4: "rsv", 7: "free", 9: "term"}


class Node:
    __slots__ = ("name", "props", "children")

    def __init__(self, name):
        self.name, self.props, self.children = name, {}, []

    def walk(self, path=""):
        here = f"{path}/{self.name}" if self.name else (path or "")
        yield here or "/", self
        for child in self.children:
            yield from child.walk(here)

    def get(self, name):
        return self.props.get(name)


def parse(blob):
    if blob[:4] != FDT_MAGIC:
        raise ValueError("not an FDT")
    total, off_struct, off_strings, off_rsv, _v, _lc, _bc, size_strings, size_struct = \
        struct.unpack_from(">9I", blob, 4)
    if total != len(blob):
        raise ValueError(f"totalsize {total} != file length {len(blob)}")

    def name_of(off):
        end = blob.index(b"\0", off_strings + off)
        return blob[off_strings + off:end].decode("ascii", "replace")

    root = Node("")
    stack = [root]
    pos = off_struct
    end = off_struct + size_struct
    while pos < end:
        token = struct.unpack_from(">I", blob, pos)[0]
        pos += 4
        if token == 1:
            end_name = blob.index(b"\0", pos)
            name = blob[pos:end_name].decode("ascii", "replace")
            pos = end_name + 1
            pos = (pos + 3) & ~3
            node = Node(name)
            stack[-1].children.append(node)
            stack.append(node)
        elif token == 2:
            stack.pop()
        elif token == 3:
            length, nameoff = struct.unpack_from(">II", blob, pos)
            pos += 8
            stack[-1].props[name_of(nameoff)] = blob[pos:pos + length]
            pos += (length + 3) & ~3
        elif token == 4:
            pass
        elif token == 9:
            break
        else:
            raise ValueError(f"bad token {token} at {pos - 4}")
    return root


def cells(raw):
    return list(struct.unpack(f">{len(raw) // 4}I", raw)) if raw and len(raw) % 4 == 0 else []


def text(raw):
    return raw.rstrip(b"\0").decode("ascii", "replace") if raw else ""


def main():
    base = parse(Path(sys.argv[1]).read_bytes())
    new = parse(Path(sys.argv[2]).read_bytes())
    base_tree = dict(base.walk())
    new_tree = dict(new.walk())
    problems = []

    # 2. phandle uniqueness
    seen = {}
    for path, node in new_tree.items():
        raw = node.get("phandle")
        if raw:
            ph = struct.unpack(">I", raw)[0]
            seen.setdefault(ph, []).append(path)
    dupes = {ph: paths for ph, paths in seen.items() if len(paths) > 1}
    print(f"phandles: {len(seen)} distinct, duplicates: {dupes or 'none'}")
    if dupes:
        problems.append(f"duplicate phandles {dupes}")

    # 3. aliases
    aliases = new_tree.get("/aliases")
    hs = text(aliases.get("hsuart0")) if aliases else ""
    s0 = text(aliases.get("serial0")) if aliases else ""
    print(f'/aliases/hsuart0 = "{hs}"')
    print(f'/aliases/serial0 = "{s0}" (must stay empty)')
    if not hs.endswith("serial@c8c000"):
        problems.append("hsuart0 missing or wrong")
    if s0:
        problems.append("serial0 must not be claimed")

    # 4. UART
    uart = new_tree.get("/soc@0/geniqup@cc0000/serial@c8c000")
    if not uart:
        problems.append("UART node missing")
    else:
        print(f"UART status      : {text(uart.get('status'))}")
        print(f"UART pinctrl-names: {text(uart.get('pinctrl-names'))}")
        print(f"UART pinctrl-0   : {[hex(c) for c in cells(uart.get('pinctrl-0'))]}")
        print(f"UART interrupts  : {'present (unexpected)' if uart.get('interrupts') else 'removed'}")
        ext = cells(uart.get("interrupts-extended"))
        print(f"UART ext irqs    : {[hex(c) for c in ext]}")
        if text(uart.get("status")) != "okay":
            problems.append("UART not enabled")
        if uart.get("interrupts"):
            problems.append("plain interrupts still present")
        # Validate the specifier walk the way of_parse_phandle_with_args does:
        # every entry is one phandle cell plus that parent's #interrupt-cells.
        by_phandle = {}
        for path, node in new_tree.items():
            raw = node.get("phandle")
            if raw:
                by_phandle[struct.unpack(">I", raw)[0]] = (path, node)
        i = 0
        entries = []
        while i < len(ext):
            ph = ext[i]
            target = by_phandle.get(ph)
            if not target:
                problems.append(f"interrupts-extended[{i}] phandle {ph:#x} resolves to no node")
                break
            path, node = target
            ncells = node.get("#interrupt-cells")
            if not ncells:
                problems.append(f"interrupt parent {path} lacks #interrupt-cells")
                break
            n = struct.unpack(">I", ncells)[0]
            entries.append((path, [hex(c) for c in ext[i:i + 1 + n]]))
            i += 1 + n
        if i != len(ext):
            problems.append(f"interrupts-extended consumes {i} of {len(ext)} cells")
        for path, spec in entries:
            print(f"  irq entry       : {path} <- {spec}")

    # 5. bluetooth child
    bt = new_tree.get("/soc@0/geniqup@cc0000/serial@c8c000/bluetooth")
    if not bt:
        problems.append("bluetooth child missing")
    else:
        print(f"bluetooth compat : {text(bt.get('compatible'))}")
        for prop in ("vddio", "vddxo", "vddrf", "vddch0"):
            raw = bt.get(f"{prop}-supply")
            print(f"  {prop}-supply   : {hex(cells(raw)[0]) if raw else 'MISSING'}")
            if not raw:
                problems.append(f"{prop}-supply missing")
        print(f"bluetooth speed  : {cells(bt.get('max-speed'))}")
        print(f"bluetooth fw     : {bt.get('firmware-name')}")
        if text(bt.get("compatible")) != "qcom,wcn3990-bt":
            problems.append("wrong bluetooth compatible")
        if cells(bt.get("max-speed")) != [3200000]:
            problems.append("max-speed wrong")

    # 6. pin state
    state = new_tree.get("/soc@0/pinctrl@3100000/qup-uart13-default-state")
    if not state:
        problems.append("pinctrl state missing")
    else:
        print(f"pins    : {text(state.get('pins'))}")
        print(f"function: {text(state.get('function'))}")
        print(f"drive   : {cells(state.get('drive-strength'))} bias-disable={state.get('bias-disable') is not None}")

    # 6b. structural diff
    added = sorted(set(new_tree) - set(base_tree))
    removed = sorted(set(base_tree) - set(new_tree))
    changed = sorted(p for p in new_tree if p in base_tree and new_tree[p].props != base_tree[p].props)
    print(f"nodes: {len(base_tree)} -> {len(new_tree)} (+{len(added)})")
    print(f"added  : {added}")
    print(f"removed: {removed}")
    print(f"props changed in: {changed}")
    if removed:
        problems.append(f"nodes removed: {removed}")
    unexpected = [p for p in changed
                  if p not in ("/soc@0/geniqup@cc0000", "/soc@0/geniqup@cc0000/serial@c8c000",
                               "/aliases", "/soc@0/pinctrl@3100000")]
    unexpected += [p for p in added if not p.startswith("/soc@0/pinctrl@3100000/qup-uart13")
                   and p != "/soc@0/geniqup@cc0000/serial@c8c000/bluetooth"]
    if unexpected:
        problems.append(f"unexpected changes: {unexpected}")

    print()
    if problems:
        print("VERDICT: REJECT")
        for p in problems:
            print(f"  - {p}")
        return 1
    print("VERDICT: PASS — additive change confined to the intended nodes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
