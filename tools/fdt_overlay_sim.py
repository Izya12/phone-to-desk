#!/usr/bin/env python3
"""Faithful re-implementation of the libfdt device-tree overlay algorithm.

Reference implementation: dtc/libfdt `fdt_overlay.c` (GPL-2.0-or-later OR
BSD-2-Clause, Copyright 2016 Free Electrons / NextThing Co.), read-only use as
a specification for this project.

Implements, in the same order as `fdt_overlay_apply()`:
  1. overlay_adjust_local_phandles  (add base max-phandle to overlay phandles)
  2. overlay_update_local_references(__local_fixups__ offset arrays)
  3. overlay_fixup_phandles         (label -> base __symbols__ path -> phandle)
  4. overlay_merge                  (fragment target + __overlay__ merge)

Not implemented (cannot change success/failure of the steps above):
  * overlay_prevent_phandle_overwrite (only rewrites phandle values)
  * overlay_symbol_update            (only feeds later overlays)

This is a simulator, not libfdt: it demonstrates the deterministic outcome of
the format rules on a given pair of blobs. The device bootloader uses its own
implementation; that is why the runbook treats the on-device result as the
experiment and this file as offline evidence.

CLI:
  python tools/fdt_overlay_sim.py --base <dtb> --overlay <dtbo-entry-blob> \
      [--overlay-entry-index N] [--json out.json]
"""
import argparse
import hashlib
import json
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
DT_TABLE_MAGIC = 0xD7B7AB1E
FDT_ERR_NOTFOUND = 1
FDT_ERR_BADOVERLAY = 9
FDT_ERR_NOPHANDLES = 15


def sha(b):
    return hashlib.sha256(b).hexdigest()


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


class FdtError(Exception):
    def __init__(self, code, message, **kw):
        super().__init__(message)
        self.code = code
        self.message = message
        self.extra = kw


class Node:
    __slots__ = ("name", "off", "props", "children", "parent")

    def __init__(self, name, off, parent=None):
        self.name = name
        self.off = off
        self.props = {}      # name -> (value_offset_in_blob, length)
        self.children = []
        self.parent = parent

    def child(self, name):
        for c in self.children:
            if c.name == name:
                return c
        return None

    def path(self):
        parts, n = [], self
        while n is not None and n.parent is not None:
            parts.append(n.name)
            n = n.parent
        return "/" + "/".join(reversed(parts)) if parts else "/"


class Fdt:
    """Parsed, byte-patchable FDT blob."""

    def __init__(self, blob):
        self.blob = bytearray(blob)
        self.root = None
        self.valid = False
        self.notes = []
        self._parse()

    # -- structural parsing -------------------------------------------------
    def _parse(self):
        b = self.blob
        if len(b) < 40 or bytes(b[0:4]) != FDT_MAGIC:
            self.notes.append("bad magic")
            return
        totalsize = be32(b, 4)
        if totalsize != len(b):
            self.notes.append("totalsize %d != file length %d (truncated/section view)" %
                              (totalsize, len(b)))
        o_struct, o_strings = be32(b, 8), be32(b, 12)
        o_rsvmap = be32(b, 16)
        size_strings, size_struct = be32(b, 32), be32(b, 36)
        if o_struct + size_struct > len(b) or o_strings + size_strings > len(b):
            self.notes.append("struct/strings block out of bounds")
            return
        strings = bytes(b[o_strings:o_strings + size_strings])
        pos = o_struct
        end = o_struct + size_struct
        stack = []
        depth = 0
        root = None
        while pos + 4 <= end:
            tok = be32(b, pos)
            pos += 4
            if tok == 1:                                  # FDT_BEGIN_NODE
                e = b.find(b"\x00", pos)
                if e < 0 or e > end:
                    self.notes.append("unterminated node name")
                    return
                name = bytes(b[pos:e]).decode("utf-8", "replace")
                pos = (e + 4) & ~3
                node = Node(name, pos - 4, stack[-1] if stack else None)
                if stack:
                    stack[-1].children.append(node)
                else:
                    root = node
                stack.append(node)
                depth += 1
            elif tok == 2:                                # FDT_END_NODE
                if not stack:
                    self.notes.append("END_NODE with empty stack")
                    return
                stack.pop()
                depth -= 1
            elif tok == 3:                                # FDT_PROP
                if pos + 8 > end:
                    self.notes.append("truncated property header")
                    return
                ln, nameoff = be32(b, pos), be32(b, pos + 4)
                pos += 8
                if nameoff >= len(strings):
                    self.notes.append("property name offset out of range")
                    return
                ne = strings.find(b"\x00", nameoff)
                pname = strings[nameoff:ne].decode("utf-8", "replace") if ne >= 0 else "?"
                if not stack:
                    self.notes.append("property outside any node")
                    return
                stack[-1].props[pname] = (pos, ln)
                pos = (pos + ln + 3) & ~3
            elif tok == 4:                                # FDT_NOP
                continue
            elif tok == 9:                                # FDT_END
                self.valid = (depth == 0 and root is not None and stack == [])
                self.root = root
                self.rsvmap_off = o_rsvmap
                return
            else:
                self.notes.append("bad token 0x%x at %d" % (tok, pos - 4))
                return
        self.notes.append("no FDT_END token")

    # -- helpers -----------------------------------------------------------
    def iter_nodes(self):
        if self.root is None:
            return
        stack = [self.root]
        while stack:
            n = stack.pop()
            yield n
            stack.extend(reversed(n.children))

    def find(self, path):
        if self.root is None or not path.startswith("/"):
            return None
        node = self.root
        for part in [p for p in path.split("/") if p]:
            node = node.child(part)
            if node is None:
                return None
        return node

    def getprop(self, node, name):
        if node is None or name not in node.props:
            return None
        off, ln = node.props[name]
        return bytes(self.blob[off:off + ln])

    def put_u32(self, value_off, value):
        struct.pack_into(">I", self.blob, value_off, value & 0xFFFFFFFF)

    def phandle(self, node):
        for nm in ("phandle", "linux,phandle"):
            off, ln = node.props.get(nm, (0, 0))
            if ln == 4:
                return be32(self.blob, off)
        return 0

    def max_phandle(self):
        m = 0
        for n in self.iter_nodes():
            p = self.phandle(n)
            if p > m:
                m = p
        return m

    def by_phandle(self, ph):
        for n in self.iter_nodes():
            if self.phandle(n) == ph:
                return n
        return None


