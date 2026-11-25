#!/usr/bin/env python3
"""Offline inspectors for Qualcomm/Android boot artifacts used by the GM1901 plan.

Read-only, stdlib only. Subcommands:
  dtbo   <file>   parse Android DTBO table and every embedded FDT root node
  boot   <file>   parse Android boot image header, extract/scan ramdisk
  vbmeta <file>   parse AVB vbmeta header flags and descriptors summary

Usage:
  python inspect_android_images.py dtbo artifacts/.../dtbo.img [--json out.json]
  python inspect_android_images.py boot artifacts/.../boot.img [--ramdisk-out DIR]
"""
import argparse
import gzip
import io
import json
import struct
import sys

DT_TABLE_MAGIC = 0xD7B7AB1E
FDT_MAGIC = 0xD00DFEED
FDT_BEGIN_NODE = 1
FDT_END_NODE = 2
FDT_PROP = 3
FDT_NOP = 4
FDT_END = 9
ANDROID_MAGIC = b"ANDROID!"
VENDOR_BOOT_MAGIC = b"VNDRBOOT"
AVB_MAGIC = b"AVB0"


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def le32(b, o):
    return struct.unpack_from("<I", b, o)[0]


def le64(b, o):
    return struct.unpack_from("<Q", b, o)[0]


def parse_fdt(blob, base_offset=0):
    """Return dict with root properties and node/status summary."""
    if len(blob) < 40 or be32(blob, 0) != FDT_MAGIC:
        return {"error": "not an FDT blob", "offset": base_offset}
    totalsize = be32(blob, 4)
    off_struct = be32(blob, 8)
    off_strings = be32(blob, 12)
    version = be32(blob, 20)
    size_strings = be32(blob, 32)
    size_struct = be32(blob, 36)
    strings = blob[off_strings:off_strings + size_strings]
    pos = off_struct
    depth = 0
    root_props = {}
    all_props = {}
    nodes = []
    end = min(len(blob), off_struct + size_struct if size_struct else len(blob))
    while pos + 4 <= end:
        token = be32(blob, pos)
        pos += 4
        if token == FDT_BEGIN_NODE:
            e = blob.find(b"\x00", pos)
            name = blob[pos:e].decode("utf-8", "replace") if e >= 0 else ""
            pos = (e + 4) & ~3 if e >= 0 else e
            depth += 1
            nodes.append({"depth": depth, "name": name or "/"})
        elif token == FDT_END_NODE:
            depth -= 1
        elif token == FDT_PROP:
            if pos + 8 > end:
                break
            ln = be32(blob, pos)
            nameoff = be32(blob, pos + 4)
            pos += 8
            val = blob[pos:pos + ln]
            pos = (pos + ln + 3) & ~3
            e = strings.find(b"\x00", nameoff)
            name = strings[nameoff:e].decode("utf-8", "replace") if nameoff < len(strings) and e >= 0 else f"prop@{nameoff}"
            entry = {"len": ln, "hex": val[:64].hex() if ln <= 64 else val[:64].hex() + "..."}
            if ln % 4 == 0 and ln:
                entry["cells"] = [be32(val, i) for i in range(0, min(ln, 64), 4)]
            if depth == 1:
                root_props[name] = entry
            all_props.setdefault(name, entry)
        elif token == FDT_NOP:
            continue
        elif token == FDT_END:
            break
        else:
            return {"error": f"bad token 0x{token:x} at {pos-4}", "offset": base_offset}
    return {
        "offset": base_offset,
        "totalsize": totalsize,
        "version": version,
        "root_props": root_props,
        "node_count": sum(1 for n in nodes if n["depth"] == 1),
        "node_names_head": [n["name"] for n in nodes if n["depth"] == 1][:24],
        "prop_names": sorted(all_props),
    }


