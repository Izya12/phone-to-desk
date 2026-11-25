#!/usr/bin/env python3
"""Independent verification of the Phase 2 Control A boot image.

Checks every property the run depends on, against the stock image, and writes a
machine-readable report. Exit code is non-zero if any check fails.

Usage:
  python tools/verify_control_a.py \
      --image artifacts/pmos/2026-11-20-diag/control-a-diagtest.img \
      --stock artifacts/device/2026-11-20-slot-b/boot_b.img \
      --json docs/evidence/2026-11-20-phase2-control-a/verify-control-a.json
"""
import argparse
import hashlib
import json
import os
import struct
import sys

ANDROID_MAGIC = b"ANDROID!"
FDT_MAGIC = b"\xd0\x0d\xfe\xed"
PAGE = 4096
TOKEN = "androidboot.diagtest=1"
EXPECTED_DIFF_OFFSET = 329
EXPECTED_DIFF_LEN = 23


def sha(b):
    return hashlib.sha256(b).hexdigest()


def be32(b, i):
    return struct.unpack_from(">I", b, i)[0]


def parse_header(d):
    """Parse a header-v2 image into header fields + section byte ranges."""
    if d[:8] != ANDROID_MAGIC:
        raise SystemExit("not an Android boot image")
    ps = struct.unpack_from("<I", d, 36)[0]
    hs = struct.unpack_from("<I", d, 1644)[0]
    hv = struct.unpack_from("<I", d, 40)[0]
    fields = {
        "kernel_size": struct.unpack_from("<I", d, 8)[0],
        "kernel_addr": struct.unpack_from("<I", d, 12)[0],
        "ramdisk_size": struct.unpack_from("<I", d, 16)[0],
        "ramdisk_addr": struct.unpack_from("<I", d, 20)[0],
        "second_size": struct.unpack_from("<I", d, 24)[0],
        "second_addr": struct.unpack_from("<I", d, 28)[0],
        "tags_addr": struct.unpack_from("<I", d, 32)[0],
        "page_size": ps,
        "header_version": hv,
        "os_version": struct.unpack_from("<I", d, 44)[0],
        "name": d[48:64],
        "cmdline_raw": d[64:576],
        "id_raw": d[576:608],
        "extra_cmdline_raw": d[608:1632],
        "recovery_dtbo_size": struct.unpack_from("<I", d, 1632)[0],
        "recovery_dtbo_offset": struct.unpack_from("<Q", d, 1636)[0],
        "header_size": hs,
        "dtb_size": struct.unpack_from("<I", d, 1648)[0],
        "dtb_addr": struct.unpack_from("<Q", d, 1652)[0],
    }
    off = ps * ((hs + ps - 1) // ps)

    def pages(n):
        return (n + ps - 1) // ps

    ranges, pads = {}, {}
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        size = fields[nm + "_size"]
        ranges[nm] = (off, off + size)
        pads[nm] = (off + size, off + ps * pages(size))
        off += ps * pages(size)
    return fields, ranges, pads, off


def fdt_count(blob):
    """Count concatenated FDTs, return list of (offset, totalsize, root_props)."""
    out, pos = [], 0
    while pos + 40 <= len(blob) and blob[pos:pos + 4] == FDT_MAGIC:
        total = be32(blob, pos + 4)
        out.append((pos, total))
        pos += total
    return out


def root_props(blob, off):
    """Root properties of the FDT that starts at blob[off]."""
    b = blob[off:]
    o_struct, o_strings = be32(b, 8), be32(b, 12)
    size_strings, size_struct = be32(b, 32), be32(b, 36)
    strings = b[o_strings:o_strings + size_strings]
    pos, end, props = o_struct, min(len(b), o_struct + size_struct), {}
    depth = 0
    while pos + 4 <= end:
        t = be32(b, pos)
        pos += 4
        if t == 1:
            e = b.find(b"\x00", pos)
            pos = (e + 4) & ~3
            depth += 1
        elif t == 2:
            depth -= 1
        elif t == 3:
            ln, no = be32(b, pos), be32(b, pos + 4)
            pos += 8
            val = b[pos:pos + ln]
            pos = (pos + ln + 3) & ~3
            e = strings.find(b"\x00", no)
            nm = strings[no:e].decode("utf-8", "replace") if e >= 0 else "?"
            if depth == 1:
                props[nm] = val
        elif t == 9:
            break
    return props


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", required=True)
    ap.add_argument("--stock", required=True)
    ap.add_argument("--json")
    a = ap.parse_args()

    img = open(a.image, "rb").read()
    stock_full = open(a.stock, "rb").read()

    sf, sranges, spads, scend = parse_header(stock_full)
    stock = stock_full[:scend]                      # pre-AVB content
    orig_image_size = struct.unpack_from(">Q", stock_full, len(stock_full) - 64 + 12)[0]

    f, ranges, pads, cend = parse_header(img)
    checks = []

    def check(name, ok, detail):
        checks.append({"check": name, "ok": bool(ok), "detail": detail})
        return ok

    # V1 size and identity
    check("size_equals_stock_original_image_size", len(img) == orig_image_size,
          {"image": len(img), "stock_original_image_size": orig_image_size})
    check("size_equals_stock_pre_avb_content", len(img) == len(stock),
          {"image": len(img), "stock_pre_avb": len(stock)})
    check("content_end_is_page_aligned", cend == len(img), {"content_end": cend, "size": len(img)})

    # V2 header fields identical except cmdline
    field_diff = {}
    for k, v in f.items():
        if k.endswith("_raw"):
            continue
        sv = sf[k]
        if v != sv:
            field_diff[k] = {"image": v if not isinstance(v, bytes) else v.hex(),
                             "stock": sv if not isinstance(sv, bytes) else sv.hex()}
    check("header_fields_identical_except_cmdline", set(field_diff) == set(),
          {"differing_fields": field_diff})

    # V3 cmdline
    stock_cmd = sf["cmdline_raw"].split(b"\x00")[0].decode()
    img_cmd = f["cmdline_raw"].split(b"\x00")[0].decode()
    expected_cmd = stock_cmd + " " + TOKEN
    check("cmdline_is_stock_plus_token", img_cmd == expected_cmd,
          {"image": img_cmd, "expected": expected_cmd})
    check("cmdline_fits_512_byte_header_field", len(img_cmd) + 1 <= 512,
          {"length": len(img_cmd), "limit": 511})
    after_nul = f["cmdline_raw"][len(img_cmd):]
    check("cmdline_field_zero_after_nul", set(after_nul) == {0}, {"extra_bytes_all_zero": True})
    check("extra_cmdline_untouched_zero", set(f["extra_cmdline_raw"]) == {0}, {"all_zero": True})
    check("id_field_preserved", f["id_raw"] == sf["id_raw"], {"id_hex": f["id_raw"].hex()})
    check("name_field_preserved", f["name"] == sf["name"], {"name": f["name"].hex()})

    # V4 sections byte-identical
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        i0, i1 = ranges[nm]
        s0, s1 = sranges[nm]
        check("section_identical_" + nm, img[i0:i1] == stock[s0:s1],
              {"size": i1 - i0, "sha256": sha(img[i0:i1]), "stock_sha256": sha(stock[s0:s1])})

    # V5 DTB container structure
    d0, d1 = ranges["dtb"]
    dtb = img[d0:d1]
    fdt_list = fdt_count(dtb)
    check("dtb_container_is_20_concatenated_fdts",
          len(fdt_list) == 20 and sum(t for _, t in fdt_list) == len(dtb),
          {"count": len(fdt_list), "sum_totalsize": sum(t for _, t in fdt_list),
           "container_size": len(dtb)})
    rp = root_props(dtb, fdt_list[4][0])
    want = {"qcom,msm-id": bytes.fromhex("0000015300020000"),
            "qcom,board-id": bytes.fromhex("0000000800000000")}
    check("fdt4_selection_keys_stock", all(rp.get(k) == v for k, v in want.items()),
          {"msm_id": rp.get("qcom,msm-id", b"").hex(),
           "board_id": rp.get("qcom,board-id", b"").hex(),
           "dtsi_no": rp.get("oplus,dtsi_no", b"").hex(),
           "pcb_range": rp.get("oplus,pcb_range", b"").hex()})
    # __symbols__ count in FDT #4
    symbols = 0
    b4 = dtb[fdt_list[4][0]:]
    # quick scan: count properties inside a node named __symbols__
    o_s, o_str = be32(b4, 8), be32(b4, 12)
    strs = b4[o_str:o_str + be32(b4, 32)]
    pos, end, depth, in_sym, cur = o_s, min(len(b4), o_s + be32(b4, 36)), 0, False, ""
    while pos + 4 <= end:
        t = be32(b4, pos)
        pos += 4
        if t == 1:
            e = b4.find(b"\x00", pos)
            cur = b4[pos:e].decode("utf-8", "replace")
            pos = (e + 4) & ~3
            depth += 1
            in_sym = (cur == "__symbols__")
        elif t == 2:
            depth -= 1
            if depth <= 1:
                in_sym = False
        elif t == 3:
            ln, no = be32(b4, pos), be32(b4, pos + 4)
            pos += 8 + ln
            pos = (pos + 3) & ~3
            if in_sym:
                symbols += 1
        elif t == 9:
            break
    check("fdt4_symbols_node_has_1626_labels", symbols == 1626, {"symbols": symbols})

    # V6 exact byte diff vs stock pre-AVB content
    n = min(len(stock), len(img))
    runs, i = [], 0
    while i < n:
        if stock[i] != img[i]:
            j = i
            while j < n and stock[j] != img[j]:
                j += 1
            runs.append({"offset": i, "length": j - i,
                         "stock_hex": stock[i:j].hex(), "image_hex": img[i:j].hex()})
            i = j
        else:
            i += 1
    check("exactly_one_change_run_at_expected_offset",
          runs == [{"offset": EXPECTED_DIFF_OFFSET, "length": EXPECTED_DIFF_LEN,
                    "stock_hex": "00" * EXPECTED_DIFF_LEN,
                    "image_hex": b" " + TOKEN.encode() and (b" " + TOKEN.encode()).hex()}],
          {"runs": runs})
    check("token_bytes_at_expected_offset",
          img[EXPECTED_DIFF_OFFSET:EXPECTED_DIFF_OFFSET + EXPECTED_DIFF_LEN] == b" " + TOKEN.encode(),
          {"bytes_hex": img[EXPECTED_DIFF_OFFSET:EXPECTED_DIFF_OFFSET + EXPECTED_DIFF_LEN].hex()})

    # V7 padding stays zero (no hidden data, no residual stock bytes)
    pad_ok = True
    pad_detail = {}
    for nm, (p0, p1) in pads.items():
        if p1 > p0:
            pad_ok = pad_ok and set(img[p0:p1]) == {0}
            pad_detail[nm] = p1 - p0
    hdr_pad = img[1644 + 0:0]  # placeholder
    hdr_pad = img[1660:PAGE]
    pad_ok = pad_ok and set(hdr_pad) == {0}
    pad_detail["header_page"] = len(hdr_pad)
    check("all_padding_zero", pad_ok, pad_detail)

    # V8 AVB
    check("no_avb_footer_in_image", img[-64:-60] != b"AVBf",
          {"last_64_bytes_prefix": img[-64:-60].hex()})
    stock_footer_off = len(stock_full) - 64
    check("stock_has_avb_footer_at_end", stock_full[stock_footer_off:stock_footer_off + 4] == b"AVBf",
          {"offset": stock_footer_off,
           "original_image_size": orig_image_size})

    # V9 load addresses (explicit, for the runbook)
    loads = {"kernel_addr": hex(f["kernel_addr"]), "ramdisk_addr": hex(f["ramdisk_addr"]),
             "second_addr": hex(f["second_addr"]), "tags_addr": hex(f["tags_addr"]),
             "dtb_addr": hex(f["dtb_addr"]), "page_size": f["page_size"],
             "header_version": f["header_version"], "os_version": f"0x{f['os_version']:08x}"}
    check("load_addresses_match_stock",
          all(f[k] == sf[k] for k in ("kernel_addr", "ramdisk_addr", "second_addr", "tags_addr",
                                      "dtb_addr", "page_size", "header_version", "os_version")),
          loads)

    ok = all(c["ok"] for c in checks)
    report = {
        "image": a.image, "image_size": len(img), "image_sha256": sha(img),
        "stock": a.stock, "stock_pre_avb_sha256": sha(stock),
        "stock_partition_sha256": sha(stock_full),
        "cmdline": img_cmd, "cmdline_len": len(img_cmd),
        "expected_property": "ro.boot.diagtest=1",
        "loads": loads,
        "checks_total": len(checks), "checks_failed": [c["check"] for c in checks if not c["ok"]],
        "all_checks_passed": ok, "checks": checks,
    }

    print("=" * 78)
    print("Control A verification")
    print("=" * 78)
    print("image        %s" % a.image)
    print("size         %d B" % len(img))
    print("sha256       %s" % sha(img))
    print("cmdline      %s" % img_cmd)
    print("token         -> property %s" % report["expected_property"])
    print("loads        %s" % json.dumps(loads))
    print("-" * 78)
    for c in checks:
        print("  [%s] %-52s %s" % ("PASS" if c["ok"] else "FAIL", c["check"],
                                   json.dumps(c["detail"])[:110]))
    print("-" * 78)
    print("RESULT: %s (%d checks, %d failed)" %
          ("PASS" if ok else "FAIL", len(checks), len(report["checks_failed"])))
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(report, w, indent=2)
        print("json -> %s" % a.json)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