# ---------------------------------------------------------------- overlay steps
def adjust_local_phandles(ov, delta):
    """libfdt overlay_adjust_local_phandles/overlay_adjust_node_phandles."""
    count = 0
    for n in ov.iter_nodes():
        for nm in ("phandle", "linux,phandle"):
            if nm not in n.props:
                continue
            off, ln = n.props[nm]
            if ln != 4:
                raise FdtError(FDT_ERR_BADOVERLAY, "malformed %s property" % nm)
            val = be32(ov.blob, off)
            if val + delta > 0xFFFFFFFF or val + delta == 0xFFFFFFFF:
                raise FdtError(FDT_ERR_NOPHANDLES, "phandle overflow")
            ov.put_u32(off, val + delta)
            count += 1
    return count


def update_local_references(ov, delta):
    """libfdt overlay_update_local_references via /__local_fixups__ mirror tree."""
    fixups = ov.find("/__local_fixups__")
    if fixups is None:
        return 0

    patched = [0]

    def walk(tree_node, fixup_node):
        for pname, (off, ln) in fixup_node.props.items():
            if ln % 4:
                raise FdtError(FDT_ERR_BADOVERLAY, "local fixup %r length %% 4" % pname)
            targets = tree_node.props.get(pname)
            if targets is None:
                raise FdtError(FDT_ERR_BADOVERLAY,
                               "local fixup for missing property %r" % pname)
            toff, tlen = targets
            for i in range(0, ln, 4):
                poffset = be32(ov.blob, off + i)
                if tlen < 4 or poffset > tlen - 4:
                    raise FdtError(FDT_ERR_BADOVERLAY, "local fixup out of range")
                cur = be32(ov.blob, toff + poffset)
                ov.put_u32(toff + poffset, cur + delta)
                patched[0] += 1
        for child in fixup_node.children:
            tchild = tree_node.child(child.name)
            if tchild is None:
                raise FdtError(FDT_ERR_BADOVERLAY,
                               "local fixup child %r missing in overlay" % child.name)
            walk(tchild, child)

    walk(ov.root, fixups)
    return patched[0]


def parse_fixup_entry(s):
    """Parse one '<path>:<name>:<offset>' string (libfdt overlay_parse_fixup_entry)."""
    if ":" not in s:
        raise FdtError(FDT_ERR_BADOVERLAY, "fixup entry without ':'")
    path, rest = s.split(":", 1)
    if ":" not in rest:
        raise FdtError(FDT_ERR_BADOVERLAY, "fixup entry without second ':'")
    name, off_s = rest.split(":", 1)
    if not name or not off_s or not off_s[0].isdigit() or not off_s.isdigit():
        raise FdtError(FDT_ERR_BADOVERLAY, "malformed fixup offset %r" % off_s)
    return path, name, int(off_s)