def cmd_dtbo(path):
    with open(path, "rb") as f:
        data = f.read()
    # dt_table_header fields are big-endian per the Android DTBO spec.
    magic = be32(data, 0)
    if magic != DT_TABLE_MAGIC:
        return {"file": path, "error": f"bad DTBO magic 0x{magic:08x}"}
    total_size = be32(data, 4)
    header_size = be32(data, 8)
    entry_size = be32(data, 12)
    entry_count = be32(data, 16)
    entries_offset = be32(data, 20)
    page_size = be32(data, 24)
    version = be32(data, 28)
    out = {
        "file": path,
        "size": len(data),
        "magic": "0xd7b7ab1e",
        "total_size": total_size,
        "header_size": header_size,
        "dt_entry_size": entry_size,
        "dt_entry_count": entry_count,
        "dt_entries_offset": entries_offset,
        "page_size": page_size,
        "version": version,
        "entries": [],
    }
    for i in range(entry_count):
        off = entries_offset + i * entry_size
        if off + 16 > len(data):
            break
        dt_size = be32(data, off)
        dt_offset = be32(data, off + 4)
        ent_id = be32(data, off + 8)
        ent_rev = be32(data, off + 12)
        custom = [be32(data, off + 16 + 4 * k) for k in range(4)] if entry_size >= 32 else []
        rec = {
            "index": i,
            "dt_size": dt_size,
            "dt_offset": dt_offset,
            "id": ent_id,
            "rev": ent_rev,
            "custom": custom,
        }
        blob = data[dt_offset:dt_offset + dt_size]
        rec["fdt"] = parse_fdt(blob, dt_offset)
        rp = rec["fdt"].get("root_props", {})

        def cells(name):
            v = rp.get(name)
            return v.get("cells") if v else None

        def text(name):
            v = rp.get(name)
            if not v:
                return None
            h = v.get("hex", "")
            try:
                return bytes.fromhex(h.replace("...", "")).split(b"\x00")[0].decode("utf-8", "replace")
            except Exception:
                return None

        rec["ids"] = {
            "qcom,msm-id": cells("qcom,msm-id"),
            "qcom,board-id": cells("qcom,board-id"),
            "qcom,pmic-id": cells("qcom,pmic-id"),
            "qcom,pmic-rev": cells("qcom,pmic-rev"),
        }
        rec["model"] = text("model")
        rec["compatible"] = text("compatible")
        out["entries"].append(rec)
    return out


def _cpio_list(blob):
    """List newc cpio entries from raw bytes."""
    names = []
    pos = 0
    while pos + 110 <= len(blob):
        magic = blob[pos:pos + 6]
        if magic not in (b"070701", b"070702"):
            break
        try:
            namesize = int(blob[pos + 94:pos + 102], 16)
            filesize = int(blob[pos + 54:pos + 62], 16)
        except ValueError:
            break
        name = blob[pos + 110:pos + 110 + namesize - 1].decode("utf-8", "replace")
        names.append({"name": name, "size": filesize, "mode": blob[pos + 14:pos + 22].decode("ascii", "replace")})
        pos = (pos + 110 + namesize + 3) & ~3
        pos = (pos + filesize + 3) & ~3
        if name == "TRAILER!!!":
            break
    return names


def _lz4_block_decompress(src):
    out = bytearray()
    i = 0
    n = len(src)
    while i < n:
        token = src[i]
        i += 1
        lit = token >> 4
        if lit == 15:
            while i < n:
                b = src[i]
                i += 1
                lit += b
                if b != 255:
                    break
        if i + lit > n:
            raise ValueError("lz4 literal overrun")
        out += src[i:i + lit]
        i += lit
        if i >= n:
            break
        if i + 2 > n:
            raise ValueError("lz4 offset overrun")
        off = src[i] | (src[i + 1] << 8)
        i += 2
        if off == 0 or off > len(out):
            raise ValueError("lz4 bad match offset")
        mlen = token & 0x0F
        if mlen == 15:
            while i < n:
                b = src[i]
                i += 1
                mlen += b
                if b != 255:
                    break
        mlen += 4
        start = len(out) - off
        for k in range(mlen):
            out.append(out[start + k])
    return bytes(out)


