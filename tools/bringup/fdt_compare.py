#!/usr/bin/env python3
"""Semantic FDT comparison with an explicit, per-run allowlist.

Compares a baseline DTB (the verified installed working tree) with a candidate
DTB (working tree + subsystem additions).  Every node/property addition,
removal or change outside the allowlist is reported as UNEXPECTED and makes the
run fail, so an offline DTB build cannot silently regress the verified
display / touch / storage / wireless nodes.

Usage:
    fdt_compare.py BASE.dtb CANDIDATE.dtb ALLOWLIST.json [--json OUT]

Allowlist JSON shape (all keys optional):
    {
      "added_prefixes": ["/soc@0/remoteproc@2400000/glink-edge/fastrpc", ...],
      "added_paths": ["/sound", ...],
      "removed_prefixes": [],
      "changed_props": {"/node/path": ["status", ...]},
      "added_props": {"/node/path": ["prop", ...]},
      "ignore_props": ["phandle"]          # global property names to ignore
    }
"""

import json
import struct
import sys

FDT_MAGIC = 0xD00DFEED
BEGIN_NODE, END_NODE, PROP, NOP, END = 1, 2, 3, 4, 9


def parse(blob):
    magic, totalsize, off_struct, off_strings, off_rsv, version, last_comp, \
        cpuid, size_strings, size_struct = struct.unpack_from(">10I", blob, 0)
    if magic != FDT_MAGIC:
        raise SystemExit("not an FDT blob")
    strings = blob[off_strings:off_strings + size_strings]
    pos = off_struct
    stack = []
    tree = {}
    cur = None
    while True:
        token = struct.unpack_from(">I", blob, pos)[0]
        pos += 4
        if token == BEGIN_NODE:
            end = blob.index(b"\0", pos)
            name = blob[pos:end].decode("utf-8", "replace")
            pos = (end + 4) & ~3
            path = (stack[-1] if stack else "") + "/" + name if name else ""
            stack.append(path)
            cur = tree.setdefault(path, {})
        elif token == END_NODE:
            stack.pop()
            cur = tree.get(stack[-1]) if stack else None
        elif token == PROP:
            length, nameoff = struct.unpack_from(">II", blob, pos)
            pos += 8
            end = strings.index(b"\0", nameoff)
            name = strings[nameoff:end].decode("utf-8", "replace")
            value = bytes(blob[pos:pos + length])
            pos = (pos + length + 3) & ~3
            if cur is not None:
                cur[name] = value
        elif token == NOP:
            pass
        elif token == END:
            break
        else:
            raise SystemExit("corrupt FDT (token %d)" % token)
    return tree


def human(value):
    if not value:
        return "[]"
    try:
        text = value.rstrip(b"\0").decode("utf-8")
        if text and all(32 <= ord(c) < 127 or c in "\t\n" for c in text):
            return repr(text)
    except UnicodeDecodeError:
        pass
    return value.hex()


def under_any(path, prefixes):
    return any(path == p or path.startswith(p) for p in prefixes)


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if len(args) < 2:
        raise SystemExit(__doc__)
    base_path, cand_path = args[0], args[1]
    allow_path = args[2] if len(args) > 2 else None
    json_out = None
    if "--json" in sys.argv:
        json_out = sys.argv[sys.argv.index("--json") + 1]

    allow = {}
    if allow_path:
        with open(allow_path, "r", encoding="utf-8") as fh:
            allow = json.load(fh)

    added_prefixes = tuple(allow.get("added_prefixes", []))
    added_paths = set(allow.get("added_paths", []))
    removed_prefixes = tuple(allow.get("removed_prefixes", []))
    changed_props = {k: set(v) for k, v in allow.get("changed_props", {}).items()}
    added_props = {k: set(v) for k, v in allow.get("added_props", {}).items()}
    ignore_props = set(allow.get("ignore_props", ["phandle"]))

    base = parse(open(base_path, "rb").read())
    cand = parse(open(cand_path, "rb").read())

    report = {
        "base": base_path,
        "candidate": cand_path,
        "nodes_base": len(base),
        "nodes_candidate": len(cand),
        "added_nodes": [],
        "removed_nodes": [],
        "added_props": [],
        "removed_props": [],
        "changed_props": [],
        "unexpected": [],
    }

    for path in cand:
        if path not in base:
            if under_any(path, added_prefixes) or path in added_paths:
                report["added_nodes"].append(path)
            else:
                report["added_nodes"].append(path)
                report["unexpected"].append(["added_node", path, ""])
            continue
        for name in cand[path]:
            if name in ignore_props:
                continue
            if name not in base[path]:
                if name in added_props.get(path, ()):
                    report["added_props"].append([path, name])
                else:
                    report["added_props"].append([path, name])
                    report["unexpected"].append(["added_prop", path, name])
            elif cand[path][name] != base[path][name]:
                if name in changed_props.get(path, ()):
                    report["changed_props"].append(
                        [path, name, human(base[path][name]), human(cand[path][name])])
                else:
                    report["changed_props"].append(
                        [path, name, human(base[path][name]), human(cand[path][name])])
                    report["unexpected"].append(["changed_prop", path, name])
        for name in base[path]:
            if name in ignore_props or name in cand[path]:
                continue
            report["removed_props"].append([path, name])
            if not under_any(path, removed_prefixes):
                report["unexpected"].append(["removed_prop", path, name])

    for path in base:
        if path in cand:
            continue
        report["removed_nodes"].append(path)
        if not under_any(path, removed_prefixes):
            report["unexpected"].append(["removed_node", path, ""])

    if json_out:
        with open(json_out, "w", encoding="utf-8") as fh:
            json.dump(report, fh, indent=2, sort_keys=True)
            fh.write("\n")

    print("base=%d candidate=%d added=%d removed=%d changed=%d unexpected=%d" % (
        len(base), len(cand), len(report["added_nodes"]),
        len(report["removed_nodes"]), len(report["changed_props"]),
        len(report["unexpected"])))
    for kind, path, name in report["unexpected"]:
        print("  ! %-12s %s%s" % (kind, path, (":" + name) if name else ""))
    if report["unexpected"]:
        print("RESULT: FAIL (unexpected differences outside allowlist)")
        return 1
    print("RESULT: PASS (all differences are inside the declared allowlist)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
