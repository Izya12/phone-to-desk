#!/usr/bin/env python3
"""Overlay-compatibility evidence for the GM1901 Phase 2 investigation.

Read-only. Answers, offline and deterministically:
  * does the stock base DTB in the boot image carry a __symbols__ node (needed
    for label-based DTBO overlay application, libfdt fdt_overlay_apply)?
  * do the DTBO overlay entries carry __fixups__ labels / target paths?
  * which overlay entry does this unit select (androidboot.dtbo_idx=1) and what
    selection metadata does it declare?
  * how many of that overlay's fixup labels and target paths resolve against the
    stock base DTB vs against the mainline DTB?

Usage: python tools/overlay_compat.py --json out.json
"""
import argparse
import json
import os
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def fdt_nodes(blob):
    """[{'depth','name','props':{name:bytes}}] with root at depth 1."""
    off_struct = be32(blob, 8)
    off_strings = be32(blob, 12)
    size_strings = be32(blob, 32)
    size_struct = be32(blob, 36)
    strings = blob[off_strings:off_strings + size_strings]
    pos = off_struct
    depth = 0
    out = []
    end = min(len(blob), off_struct + size_struct if size_struct else len(blob))
    while pos + 4 <= end:
        tok = be32(blob, pos)
        pos += 4
        if tok == 1:
            e = blob.find(b"\x00", pos)
            name = blob[pos:e].decode("utf-8", "replace") if e >= 0 else ""
            pos = (e + 4) & ~3 if e >= 0 else e
            depth += 1
            out.append({"depth": depth, "name": name or "/", "props": {}})
        elif tok == 2:
            depth -= 1
        elif tok == 3:
            ln = be32(blob, pos)
            nameoff = be32(blob, pos + 4)
            pos += 8
            val = blob[pos:pos + ln]
            pos = (pos + ln + 3) & ~3
            e = strings.find(b"\x00", nameoff)
            nm = strings[nameoff:e].decode("utf-8", "replace") if nameoff < len(strings) and e >= 0 else "?"
            if out:
                out[-1]["props"][nm] = val
        elif tok == 9:
            break
    return out


def node_paths(blob):
    """Absolute path set of every node in an FDT."""
    nodes = fdt_nodes(blob)
    paths = set()
    stack = []
    for n in nodes:
        d = n["depth"]
        if d - 1 <= len(stack):
            del stack[d - 1:]
        stack.append(n["name"] if d > 1 else "")
        p = "/" + "/".join(x for x in stack[1:] if x)
        paths.add(p if p != "/" else "/")
    return paths, nodes


def symbols(blob):
    """{label: target path} from the __symbols__ node of a base FDT.

    Each property of /__symbols__ is `label = "/path/to/node"` (a string, not a
    phandle). This is the map libfdt's overlay_fixup_phandles() resolves through.
    """
    nodes = fdt_nodes(blob)
    out = {}
    for n in nodes:
        if n["name"] == "__symbols__":
            for k, v in n["props"].items():
                out[k] = text(v) or ""
    return out


def props_by_path(blob):
    """{absolute path: {property name: raw value}}."""
    nodes = fdt_nodes(blob)
    stack = []
    out = {}
    for n in nodes:
        d = n["depth"]
        while len(stack) >= d:
            stack.pop()
        stack.append(n["name"] if d > 1 else "/")
        path = "/" if d == 1 else "/" + "/".join(stack[1:])
        out[path] = n["props"]
    return out


def fixup_stats(blob, props):
    """Parse '<path>:<prop>:<offset>' entries of /__fixups__ (libfdt format)."""
    labels = sorted(props.get("/__fixups__", {}))
    entries, in_place = 0, 0
    for label in labels:
        raw = props["/__fixups__"][label]
        for ent in [e for e in raw.split(b"\x00") if e]:
            entries += 1
            try:
                path, name, poffset = ent.decode().split(":")
                poffset = int(poffset)
            except Exception:
                continue
            tprops = props.get(path)
            if tprops is None or name not in tprops:
                continue
            if poffset + 4 <= len(tprops[name]):
                in_place += 1
    return {"labels_total": len(labels), "entries_total": entries,
            "entries_resolvable_in_overlay": in_place}


