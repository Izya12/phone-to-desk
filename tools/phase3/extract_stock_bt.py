#!/usr/bin/env python3
"""Extract every flattened device tree from stock Android boot/dtbo images and
report Bluetooth-relevant nodes and properties.

Read-only offline tooling: it opens the named images, scans for the FDT magic,
validates totalsize, and prints node paths whose name or `compatible` mentions
bluetooth / wcn3990 / qca. Used to recover the board's real UART, regulator and
GPIO wiring instead of copying another OnePlus model's values.

Usage: extract_stock_bt.py FILE [FILE ...]
"""

import struct
import sys

FDT_MAGIC = struct.pack(">I", 0xD00DFEED)
INTEREST = (b"bluetooth", b"wcn3990", b"qca,", b"bt-", b"bt,")


def find_fdts(blob):
    """Yield (offset, totalsize) for every plausible FDT in the blob."""
    pos = 0
    while True:
        idx = blob.find(FDT_MAGIC, pos)
        if idx < 0:
            return
        pos = idx + 4
        if idx + 40 > len(blob):
            continue
        totalsize, off_struct, off_strings = struct.unpack_from(">3I", blob, idx + 4)
        version = struct.unpack_from(">I", blob, idx + 20)[0]
        size_strings, size_struct = struct.unpack_from(">2I", blob, idx + 32)
        if not (0x100 <= totalsize <= 0x400000):
            continue
        if version not in (16, 17):
            continue
        if idx + totalsize > len(blob):
            continue
        if not (40 <= off_struct < totalsize and 40 <= off_strings < totalsize):
            continue
        if size_struct == 0 or size_strings == 0:
            continue
        if off_struct + size_struct > totalsize or off_strings + size_strings > totalsize:
            continue
        yield idx, totalsize


def walk(dtb):
    """Return {path: {prop: value}} plus node order, for one FDT blob."""
    off_struct, off_strings = struct.unpack_from(">2I", dtb, 8)
    size_strings, size_struct = struct.unpack_from(">2I", dtb, 32)
    struct_blk = dtb[off_struct:off_struct + size_struct]
    strings = dtb[off_strings:off_strings + size_strings]

    def name_at(off):
        end = strings.find(b"\x00", off)
        return strings[off:end]

    tree, stack, pos = {}, [], 0
    while pos + 4 <= len(struct_blk):
        (tok,) = struct.unpack_from(">I", struct_blk, pos)
        pos += 4
        if tok == 0x1:
            end = struct_blk.find(b"\x00", pos)
            stack.append(struct_blk[pos:end])
            path = b"/" + b"/".join([p for p in stack if p])
            tree[path] = {}
            pos = (end + 4) & ~3
        elif tok == 0x2:
            if stack:
                stack.pop()
        elif tok == 0x3:
            length, nameoff = struct.unpack_from(">II", struct_blk, pos)
            pos += 8
            value = struct_blk[pos:pos + length]
            pos = (pos + length + 3) & ~3
            path = b"/" + b"/".join([p for p in stack if p])
            tree.setdefault(path, {})[name_at(nameoff)] = value
        elif tok == 0x4:
            continue
        elif tok == 0x9:
            break
        else:
            raise ValueError(f"bad token 0x{tok:x}")
    return tree


def printable(raw):
    if all(32 <= byte < 127 or byte == 0 for byte in raw):
        return raw.rstrip(b"\x00").decode("ascii", "replace")
    cells = [f"0x{word:08x}" for word in struct.unpack(f">{len(raw)//4}I",
                                                       raw[:len(raw)//4*4])]
    return " ".join(cells) if cells else raw.hex()


def main():
    for path in sys.argv[1:]:
        blob = open(path, "rb").read()
        print(f"=== {path} ({len(blob)} bytes) ===")
        for offset, size in find_fdts(blob):
            dtb = blob[offset:offset + size]
            try:
                tree = walk(dtb)
            except Exception as exc:                       # noqa: BLE001
                print(f"  @0x{offset:x}: parse failed: {exc}")
                continue
            hits = []
            for node, props in tree.items():
                comp = props.get(b"compatible", b"")
                low = node.lower()
                if any(tok in low for tok in INTEREST) or \
                   any(tok in comp.lower() for tok in INTEREST):
                    hits.append((node, props))
            print(f"  @0x{offset:x} size={size} nodes={len(tree)} "
                  f"bluetooth-hits={len(hits)}")
            for node, props in hits:
                print(f"    NODE {node.decode('utf-8', 'replace')}")
                for prop, value in props.items():
                    print(f"      {prop.decode('utf-8', 'replace')} = "
                          f"{printable(value)}")
            if not hits:
                # show which serial nodes exist, to locate the BT UART candidate
                serials = [n for n in tree if b"serial@" in n or b"uart" in n.lower()]
                if serials:
                    print("    serial-like nodes: " +
                          ", ".join(s.decode('utf-8', 'replace') for s in serials[:12]))


if __name__ == "__main__":
    main()