def lz4_frame_decompress(data):
    """Minimal LZ4 frame decoder (independent or linked blocks, no dict)."""
    if data[:4] != b"\x04\x22\x4d\x18":
        raise ValueError("not an lz4 frame")
    pos = 4
    flg = data[pos]
    pos += 1
    bd = data[pos]
    pos += 1
    if (flg >> 6) != 1:
        raise ValueError("bad lz4 frame version")
    block_checksum = bool(flg & 0x10)
    content_size = bool(flg & 0x08)
    content_checksum = bool(flg & 0x04)
    dict_id = bool(flg & 0x01)
    if content_size:
        pos += 8
    if dict_id:
        pos += 4
    pos += 1  # header checksum
    out = bytearray()
    while True:
        if pos + 4 > len(data):
            break
        size = int.from_bytes(data[pos:pos + 4], "little")
        pos += 4
        if size == 0:
            break
        raw = bool(size & 0x80000000)
        size &= 0x7FFFFFFF
        block = data[pos:pos + size]
        pos += size
        out += block if raw else _lz4_block_decompress(block)
        if block_checksum:
            pos += 4
    if content_checksum:
        pos += 4
    return bytes(out)


def lz4_legacy_decompress(data):
    """Legacy LZ4 frame format (magic 0x184C2102): u32 size + block, repeated."""
    if data[:4] != b"\x02\x21\x4c\x18":
        raise ValueError("not a legacy lz4 frame")
    pos = 4
    out = bytearray()
    while pos + 4 <= len(data):
        size = int.from_bytes(data[pos:pos + 4], "little")
        pos += 4
        if size == 0 or pos + size > len(data):
            break
        out += _lz4_block_decompress(data[pos:pos + size])
        pos += size
    return bytes(out)


def _maybe_decompress(blob):
    """Return (kind, payload)."""
    if blob[:2] == b"\x1f\x8b":
        return "gzip", gzip.decompress(blob)
    if blob[:4] == b"\x02\x21\x4c\x18":
        try:
            return "lz4-legacy", lz4_legacy_decompress(blob)
        except ValueError as exc:
            return f"lz4-legacy-error:{exc}", None
    if blob[:4] == b"\x04\x22\x4d\x18":
        try:
            return "lz4", lz4_frame_decompress(blob)
        except ValueError as exc:
            return f"lz4-error:{exc}", None
    if blob[:6] in (b"070701", b"070702"):
        return "cpio", blob
    return "unknown", None


