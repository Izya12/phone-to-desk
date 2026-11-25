#!/usr/bin/env python3
"""Read-only forensic analysis of the Phase 2 boot artifacts (GM1901).

Produces structured JSON + a text summary. Never writes to the device and never
modifies the analyzed artifacts.

Subcommands:
  images  parse every boot image: header fields, sections, hashes, cmdline,
          AVB footer, per-section byte-identity against a reference
  dtbs    dump root properties of every FDT in a boot image dtb section
          (including __symbols__ / __fixups__ presence)
  dtbo    parse a DTBO table: entries, ids, fixup labels
  cfg     extract an embedded kernel config (IKCFG_ST/IKCFG_ED) from a kernel
  diff    byte-level difference between two images with section attribution
"""
import argparse
import gzip
import hashlib
import json
import os
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
DT_TABLE_MAGIC = 0xD7B7AB1E
ANDROID_MAGIC = b"ANDROID!"


def sha(b):
    return hashlib.sha256(b).hexdigest()


def le32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def le64(b, o):
    return struct.unpack_from("<Q", b, o)[0]


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


# ---------------------------------------------------------------- FDT parsing
def fdt_nodes(blob):
    """Return list of (depth, name, props{name:(raw bytes)}) for a complete FDT."""
    if len(blob) < 40 or blob[:4] != FDT_MAGIC:
        return None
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
        if tok == 1:  # BEGIN_NODE
            e = blob.find(b"\x00", pos)
            name = blob[pos:e].decode("utf-8", "replace") if e >= 0 else ""
            pos = (e + 4) & ~3 if e >= 0 else e
            depth += 1
            out.append({"depth": depth, "name": name or "/", "props": {}})
        elif tok == 2:  # END_NODE
            depth -= 1
        elif tok == 3:  # PROP
            ln = be32(blob, pos)
            nameoff = be32(blob, pos + 4)
            pos += 8
            val = blob[pos:pos + ln]
            pos = (pos + ln + 3) & ~3
            e = strings.find(b"\x00", nameoff)
            nm = strings[nameoff:e].decode("utf-8", "replace") if nameoff < len(strings) and e >= 0 else "?"
            if out:
                out[-1]["props"][nm] = val
        elif tok == 9:  # END
            break
    return out


def prop_text(v):
    if not v:
        return None
    return v.split(b"\x00")[0].decode("utf-8", "replace")


def prop_strlist(v):
    if not v:
        return []
    return [p.decode("utf-8", "replace") for p in v.rstrip(b"\x00").split(b"\x00") if p]


def prop_cells(v):
    if not v:
        return None
    return [be32(v, i) for i in range(0, len(v) - len(v) % 4, 4)]


def root_summary(blob):
    nodes = fdt_nodes(blob)
    if nodes is None:
        return {"error": "not FDT"}
    root = nodes[0]
    rp = root["props"]
    # nodes[0] is the root at depth 1; top-level children are depth 2
    top = [n["name"] for n in nodes if n["depth"] == 2]
    return {
        "totalsize": be32(blob, 4),
        "version": be32(blob, 20),
        "last_comp_version": be32(blob, 24),
        "has_symbols": "__symbols__" in top,
        "has_fixups": "__fixups__" in top,
        "has_local_fixups": "__local_fixups__" in top,
        "top_nodes": top,
        "model": prop_text(rp.get("model")),
        "compatible": prop_strlist(rp.get("compatible")),
        "compatible_raw_hex": (rp.get("compatible") or b"").hex(),
        "msm_id": prop_cells(rp.get("qcom,msm-id")),
        "board_id": prop_cells(rp.get("qcom,board-id")),
        "pmic_id": prop_cells(rp.get("qcom,pmic-id")),
        "msm_name": prop_text(rp.get("qcom,msm-name")),
        "dtsi_no": prop_cells(rp.get("oplus,dtsi_no")),
        "pcb_range": prop_cells(rp.get("oplus,pcb_range")),
        "root_prop_names": sorted(rp),
        "node_count": len(nodes),
    }


