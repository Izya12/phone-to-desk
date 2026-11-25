#!/usr/bin/env python3
"""Minimal flattened-device-tree (FDT) dumper, stdlib only.

Prints the node tree (optionally filtered) with properties decoded as ASCII
strings when printable, otherwise hex. Used to inspect the DTB that ABL actually
passed to the pmOS kernel (dumped by the initramfs as fdt.dtb).

Usage: python tools/phase3/fdt_dump.py FILE.dtb [--filter ufs] [--max-depth 4]
"""
import argparse
import struct
import sys

FDT_MAGIC = 0xD00DFEED


class Fdt:
    def __init__(self, data: bytes):
        (magic, totalsize, off_struct, off_strings, off_rsv, version,
         last_comp, boot_cpuid, size_strings, size_struct) = struct.unpack(
            ">10I", data[:40])
        if magic != FDT_MAGIC:
            raise ValueError(f"bad FDT magic 0x{magic:08x}")
        self.data = data
        self.struct = data[off_struct:off_struct + size_struct]
        self.strings = data[off_strings:off_strings + size_strings]

    def _string(self, off: int) -> str:
        end = self.strings.find(b"\x00", off)
        return self.strings[off:end].decode("utf-8", "replace")

    def nodes(self):
        """Yield (path, props dict, depth) in tree order."""
        pos = 0
        stack = []
        while pos + 4 <= len(self.struct):
            (tok,) = struct.unpack(">I", self.struct[pos:pos + 4])
            pos += 4
            if tok == 0x1:  # BEGIN_NODE
                end = self.struct.find(b"\x00", pos)
                name = self.struct[pos:end].decode("utf-8", "replace")
                pos = (end + 4) & ~3
                stack.append(name)
                yield ("/" + "/".join(stack), {}, len(stack))
            elif tok == 0x2:  # END_NODE
                if stack:
                    stack.pop()
            elif tok == 0x3:  # PROP
                (length, nameoff) = struct.unpack(">II",
                                                  self.struct[pos:pos + 8])
                pos += 8
                value = self.struct[pos:pos + length]
                pos = (pos + length + 3) & ~3
                yield (None, {self._string(nameoff): value}, len(stack))
            elif tok == 0x4:  # NOP
                continue
            elif tok == 0x9:  # END
                break
            else:
                raise ValueError(f"bad token 0x{tok:x}")


def fmt(value: bytes, name: str = "") -> str:
    if not value:
        return "<empty>"
    try:
        txt = value.decode("utf-8")
        if all(32 <= ord(c) < 127 or c in "\t\n" for c in txt):
            return repr(txt)
    except UnicodeDecodeError:
        pass
    if name in ("clocks", "freq-table-hz", "interconnects", "resets",
                "power-domains", "iommus", "reg", "dmas", "phys",
                "operating-points-v2-hz", "opp-hz", "opp-microvolt"):
        if len(value) % 4 == 0:
            vals = struct.unpack(f">{len(value)//4}I", value)
            return "[" + " ".join(str(v) for v in vals) + "]"
    if len(value) == 4:
        return f"<0x{struct.unpack('>I', value)[0]:08x}>"
    if len(value) == 8:
        return f"<0x{struct.unpack('>Q', value)[0]:016x}>"
    return "<" + " ".join(f"{b:02x}" for b in value[:32]) + ("" if len(value) <= 32 else " ...") + ">"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dtb")
    ap.add_argument("--filter", default="")
    ap.add_argument("--max-depth", type=int, default=3)
    ap.add_argument("--full", action="store_true")
    args = ap.parse_args()

    data = open(args.dtb, "rb").read()
    fdt = Fdt(data)
    print(f"# {args.dtb}: totalsize={len(data)}")
    cur_path = None
    cur_props = {}
    for path, props, depth in fdt.nodes():
        if path is not None:
            if cur_path is not None and cur_props:
                emit(cur_path, cur_props, args)
            cur_path = path
            cur_props = {}
        else:
            cur_props.update(props)
    if cur_path is not None:
        emit(cur_path, cur_props, args)


def emit(path, props, args):
    if args.filter and args.filter not in path:
        return
    depth = path.count("/")
    if not args.full and depth > args.max_depth:
        return
    print(path)
    for k, v in props.items():
        print(f"    {k} = {fmt(v, k)}")


if __name__ == "__main__":
    sys.exit(main())
