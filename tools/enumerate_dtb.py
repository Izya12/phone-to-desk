#!/usr/bin/env python3
"""Enumerate concatenated DTBs inside an Android boot image dtb section.

Usage:
  python enumerate_dtb.py <boot.img> [--offset N --size N] [--json out.json]

Facts extracted per DTB: index, file offset, totalsize, model, compatible,
qcom,msm-id, qcom,board-id, qcom,msm-name, oplus,dtsi_no, oplus,pcb_range.
"""
import argparse
import json
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
FDT_BEGIN_NODE, FDT_END_NODE, FDT_PROP, FDT_NOP, FDT_END = 1, 2, 3, 4, 9


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def parse_fdt_root(blob):
    if len(blob) < 40 or blob[0:4] != FDT_MAGIC:
        return None
    totalsize = be32(blob, 4)
    off_struct = be32(blob, 8)
    off_strings = be32(blob, 12)
    size_strings = be32(blob, 32)
    size_struct = be32(blob, 36)
    strings = blob[off_strings:off_strings + size_strings]
    pos = off_struct
    depth = 0
    root_props = {}
    top_nodes = []
    end = min(len(blob), off_struct + size_struct if size_struct else len(blob))
    while pos + 4 <= end:
        tok = be32(blob, pos)
        pos += 4
        if tok == FDT_BEGIN_NODE:
            e = blob.find(b"\x00", pos)
            name = blob[pos:e].decode("utf-8", "replace") if e >= 0 else ""
            pos = (e + 4) & ~3 if e >= 0 else e
            depth += 1
            if depth == 2:
                top_nodes.append(name)
        elif tok == FDT_END_NODE:
            depth -= 1
        elif tok == FDT_PROP:
            ln = be32(blob, pos)
            nameoff = be32(blob, pos + 4)
            pos += 8
            val = blob[pos:pos + ln]
            pos = (pos + ln + 3) & ~3
            if depth == 1:
                e = strings.find(b"\x00", nameoff)
                nm = strings[nameoff:e].decode("utf-8", "replace") if e >= 0 else str(nameoff)
                root_props[nm] = val
        elif tok == FDT_END:
            break
    return {"totalsize": totalsize, "root_props": root_props, "top_nodes": top_nodes}


def prop_cells(v):
    return [be32(v, i) for i in range(0, len(v) - 3, 4)] if v else None


def prop_text(v):
    if not v:
        return None
    try:
        return v.split(b"\x00")[0].decode("utf-8", "replace")
    except Exception:
        return None


def boot_dtb_section(path):
    data = open(path, "rb").read()
    if data[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    hdr_ver = struct.unpack_from("<I", data, 40)[0]
    page = struct.unpack_from("<I", data, 36)[0] or 2048
    kernel_size = struct.unpack_from("<I", data, 8)[0]
    ramdisk_size = struct.unpack_from("<I", data, 16)[0]
    second_size = struct.unpack_from("<I", data, 24)[0]
    header_size = struct.unpack_from("<I", data, 1644)[0] if hdr_ver >= 1 else 0
    dtb_size = struct.unpack_from("<I", data, 1648)[0] if hdr_ver >= 2 else 0
    recov_size = struct.unpack_from("<I", data, 1632)[0] if hdr_ver >= 1 else 0

    def pages(n):
        return (n + page - 1) // page

    off = page * ((header_size + page - 1) // page if header_size else 1)
    off += page * pages(kernel_size)
    off += page * pages(ramdisk_size)
    off += page * pages(second_size)
    off += page * pages(recov_size)
    return data, off, dtb_size


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("boot")
    ap.add_argument("--json")
    ap.add_argument("--offset", type=int)
    ap.add_argument("--size", type=int)
    a = ap.parse_args()
    if a.offset is not None and a.size is not None:
        data = open(a.boot, "rb").read()
        base, sec, size = a.offset, a.offset, a.size
    else:
        data, base, size = boot_dtb_section(a.boot)
        sec = base
    rows = []
    idx = 0
    pos = sec
    limit = sec + size
    while pos + 40 <= limit:
        if data[pos:pos + 4] != FDT_MAGIC:
            # packed blobs may be unaligned; resync on the next magic
            nxt = data.find(FDT_MAGIC, pos + 1, limit)
            if nxt < 0:
                break
            pos = nxt
            continue
        parsed = parse_fdt_root(data[pos:pos + (limit - pos)])
        if not parsed:
            break
        rp = parsed["root_props"]
        rows.append({
            "index": idx,
            "file_offset": pos,
            "totalsize": parsed["totalsize"],
            "model": prop_text(rp.get("model")),
            "compatible": prop_text(rp.get("compatible")),
            "msm_id": prop_cells(rp.get("qcom,msm-id")),
            "board_id": prop_cells(rp.get("qcom,board-id")),
            "msm_name": prop_text(rp.get("qcom,msm-name")),
            "pmic_id": prop_cells(rp.get("qcom,pmic-id")),
            "dtsi_no": prop_cells(rp.get("oplus,dtsi_no")),
            "pcb_range": prop_cells(rp.get("oplus,pcb_range")),
            "top_node_count": len(parsed["top_nodes"]),
        })
        nxt = pos + parsed["totalsize"]
        if nxt <= pos:
            break
        pos = nxt
        idx += 1
    res = {"boot": a.boot, "dtb_section_offset": sec, "dtb_section_size": size, "count": len(rows), "dtbs": rows}
    if a.json:
        json.dump(res, open(a.json, "w", encoding="utf-8"), indent=2)
    for r in rows:
        print(json.dumps({k: r[k] for k in ("index", "totalsize", "model", "msm_id", "board_id", "dtsi_no", "pcb_range", "top_node_count")}))
    print("count=%d section=%d..%d" % (len(rows), sec, sec + size))


if __name__ == "__main__":
    main()