def fixup_phandles(base, ov):
    """libfdt overlay_fixup_phandles. Returns (patches, labels_resolved)."""
    fixups = ov.find("/__fixups__")
    if fixups is None:
        return 0, 0
    symbols = base.find("/__symbols__")
    stats = {"labels_total": len(fixups.props), "labels_resolved": 0,
             "entries_total": 0, "entries_patched": 0, "missing_labels": [],
             "bad_entries": []}
    for label in sorted(fixups.props):
        off, ln = fixups.props[label]
        raw = bytes(ov.blob[off:off + ln])
        entries = [e for e in raw.split(b"\x00") if e]
        stats["entries_total"] += len(entries)
        if symbols is None:
            raise FdtError(FDT_ERR_NOTFOUND,
                           "base has no /__symbols__ node (label %r cannot resolve)" % label)
        symbol_path = base.getprop(symbols, label)
        if symbol_path is None:
            stats["missing_labels"].append(label)
            raise FdtError(FDT_ERR_NOTFOUND,
                           "label %r: base /__symbols__ has no such symbol" % label,
                           label=label, stats=stats)
        spath = symbol_path.split(b"\x00")[0].decode()
        snode = base.find(spath)
        if snode is None:
            raise FdtError(FDT_ERR_NOTFOUND,
                           "label %r: symbol path %r not present in base" % (label, spath))
        ph = base.phandle(snode)
        if ph == 0:
            raise FdtError(FDT_ERR_NOTFOUND,
                           "label %r: base node %r has no phandle" % (label, spath))
        stats["labels_resolved"] += 1
        for ent in entries:
            try:
                path, name, poffset = parse_fixup_entry(ent.decode())
            except FdtError as e:
                stats["bad_entries"].append(ent.decode("utf-8", "replace"))
                raise
            fnode = ov.find(path)
            if fnode is None:
                raise FdtError(FDT_ERR_BADOVERLAY,
                               "fixup target path %r not present in overlay" % path)
            if name not in fnode.props:
                raise FdtError(FDT_ERR_BADOVERLAY,
                               "fixup target property %r.%r not present" % (path, name))
            voff, vlen = fnode.props[name]
            if poffset + 4 > vlen:
                raise FdtError(FDT_ERR_BADOVERLAY,
                               "fixup offset %d outside %r.%r" % (poffset, path, name))
            ov.put_u32(voff + poffset, ph)
            stats["entries_patched"] += 1
    return stats


# ------------------------------------------------------------------- merging
def to_tree(fdt, node):
    return {"name": node.name,
            "props": {k: fdt.getprop(node, k) for k in node.props},
            "children": [to_tree(fdt, c) for c in node.children],
            "phandle": fdt.phandle(node),
            "path": node.path()}


def target_node(base, ov, fragment):
    """libfdt overlay_get_target_phandle / target-path resolution."""
    t = ov.getprop(fragment, "target")
    if t is not None:
        if len(t) != 4 or be32(t, 0) in (0xFFFFFFFF,):
            raise FdtError(FDT_ERR_BADOVERLAY, "malformed/unsuffixed fragment target")
        ph = be32(t, 0)
        n = base.by_phandle(ph)
        if n is None:
            raise FdtError(FDT_ERR_NOTFOUND, "target phandle 0x%x not in base" % ph)
        return n
    tp = ov.getprop(fragment, "target-path")
    if tp is None:
        raise FdtError(FDT_ERR_BADOVERLAY, "fragment has neither target nor target-path")
    n = base.find(tp.split(b"\x00")[0].decode())
    if n is None:
        raise FdtError(FDT_ERR_NOTFOUND, "target-path %r not in base" % tp)
    return n


def merge_node(dst, src, stats):
    for k, v in src["props"].items():
        dst["props"][k] = v
        stats["props_merged"] += 1
    for sc in src["children"]:
        existing = next((c for c in dst["children"] if c["name"] == sc["name"]), None)
        if existing is None:
            new = {"name": sc["name"], "props": {}, "children": [], "phandle": sc["phandle"],
                   "path": dst["path"].rstrip("/") + "/" + sc["name"]}
            dst["children"].append(new)
            stats["nodes_created"] += 1
            existing = new
        else:
            stats["nodes_existing"] += 1
        merge_node(existing, sc, stats)