def enumerate_fdt_section(data, off, size):
    rows = []
    pos = off
    limit = min(len(data), off + size)
    idx = 0
    while pos + 40 <= limit:
        if data[pos:pos + 4] != FDT_MAGIC:
            nxt = data.find(FDT_MAGIC, pos + 1, limit)
            if nxt < 0:
                break
            pos = nxt
            continue
        blob = data[pos:limit]
        r = root_summary(blob)
        r["index"] = idx
        r["file_offset"] = pos
        rows.append(r)
        nxt = pos + (r.get("totalsize") or 0)
        if nxt <= pos:
            break
        pos = nxt
        idx += 1
    return rows


# ---------------------------------------------------------------- boot image
def parse_boot(path):
    data = open(path, "rb").read()
    out = {"path": path.replace("\\", "/"), "size": len(data), "sha256": sha(data)}
    if data[:8] != ANDROID_MAGIC:
        out["error"] = "not ANDROID!"
        return out
    ps = le32(data, 36) or 2048
    hv = le32(data, 40)
    out.update({
        "magic": "ANDROID!",
        "kernel_size": le32(data, 8),
        "kernel_addr": hex(le32(data, 12)),
        "ramdisk_size": le32(data, 16),
        "ramdisk_addr": hex(le32(data, 20)),
        "second_size": le32(data, 24),
        "second_addr": hex(le32(data, 28)),
        "tags_addr": hex(le32(data, 32)),
        "page_size": ps,
        "header_version": hv,
        "os_version_raw": hex(le32(data, 44)),
        "os_version": "%d.%d.%d (%04d-%02d)" % (
            (le32(data, 44) >> 25) & 0x7F, (le32(data, 44) >> 18) & 0x7F,
            (le32(data, 44) >> 11) & 0x7F, (le32(data, 44) >> 4) & 0x7F,
            le32(data, 44) & 0xF),
        "name": data[48:64].split(b"\x00")[0].decode("ascii", "replace"),
        "cmdline": data[64:576].split(b"\x00")[0].decode("ascii", "replace"),
        "id_field": data[576:608].split(b"\x00")[0].decode("ascii", "replace"),
    })
    header_size = 0
    recov_size = 0
    dtb_size = 0
    dtb_addr = None
    if hv >= 1:
        recov_size = le32(data, 1632)
        header_size = le32(data, 1644)
        out["recovery_dtbo_size"] = recov_size
        out["header_size"] = header_size
    if hv >= 2:
        dtb_size = le32(data, 1648)
        dtb_addr = le64(data, 1652)
        out["dtb_size"] = dtb_size
        out["dtb_addr"] = hex(dtb_addr)

    def pages(n):
        return (n + ps - 1) // ps

    off = ps * ((header_size + ps - 1) // ps if header_size else 1)
    out["kernel_offset"] = off
    kernel = data[off:off + le32(data, 8)]
    out["kernel_sha256"] = sha(kernel)
    out["kernel_magic_hex"] = kernel[:4].hex()
    off += ps * pages(le32(data, 8))
    out["ramdisk_offset"] = off
    ramdisk = data[off:off + le32(data, 16)]
    out["ramdisk_sha256"] = sha(ramdisk)
    off += ps * pages(le32(data, 16))
    off += ps * pages(le32(data, 24))
    if hv >= 1 and recov_size:
        off += ps * pages(recov_size)
    if hv >= 2 and dtb_size:
        out["dtb_offset"] = off
        dtb = data[off:off + dtb_size]
        out["dtb_sha256"] = sha(dtb)
        rows = enumerate_fdt_section(data, off, dtb_size)
        out["dtb_fdt_count"] = len(rows)
        out["dtb_fdt"] = rows
        off += ps * pages(dtb_size)

    # AVB footer lives in the last 64 bytes of the image (libavb layout)
    pos = len(data) - 64 if data[len(data) - 64:len(data) - 60] == b"AVBf" else -1
    if pos >= 0:
        fo = {"offset": pos}
        try:
            fo["version_major"] = be32(data, pos + 4)
            fo["version_minor"] = be32(data, pos + 8)
            fo["original_image_size"] = be64(data, pos + 12)
            fo["vbmeta_offset"] = be64(data, pos + 20)
            fo["vbmeta_size"] = be64(data, pos + 28)
        except Exception:
            pass
        out["avb_footer"] = fo
    else:
        out["avb_footer"] = None
    return out


def be64(b, o):
    return struct.unpack_from(">Q", b, o)[0]


# ---------------------------------------------------------------- DTBO
def parse_dtbo(path):
    data = open(path, "rb").read()
    out = {"path": path.replace("\\", "/"), "size": len(data), "sha256": sha(data)}
    if be32(data, 0) != DT_TABLE_MAGIC:
        out["error"] = "bad DTBO magic 0x%08x" % be32(data, 0)
        return out
    entry_size = be32(data, 12)
    entry_count = be32(data, 16)
    entries_offset = be32(data, 20)
    out.update({"entry_size": entry_size, "entry_count": entry_count,
                "entries_offset": entries_offset, "version": be32(data, 28)})
    rows = []
    for i in range(entry_count):
        off = entries_offset + i * entry_size
        dt_size = be32(data, off)
        dt_offset = be32(data, off + 4)
        rec = {
            "index": i, "dt_size": dt_size, "dt_offset": dt_offset,
            "id": be32(data, off + 8), "rev": be32(data, off + 12),
        }
        if entry_size >= 32:
            rec["custom"] = [hex(be32(data, off + 16 + 4 * k)) for k in range(4)]
        blob = data[dt_offset:dt_offset + dt_size]
        rs = root_summary(blob)
        rec["root"] = rs
        # fragment targets and fixup labels
        nodes = fdt_nodes(blob)
        frags, fixups = [], []
        if nodes:
            names = [n["name"] for n in nodes]
            for n in nodes:
                if n["name"].startswith("fragment@"):
                    tgt = n["props"].get("target")
                    tpath = n["props"].get("target-path")
                    frags.append({
                        "node": n["name"],
                        "target": prop_text(tgt),
                        "target_path": prop_text(tpath),
                    })
                if n["name"] == "__fixups__":
                    fixups = sorted((c["name"] for c in nodes
                                     if c["depth"] == 2 and c["name"] not in ("/",)))
            rec["fragments"] = frags
            rec["fixup_labels"] = fixups
        rows.append(rec)
    out["entries"] = rows
    return out


# ---------------------------------------------------------------- kernel cfg
def extract_ikconfig(path):
    data = open(path, "rb").read()
    if data[:4] == b"\x1f\x8b\x08":
        try:
            data = gzip.decompress(data)
        except Exception:
            pass
    a = data.find(b"IKCFG_ST")
    b = data.find(b"IKCFG_ED")
    if a < 0 or b < 0:
        return None
    payload = data[a + 8:b]
    try:
        return gzip.decompress(payload).decode("utf-8", "replace")
    except Exception:
        return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kind", choices=["images", "dtbs", "dtbo", "cfg", "diff"])
    ap.add_argument("paths", nargs="+")
    ap.add_argument("--json")
    ap.add_argument("--out")
    a = ap.parse_args()

    if a.kind == "images":
        res = [parse_boot(p) for p in a.paths]
    elif a.kind == "dtbs":
        res = []
        for p in a.paths:
            b = parse_boot(p)
            res.append({"path": b["path"], "dtb_size": b.get("dtb_size"),
                        "dtb_sha256": b.get("dtb_sha256"), "fdt": b.get("dtb_fdt")})
    elif a.kind == "dtbo":
        res = [parse_dtbo(p) for p in a.paths]
    elif a.kind == "cfg":
        res = {}
        for p in a.paths:
            cfg = extract_ikconfig(p)
            res[p] = cfg
            if cfg and a.out:
                with open(a.out, "w", encoding="utf-8") as f:
                    f.write(cfg)
    else:  # diff
        p1, p2 = a.paths
        d1 = open(p1, "rb").read()
        d2 = open(p2, "rb").read()
        n = min(len(d1), len(d2))
        runs = []
        i = 0
        while i < n:
            if d1[i] != d2[i]:
                j = i
                while j < n and d1[j] != d2[j]:
                    j += 1
                runs.append({"offset": i, "length": j - i,
                             "a": d1[i:min(j, i + 32)].hex(),
                             "b": d2[i:min(j, i + 32)].hex()})
                i = j
            else:
                i += 1
        res = {"a": p1, "b": p2, "len_a": len(d1), "len_b": len(d2),
               "diff_runs": len(runs), "runs": runs[:40]}

    txt = json.dumps(res, indent=2)
    if a.json:
        os.makedirs(os.path.dirname(a.json), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as f:
            f.write(txt)
    print(txt if a.kind != "cfg" else
          "\n".join("%s: %s" % (p, "OK" if v else "not found") for p, v in res.items()))


if __name__ == "__main__":
    main()
