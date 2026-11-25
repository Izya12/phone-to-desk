#!/usr/bin/env python3
"""Semantic (path-based) comparison of two FDT/DTB blobs, structure-preserving.

Pure Python (no pylibfdt dependency) so it runs on the host.  Prints every
node/property addition, removal and change, and checks that all differences
fall inside an explicit allowlist of expected DP-2p paths; everything else is
reported as UNEXPECTED (the caller must treat that as a failure).

Usage:
    fdt_semantic_compare.py BASE.dtb VARIANT.dtb [--allow-ramoops] [--json]

Exit code 0 when every difference is inside the allowlist, 1 otherwise.
"""
import json
import struct
import sys

FDT_MAGIC = 0xD00DFEED
BEGIN_NODE, END_NODE, PROP, NOP, END = 1, 2, 3, 4, 9

# Expected DP-2p additions (all under these paths are allowed to be added).
ALLOW_ADDED_PREFIXES = (
    "/reserved-memory/ramoops@a9800000",
    "/soc@0/geniqup@8c0000/i2c@890000/typec-mux@42",
    "/soc@0/pinctrl@3100000/fsa-usbc-ana-en",
    "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/altmodes",
    "/soc@0/spmi@c440000/pmic@2/typec@1500/connector/ports/port@2",
)
ALLOW_CHANGED_PROPS = {
    "/soc@0/display-subsystem@ae00000/displayport-controller@ae90000": {"status"},
    "/soc@0/display-subsystem@ae00000/displayport-controller@ae90000/ports/port@1/endpoint": {"data-lanes"},
    "/soc@0/geniqup@8c0000": {"status"},
    "/soc@0/geniqup@8c0000/i2c@890000": {"status", "clock-frequency"},
}
ALLOW_ADDED_PROPS = {
    "/soc@0/display-subsystem@ae00000/displayport-controller@ae90000/ports/port@1/endpoint": {"data-lanes"},
    "/soc@0/geniqup@8c0000/i2c@890000": {"clock-frequency"},
}


def parse(blob):
    magic, totalsize, off_struct, off_strings, off_rsv, version, last_comp, cpuid, size_strings, size_struct = struct.unpack_from(">10I", blob, 0)
    if magic != FDT_MAGIC:
        raise SystemExit("not an FDT blob")
    strings = blob[off_strings:off_strings + size_strings]
    pos = off_struct
    path = ""
    tree = {}
    stack = []
    while True:
        token = struct.unpack_from(">I", blob, pos)[0]
        pos += 4
        if token == BEGIN_NODE:
            end = blob.index(b"\0", pos)
            name = blob[pos:end].decode("utf-8", "replace")
            pos = (end + 4) & ~3
            if name:
                path = (stack[-1] if stack else "") + "/" + name
            else:
                path = ""
            stack.append(path)
            tree[path] = {}
        elif token == END_NODE:
            stack.pop()
        elif token == PROP:
            length, nameoff = struct.unpack_from(">II", blob, pos)
            pos += 8
            val = blob[pos:pos + length]
            pos = (pos + length + 3) & ~3
            nend = strings.index(b"\0", nameoff)
            pname = strings[nameoff:nend].decode()
            tree[stack[-1]][pname] = bytes(val)
        elif token == NOP:
            continue
        elif token == END:
            break
        else:
            raise SystemExit(f"bad FDT token {token} at {pos}")
    return tree


def in_prefix(path, prefixes):
    return any(path == p or path.startswith(p + "/") for p in prefixes)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) != 2:
        raise SystemExit(__doc__)
    base = parse(open(args[0], "rb").read())
    var = parse(open(args[1], "rb").read())
    added = sorted(set(var) - set(base))
    removed = sorted(set(base) - set(var))
    unexpected = []
    report = {"base": args[0], "variant": args[1],
              "nodes": {"base": len(base), "variant": len(var), "added": len(added), "removed": len(removed)},
              "added_nodes": added, "removed_nodes": removed,
              "added_props": [], "removed_props": [], "changed_props": []}
    for p in removed:
        unexpected.append(("removed_node", p))
    for p in added:
        if not in_prefix(p, ALLOW_ADDED_PREFIXES):
            unexpected.append(("unexpected_added_node", p))
    for p in sorted(set(base) & set(var)):
        b, v = base[p], var[p]
        allow_add = ALLOW_ADDED_PROPS.get(p, set())
        allow_chg = ALLOW_CHANGED_PROPS.get(p, set())
        for k in sorted(set(v) - set(b)):
            report["added_props"].append([p, k, v[k].hex()])
            if k not in allow_add:
                unexpected.append(("unexpected_added_prop", p, k))
        for k in sorted(set(b) - set(v)):
            report["removed_props"].append([p, k])
            unexpected.append(("removed_prop", p, k))
        for k in sorted(set(b) & set(v)):
            if b[k] != v[k]:
                report["changed_props"].append([p, k, b[k].hex(), v[k].hex()])
                if k not in allow_chg:
                    unexpected.append(("unexpected_changed_prop", p, k))
    report["unexpected"] = unexpected
    if "--json" in sys.argv:
        print(json.dumps(report, indent=2))
    else:
        print(f"nodes base={len(base)} variant={len(var)} added={len(added)} removed={len(removed)}")
        for p in added:
            print(f"  + {p}")
        for p in removed:
            print(f"  - {p}")
        for p, k, val in report["added_props"]:
            print(f"  + {p}:{k} = {val}")
        for p, k in report["removed_props"]:
            print(f"  - {p}:{k}")
        for p, k, bv, vv in report["changed_props"]:
            print(f"  ~ {p}:{k} {bv} -> {vv}")
        if unexpected:
            print("UNEXPECTED DIFFERENCES:")
            for item in unexpected:
                print("   !", *item)
        else:
            print("ALL DIFFERENCES ARE WITHIN THE EXPECTED DP-2p / ramoops ALLOWLIST")
    raise SystemExit(1 if unexpected else 0)


if __name__ == "__main__":
    main()