def cmd_boot(path, ramdisk_out=None):
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] == VENDOR_BOOT_MAGIC:
        return {"file": path, "format": "vendor_boot", "note": "vendor_boot parsing not implemented"}
    if data[:8] != ANDROID_MAGIC:
        return {"file": path, "error": f"bad boot magic {data[:8]!r}"}
    kernel_size = le32(data, 8)
    ramdisk_size = le32(data, 16)
    second_size = le32(data, 24)
    page_size = le32(data, 36)
    header_version = le32(data, 40)
    os_version = le32(data, 44)
    name = data[48:64].split(b"\x00")[0].decode("ascii", "replace")
    cmdline = data[64:576].split(b"\x00")[0].decode("ascii", "replace")
    out = {
        "file": path,
        "size": len(data),
        "magic": "ANDROID!",
        "kernel_size": kernel_size,
        "ramdisk_size": ramdisk_size,
        "second_size": second_size,
        "page_size": page_size if page_size else 2048,
        "header_version": header_version,
        "os_version_field": f"0x{os_version:08x}",
        "name": name,
        "cmdline": cmdline,
    }
    recov = {}
    if header_version >= 1:
        recov["recovery_dtbo_size"] = le32(data, 1632)
        recov["recovery_dtbo_offset"] = le64(data, 1636)
        recov["header_size"] = le32(data, 1644)
    if header_version >= 2:
        recov["dtb_size"] = le32(data, 1648)
        recov["dtb_addr"] = le64(data, 1652)
    out["v1_plus"] = recov

    ps = out["page_size"]
    if header_version >= 3:
        out["format"] = "boot_v3+"
        out["v3"] = {
            "kernel_size": kernel_size,
            "ramdisk_size": ramdisk_size,
            "header_size": le32(data, 20),
            "header_version": header_version,
            "cmdline": data[44:44 + 1536].split(b"\x00")[0].decode("ascii", "replace"),
        }
        return out

    def pages(n):
        return (n + ps - 1) // ps

    out["format"] = f"boot_v{header_version}"
    if header_version == 0:
        hdr_pages = 1
        recov_dtbo_pages = 0
        dtb_pages = 0
    else:
        hs = le32(data, 1644)
        hdr_pages = (hs + ps - 1) // ps
        recov_dtbo_pages = pages(recov.get("recovery_dtbo_size", 0))
        dtb_pages = pages(recov.get("dtb_size", 0))
    off = ps * hdr_pages
    out["kernel_offset"] = off
    kernel = data[off:off + kernel_size]
    off += ps * pages(kernel_size)
    out["ramdisk_offset"] = off
    ramdisk = data[off:off + ramdisk_size]
    off += ps * pages(ramdisk_size)
    if header_version >= 1 and recov.get("recovery_dtbo_size"):
        out["recovery_dtbo_offset_in_file"] = off
        out["recovery_dtbo_size"] = recov["recovery_dtbo_size"]
        rr = data[off:off + recov["recovery_dtbo_size"]]
        out["recovery_dtbo_parsed"] = cmd_dtbo_bytes(rr)
        off += ps * pages(recov["recovery_dtbo_size"])
    if header_version >= 2 and recov.get("dtb_size"):
        out["dtb_offset_in_file"] = off
        out["dtb_size"] = recov["dtb_size"]
        out["dtb_fdt"] = parse_fdt(data[off:off + recov["dtb_size"]], off)
        off += ps * pages(recov["dtb_size"])
    out["kernel_magic"] = kernel[:8].hex()
    out["kernel_sha256_prefix"] = None
    kind, payload = _maybe_decompress(ramdisk)
    out["ramdisk_compression"] = kind
    if payload is not None:
        entries = _cpio_list(payload)
        out["ramdisk_entry_count"] = len(entries)
        out["ramdisk_entries_head"] = [e["name"] for e in entries[:40]]
        out["ramdisk_interesting"] = [
            e["name"] for e in entries
            if any(k in e["name"].lower() for k in ("recovery", "fstab", "init", "ueventd", "sbin", "system/bin"))
        ][:60]
        if ramdisk_out:
            import os
            os.makedirs(ramdisk_out, exist_ok=True)
            # naive unpack of regular files
            pos = 0
            count = 0
            while pos + 110 <= len(payload):
                if payload[pos:pos + 6] not in (b"070701", b"070702"):
                    break
                namesize = int(payload[pos + 94:pos + 102], 16)
                filesize = int(payload[pos + 54:pos + 62], 16)
                mode = int(payload[pos + 14:pos + 22], 16)
                nm = payload[pos + 110:pos + 110 + namesize - 1].decode("utf-8", "replace")
                body_off = pos + 110 + namesize
                body_off = (body_off + 3) & ~3
                body = payload[body_off:body_off + filesize]
                pos = (body_off + filesize + 3) & ~3
                if nm in ("TRAILER!!!", ""):
                    break
                if (mode & 0o170000) == 0o100000 and not nm.startswith("/"):
                    dest = os.path.join(ramdisk_out, nm)
                    os.makedirs(os.path.dirname(dest) or ramdisk_out, exist_ok=True)
                    with open(dest, "wb") as w:
                        w.write(body)
                    count += 1
            out["ramdisk_extracted_files"] = count
            out["ramdisk_out"] = ramdisk_out
    return out