def overlay_merge(base, ov):
    """libfdt overlay_merge; returns (stats, fragment target list)."""
    stats = {"fragments": 0, "fragments_applied": 0, "props_merged": 0,
             "nodes_created": 0, "nodes_existing": 0}
    targets = []
    root_dict = to_tree(base, base.root)
    for frag in ov.root.children:
        ovl = frag.child("__overlay__")
        if ovl is None:
            continue
        stats["fragments"] += 1
        target = target_node(base, ov, frag)
        targets.append({"fragment": frag.path(), "target": target.path()})
        dst = find_dict(root_dict, target.path())
        if dst is None:
            raise FdtError(FDT_ERR_NOTFOUND, "target %r missing in merged tree" % target.path())
        merge_node(dst, to_tree(ov, ovl), stats)
        stats["fragments_applied"] += 1
    stats["nodes_after"] = count_dict(root_dict)
    stats["nodes_before"] = count_dict(to_tree(base, base.root))
    return stats, targets, root_dict


def find_dict(root, path):
    if path == "/":
        return root
    node = root
    for part in [p for p in path.split("/") if p]:
        node = next((c for c in node["children"] if c["name"] == part), None)
        if node is None:
            return None
    return node


def count_dict(node):
    return 1 + sum(count_dict(c) for c in node["children"])


def apply_overlay(base_blob, overlay_blob):
    """Run the four steps. Returns dict with success flag and detailed report."""
    base = Fdt(base_blob)
    ov = Fdt(overlay_blob)
    report = {"base_sha256": sha(base_blob), "overlay_sha256": sha(overlay_blob),
              "base_valid": base.valid, "overlay_valid": ov.valid,
              "base_nodes": sum(1 for _ in base.iter_nodes()),
              "overlay_nodes": sum(1 for _ in ov.iter_nodes()),
              "base_max_phandle": base.max_phandle()}
    if not (base.valid and ov.valid):
        report.update({"success": False, "stage": "parse",
                       "error": "invalid FDT", "notes": base.notes + ov.notes})
        return report
    stage = "parse"
    try:
        stage = "adjust_local_phandles"
        report["phandles_shifted"] = adjust_local_phandles(ov, report["base_max_phandle"])
        stage = "update_local_references"
        report["local_refs_patched"] = update_local_references(ov, report["base_max_phandle"])
        stage = "fixup_phandles"
        report["fixups"] = fixup_phandles(base, ov)
        stage = "merge"
        stats, targets, merged = overlay_merge(base, ov)
        report.update({"success": True, "stage": "complete", "merge": stats,
                       "targets_total": len(targets),
                       "targets_sample": targets[:6]})
    except FdtError as e:
        report.update({"success": False, "stage": stage,
                       "error": e.message, "error_code": e.code})
        report.update(e.extra)
    return report


def dtbo_entry_blob(path, index):
    data = open(path, "rb").read()
    if be32(data, 0) != DT_TABLE_MAGIC:
        raise SystemExit("%s: not a DTBO table" % path)
    entry_size = be32(data, 12)
    count = be32(data, 16)
    eo = be32(data, 20)
    if index >= count:
        raise SystemExit("entry %d out of range (%d)" % (index, count))
    off = eo + index * entry_size
    size, dt_off = be32(data, off), be32(data, off + 4)
    ident, rev = be32(data, off + 8), be32(data, off + 12)
    return {"blob": data[dt_off:dt_off + size], "size": size, "id": ident, "rev": rev}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", required=True, help="FDT blob (dtb) file")
    ap.add_argument("--base-offset", type=int, default=0, help="offset of FDT in file")
    ap.add_argument("--base-size", type=int, default=None, help="FDT length")
    ap.add_argument("--overlay", required=True, help="dtbo.img or raw overlay FDT")
    ap.add_argument("--overlay-entry-index", type=int, default=1)
    ap.add_argument("--json")
    a = ap.parse_args()

    raw = open(a.base, "rb").read()
    size = a.base_size or be32(raw, a.base_offset + 4)
    base_blob = raw[a.base_offset:a.base_offset + size]
    entry = dtbo_entry_blob(a.overlay, a.overlay_entry_index)
    rep = apply_overlay(base_blob, entry["blob"])
    rep["overlay_entry"] = {"index": a.overlay_entry_index, "size": entry["size"],
                            "id": entry["id"], "rev": entry["rev"]}
    print(json.dumps(rep, indent=2)[:6000])
    if a.json:
        with open(a.json, "w", encoding="utf-8") as f:
            json.dump(rep, f, indent=2)
    sys.exit(0 if rep.get("success") else 1)


if __name__ == "__main__":
    main()
