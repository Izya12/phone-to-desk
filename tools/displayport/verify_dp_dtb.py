#!/usr/bin/env python3
"""Structural diff of two DTBs using pylibfdt (adds/removes/property changes).

Usage: verify_dp_dtb.py BASE.dtb VARIANT.dtb
Prints added/removed nodes and per-property additions/removals/changes.
Exit code 0 always; feed the output into the evidence notes.
"""
import sys
import libfdt


def load(path):
    f = libfdt.Fdt(open(path, "rb").read())
    out = {}

    def walk(off, path_prefix):
        try:
            name = f.get_name(off)
        except libfdt.FdtException:
            name = ""
        p = path_prefix + ("/" + name if name else "")
        props = {}
        try:
            po = f.first_property_offset(off)
            while po is not None:
                pr = f.get_property_by_offset(po)
                props[pr.name] = bytes(pr)
                try:
                    po = f.next_property_offset(po)
                except libfdt.FdtException:
                    po = None
        except libfdt.FdtException:
            pass
        out[p] = props
        try:
            child = f.first_subnode(off)
        except libfdt.FdtException:
            return
        while child >= 0:
            walk(child, p)
            try:
                child = f.next_subnode(child)
            except libfdt.FdtException:
                break

    walk(f.path_offset("/", 0), "")
    return out


a = load(sys.argv[1])
b = load(sys.argv[2])
added = sorted(set(b) - set(a))
removed = sorted(set(a) - set(b))
print(f"nodes base={len(a)} variant={len(b)} added={len(added)} removed={len(removed)}")
for p in added:
    print(f" + {p}")
for p in removed:
    print(f" - {p}")
print("property changes:")
for p in sorted(set(a) & set(b)):
    for k in sorted(set(b[p]) - set(a[p])):
        print(f" + {p}:{k} = {b[p][k].hex()}")
    for k in sorted(set(a[p]) - set(b[p])):
        print(f" - {p}:{k}")
    for k in sorted(set(a[p]) & set(b[p])):
        if a[p][k] != b[p][k]:
            print(f" ~ {p}:{k} {a[p][k].hex()} -> {b[p][k].hex()}")