def cmd_dtbo_bytes(data):
    """Parse a DTBO table from bytes (no file path)."""
    if len(data) < 32 or be32(data, 0) != DT_TABLE_MAGIC:
        return {"error": "bad DTBO magic"}
    entry_size = be32(data, 12)
    entry_count = be32(data, 16)
    entries_offset = be32(data, 20)
    rows = []
    for i in range(entry_count):
        off = entries_offset + i * entry_size
        dt_size = be32(data, off)
        dt_offset = be32(data, off + 4)
        fdt = parse_fdt(data[dt_offset:dt_offset + dt_size], dt_offset)
        rp = fdt.get("root_props", {})
        rows.append({
            "index": i,
            "dt_size": dt_size,
            "id": be32(data, off + 8),
            "rev": be32(data, off + 12),
            "msm_id": rp.get("qcom,msm-id", {}).get("cells"),
            "board_id": rp.get("qcom,board-id", {}).get("cells"),
            "model": _root_text(rp.get("model")),
        })
    return {"entry_count": entry_count, "entries": rows}


def _root_text(v):
    if not v:
        return None
    h = v.get("hex", "").replace("...", "")
    try:
        return bytes.fromhex(h).split(b"\x00")[0].decode("utf-8", "replace")
    except Exception:
        return None


def cmd_vbmeta(path):
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != AVB_MAGIC:
        return {"file": path, "error": f"bad vbmeta magic {data[:4]!r}"}
    out = {
        "file": path,
        "size": len(data),
        "magic": "AVB0",
        "required_libavb_version_major": le32(data, 4),
        "required_libavb_version_minor": le32(data, 8),
        "authentication_block_size": le64(data, 12),
        "auxiliary_block_size": le64(data, 20),
        "algorithm_type": le32(data, 28),
        "hash_offset": le32(data, 32),
        "hash_size": le32(data, 36),
        "signature_offset": le32(data, 40),
        "signature_size": le32(data, 44),
        "public_key_offset": le32(data, 48),
        "public_key_size": le32(data, 52),
        "descriptors_offset": le64(data, 64),
        "descriptors_size": le64(data, 72),
        "rollback_index": le64(data, 80),
    }
    ver_minor = out["required_libavb_version_minor"]
    if (out["required_libavb_version_major"], ver_minor) >= (1, 1):
        out["flags"] = le32(data, 88)
        out["rollback_index_location"] = le32(data, 92)
        out["release_string"] = data[96:96 + 48].split(b"\x00")[0].decode("ascii", "replace")
    else:
        out["flags"] = 0
        out["rollback_index_location"] = 0
        out["release_string"] = data[88:88 + 48].split(b"\x00")[0].decode("ascii", "replace")
    out["flags_decoded"] = {
        "disable_verity": bool(out["flags"] & 1),
        "disable_verification": bool(out["flags"] & 2),
    }
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("kind", choices=["dtbo", "boot", "vbmeta"])
    ap.add_argument("path")
    ap.add_argument("--json", help="write result JSON here")
    ap.add_argument("--ramdisk-out", help="extract ramdisk files here")
    ap.add_argument("--summary", action="store_true", help="print compact summary only")
    a = ap.parse_args()
    if a.kind == "dtbo":
        res = cmd_dtbo(a.path)
    elif a.kind == "boot":
        res = cmd_boot(a.path, a.ramdisk_out)
    else:
        res = cmd_vbmeta(a.path)
    if a.json:
        with open(a.json, "w", encoding="utf-8") as f:
            json.dump(res, f, indent=2)
    if a.summary and a.kind == "dtbo":
        for e in res.get("entries", []):
            print(json.dumps({"i": e["index"], "size": e["dt_size"], "id": e["id"], "rev": e["rev"],
                              "ids": e["ids"], "model": e["model"]}))
    else:
        print(json.dumps(res, indent=2))


if __name__ == "__main__":
    main()