def boot_dtb(path, which=None):
    data = open(path, "rb").read()
    hv = struct.unpack_from("<I", data, 40)[0]
    ps = struct.unpack_from("<I", data, 36)[0] or 2048
    ks = struct.unpack_from("<I", data, 8)[0]
    rs = struct.unpack_from("<I", data, 16)[0]
    ss = struct.unpack_from("<I", data, 24)[0]
    hs = struct.unpack_from("<I", data, 1644)[0] if hv >= 1 else 0
    ds = struct.unpack_from("<I", data, 1648)[0] if hv >= 2 else 0

    def pages(n):
        return (n + ps - 1) // ps

    off = ps * ((hs + ps - 1) // ps if hs else 1)
    off += ps * pages(ks) + ps * pages(rs) + ps * pages(ss)
    return data, off, ds


def enumerate_fdt(data, off, size):
    rows = []
    pos, idx, limit = off, 0, min(len(data), off + size)
    while pos + 40 <= limit:
        if data[pos:pos + 4] != FDT_MAGIC:
            nxt = data.find(FDT_MAGIC, pos + 1, limit)
            if nxt < 0:
                break
            pos = nxt
            continue
        blob = data[pos:limit]
        rows.append({"index": idx, "file_offset": pos,
                     "totalsize": be32(blob, 4), "blob": blob})
        pos += be32(blob, 4)
        idx += 1
    return rows


def dtbo_entries(path):
    data = open(path, "rb").read()
    assert be32(data, 0) == 0xD7B7AB1E
    entry_size = be32(data, 12)
    count = be32(data, 16)
    eo = be32(data, 20)
    out = []
    for i in range(count):
        off = eo + i * entry_size
        ds, do = be32(data, off), be32(data, off + 4)
        out.append({"index": i, "dt_size": ds, "dt_offset": do,
                    "id": be32(data, off + 8), "rev": be32(data, off + 12),
                    "blob": data[do:do + ds], "entry_offset": off})
    return data, out


def root_props(blob):
    return fdt_nodes(blob)[0]["props"]


def text(v):
    return v.split(b"\x00")[0].decode("utf-8", "replace") if v else None


def cells(v):
    return [be32(v, i) for i in range(0, len(v) - len(v) % 4, 4)] if v else None


def analyse():
    res = {}
    stock = "artifacts/device/2026-11-20-slot-b/boot_b.img"
    mainline = "artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram-v2hdr.img"
    dtbo_path = "artifacts/device/2026-11-20-slot-b/dtbo_b.img"

    sd, soff, ssize = boot_dtb(stock)
    srows = enumerate_fdt(sd, soff, ssize)
    md, moff, msize = boot_dtb(mainline)
    mrows = enumerate_fdt(md, moff, msize)

    _, dtbo = dtbo_entries(dtbo_path)

    # which base FDT and dtbo entry does this unit use?  androidboot.dtb_idx=4,
    # androidboot.dtbo_idx=1 (from the live device /proc/cmdline, phase 0).
    base = srows[4]
    sel = dtbo[1]

    base_paths, base_nodes = node_paths(base["blob"])
    base_props = props_by_path(base["blob"])
    base_syms = symbols(base["blob"])
    main_paths, main_nodes = node_paths(mrows[0]["blob"])
    main_props = props_by_path(mrows[0]["blob"])
    main_syms = symbols(mrows[0]["blob"])

    overlay_nodes = fdt_nodes(sel["blob"])
    overlay_props = props_by_path(sel["blob"])
    fixup_labels = sorted(overlay_props.get("/__fixups__", {}))
    fstats = fixup_stats(sel["blob"], overlay_props)

    frags = []
    for n in overlay_nodes:
        if n["name"].startswith("fragment@") and n["depth"] == 2:
            tgt = n["props"].get("target")
            tpath = text(n["props"].get("target-path"))
            frags.append({
                "node": n["name"],
                "target_phandle": be32(tgt, 0) if tgt and len(tgt) >= 4 else None,
                "target_path": tpath,
            })

    tpaths = [f["target_path"] for f in frags if f["target_path"]]

    def has_phandle(props):
        for nm in ("phandle", "linux,phandle"):
            v = props.get(nm)
            if v is not None and len(v) == 4:
                return True
        return False

    stock_symbol_paths = [p for p in base_syms.values() if p in base_props]
    stock_symbols_with_phandle = [p for p in base_syms.values()
                                  if p in base_props and has_phandle(base_props[p])]

    res = {
        "unit_selection": {"androidboot.dtb_idx": 4, "androidboot.dtbo_idx": 1},
        "stock_base": {
            "image": stock, "fdt_index": 4, "totalsize": base["totalsize"],
            "has_symbols": bool(base_syms), "symbols_count": len(base_syms),
            "symbol_paths_resolvable": len(stock_symbol_paths),
            "symbol_targets_with_phandle": len(stock_symbols_with_phandle),
            "node_count": len(base_paths),
        },
        "mainline_base": {
            "image": mainline, "fdt_index": 0, "totalsize": mrows[0]["totalsize"],
            "has_symbols": bool(main_syms), "symbols_count": len(main_syms),
            "node_count": len(main_paths),
        },
        "selected_overlay": {
            "dtbo": dtbo_path, "entry": 1,
            "msm_id": cells(root_props(sel["blob"]).get("qcom,msm-id")),
            "board_id": cells(root_props(sel["blob"]).get("qcom,board-id")),
            "dtsi_no": cells(root_props(sel["blob"]).get("oplus,dtsi_no")),
            "pcb_range": cells(root_props(sel["blob"]).get("oplus,pcb_range")),
            "node_count": len(overlay_nodes),
            "fragment_count": len([n for n in overlay_nodes
                                   if n["name"].startswith("fragment@")]),
            "top_level_fragment_count": len(frags),
            "fixup_label_count": len(fixup_labels),
            "fixup_entries_total": fstats["entries_total"],
            "fixup_entries_resolvable_in_overlay": fstats["entries_resolvable_in_overlay"],
            "fragments_with_target_path": len(tpaths),
            "fragments_with_phandle_target": len([f for f in frags
                                                  if f["target_phandle"] in (0xFFFFFFFF, 0)]),
        },
        "resolution": {
            "mechanism": "libfdt overlay_fixup_phandles: /__fixups__ label -> "
                         "/__symbols__ path -> node phandle -> patch "
                         "'<path>:<prop>:<offset>' entries",
            "fixup_labels_total": len(fixup_labels),
            "fixup_labels_found_in_stock_base": len([l for l in fixup_labels if l in base_syms]),
            "fixup_labels_missing_in_stock_base": [l for l in fixup_labels if l not in base_syms],
            "fixup_labels_found_in_mainline_base": len([l for l in fixup_labels if l in main_syms]),
            "fixup_labels_unresolvable_in_mainline_base": len(fixup_labels),
            "target_paths_total": len(tpaths),
            "target_paths_found_in_stock_base": len([p for p in tpaths if p in base_paths]),
            "target_paths_found_in_mainline_base": len([p for p in tpaths if p in main_paths]),
        },
        "dtbo_entries_index": [
            {"index": e["index"],
             "dtsi_no": cells(root_props(e["blob"]).get("oplus,dtsi_no")),
             "pcb_range": cells(root_props(e["blob"]).get("oplus,pcb_range")),
             "board_id": cells(root_props(e["blob"]).get("qcom,board-id")),
             "dt_size": e["dt_size"]}
            for e in dtbo
        ],
    }
    return res


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--json")
    a = ap.parse_args()
    r = analyse()
    if a.json:
        os.makedirs(os.path.dirname(a.json), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as f:
            json.dump(r, f, indent=2)
    print(json.dumps(r, indent=2))
