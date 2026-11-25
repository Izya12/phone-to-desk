#!/usr/bin/env python3
"""Build Variant B from the validated Control A image (offline; no device access).

Variant B = Control A with exactly one byte changed: the last character of the
device-tree symbol label `CPU0` -> `CPUQ` inside FDT #4 of the boot image's DTB
container (`/__symbols__`). Everything else - kernel, ramdisk, boot header,
cmdline, load addresses, padding and the other 19 FDTs - is copied byte for byte.

The rename is proven safe before applying it:
  * the label string occurs exactly once in FDT #4's strings block;
  * exactly one property name-offset references it (the `/__symbols__` entry);
  * no inline node name equals the label;
  * the replacement string does not already exist;
  * the label is present in `/__symbols__` and the replacement is not.

The tool refuses to write an image whose only difference from Control A is not
exactly the intended one byte.

Usage:
  python tools/build_variant_b.py \
      --control-a artifacts/pmos/2026-11-20-diag/control-a-diagtest.img \
      --out artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img \
      --json docs/evidence/2026-11-20-phase2-variant-b/build-variant-b.json
"""
import argparse
import hashlib
import json
import os
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
ANDROID_MAGIC = b"ANDROID!"
PAGE = 4096
CONTROL_A_SHA = "4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5"
STOCK_DTB_SHA = "f3afd969891fa461afe3bf61711863e6be3ba462d47e93794af1455b03253572"
EXPECTED_SIZE = 78893056
LABEL = "CPU0"
NEW_LABEL = "CPUQ"


def sha(b):
    return hashlib.sha256(b).hexdigest()


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def parse_header(d):
    if d[:8] != ANDROID_MAGIC:
        raise SystemExit("not an Android boot image")
    f = {
        "kernel_size": struct.unpack_from("<I", d, 8)[0],
        "kernel_addr": struct.unpack_from("<I", d, 12)[0],
        "ramdisk_size": struct.unpack_from("<I", d, 16)[0],
        "ramdisk_addr": struct.unpack_from("<I", d, 20)[0],
        "second_size": struct.unpack_from("<I", d, 24)[0],
        "second_addr": struct.unpack_from("<I", d, 28)[0],
        "tags_addr": struct.unpack_from("<I", d, 32)[0],
        "page_size": struct.unpack_from("<I", d, 36)[0],
        "header_version": struct.unpack_from("<I", d, 40)[0],
        "os_version": struct.unpack_from("<I", d, 44)[0],
        "name": d[48:64],
        "cmdline_raw": d[64:576],
        "id_raw": d[576:608],
        "extra_cmdline_raw": d[608:1632],
        "recovery_dtbo_size": struct.unpack_from("<I", d, 1632)[0],
        "recovery_dtbo_offset": struct.unpack_from("<Q", d, 1636)[0],
        "header_size": struct.unpack_from("<I", d, 1644)[0],
        "dtb_size": struct.unpack_from("<I", d, 1648)[0],
        "dtb_addr": struct.unpack_from("<Q", d, 1652)[0],
    }
    ps, hs = f["page_size"], f["header_size"]
    off = ps * ((hs + ps - 1) // ps)

    def pages(n):
        return (n + ps - 1) // ps

    ranges = {}
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        size = f[nm + "_size"]
        ranges[nm] = (off, off + size)
        off += ps * pages(size)
    return f, ranges


def fdt_offsets(container):
    out, pos = [], 0
    while pos + 40 <= len(container) and container[pos:pos + 4] == FDT_MAGIC:
        total = be32(container, pos + 4)
        if total < 40 or pos + total > len(container):
            raise SystemExit("invalid FDT totalsize at %d" % pos)
        out.append((pos, total))
        pos += total
    return out, pos


def walk_struct(blob):
    """Properties (path, nameoff) and inline node names of one FDT."""
    o_struct = be32(blob, 8)
    size_struct = be32(blob, 36)
    pos, end = o_struct, o_struct + size_struct
    stack, props, names = [], [], []
    while pos + 4 <= end:
        tok = be32(blob, pos)
        pos += 4
        if tok == 1:
            e = blob.find(b"\x00", pos)
            nm = blob[pos:e].decode("utf-8", "replace")
            pos = (e + 4) & ~3
            stack.append(nm)
            names.append(nm)
        elif tok == 2:
            stack.pop()
        elif tok == 3:
            ln, nameoff = be32(blob, pos), be32(blob, pos + 4)
            pos += 8
            path = "/" + "/".join(stack[1:]) if len(stack) > 1 else "/"
            props.append({"path": path, "nameoff": nameoff})
            pos = (pos + ln + 3) & ~3
        elif tok == 9:
            break
    return props, names


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--control-a",
                    default="artifacts/pmos/2026-11-20-diag/control-a-diagtest.img")
    ap.add_argument("--out",
                    default="artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img")
    ap.add_argument("--json")
    a = ap.parse_args()

    img = bytearray(open(a.control_a, "rb").read())
    checks = []

    def check(name, ok, detail):
        checks.append({"check": name, "ok": bool(ok), "detail": detail})
        if not ok:
            print("FAILED CHECK: %s -> %s" % (name, detail))
            sys.exit(1)

    check("control_a_identity", sha(img) == CONTROL_A_SHA and len(img) == EXPECTED_SIZE,
          {"sha256": sha(img), "size": len(img)})

    f, r = parse_header(img)
    check("header_is_v2", f["header_version"] == 2 and f["page_size"] == PAGE,
          {"header_version": f["header_version"], "page_size": f["page_size"]})
    d0, d1 = r["dtb"]
    dtb = bytes(img[d0:d1])
    check("dtb_container_is_stock", sha(dtb) == STOCK_DTB_SHA and len(dtb) == f["dtb_size"],
          {"sha256": sha(dtb), "size": len(dtb)})

    offsets, covered = fdt_offsets(dtb)
    check("dtb_container_has_20_fdts_and_full_coverage",
          len(offsets) == 20 and covered == len(dtb),
          {"fdt_count": len(offsets), "covered": covered, "container": len(dtb)})

    f4_off, f4_size = offsets[4]
    f4 = dtb[f4_off:f4_off + f4_size]
    strings_off = be32(f4, 12)
    strings_len = be32(f4, 32)
    strings = f4[strings_off:strings_off + strings_len]
    needle = LABEL.encode() + b"\x00"
    check("label_string_occurs_once_in_strings", strings.count(needle) == 1,
          {"occurrences": strings.count(needle)})
    rel = strings.find(needle)
    check("replacement_string_absent", NEW_LABEL.encode() + b"\x00" not in strings,
          {"new_label": NEW_LABEL})

    props, node_names = walk_struct(f4)
    refs = [p for p in props if p["nameoff"] == rel]
    check("exactly_one_property_references_label", len(refs) == 1,
          {"refs": refs, "total_properties": len(props)})
    check("reference_is_symbols_entry", refs[0]["path"] == "/__symbols__", refs[0])
    check("no_inline_node_name_equals_label", [n for n in node_names if n == LABEL] == [],
          {"node_names_with_label": [n for n in node_names if n == LABEL]})
    check("same_length", len(LABEL) == len(NEW_LABEL), {"len": len(LABEL)})

    # apply the single-byte rename (last character of the label string)
    pos = d0 + f4_off + strings_off + rel + (len(LABEL) - 1)
    old_byte = img[pos]
    new_byte = ord(NEW_LABEL[-1])
    check("byte_at_target_is_label_last_char", old_byte == ord(LABEL[-1]),
          {"offset": pos, "old": hex(old_byte), "expected": hex(ord(LABEL[-1]))})
    img[pos] = new_byte

    # verify the only difference from Control A is that one byte
    control = open(a.control_a, "rb").read()
    runs, i = [], 0
    while i < len(control):
        if control[i] != img[i]:
            j = i
            while j < len(control) and control[j] != img[j]:
                j += 1
            runs.append({"offset": i, "length": j - i,
                         "control_a_hex": control[i:j].hex(),
                         "variant_b_hex": bytes(img[i:j]).hex()})
            i = j
        else:
            i += 1
    check("only_one_byte_differs_from_control_a",
          runs == [{"offset": pos, "length": 1,
                    "control_a_hex": control[pos:pos + 1].hex(),
                    "variant_b_hex": bytes(img[pos:pos + 1]).hex()}], {"runs": runs})

    out_bytes = bytes(img)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "wb") as w:
        w.write(out_bytes)

    # diff vs stock pre-AVB content (expected: cmdline run + this byte)
    stock = open("artifacts/device/2026-11-20-slot-b/boot_b.img", "rb").read()
    stock_content = stock[:EXPECTED_SIZE]
    stock_runs, i = [], 0
    while i < len(stock_content):
        if stock_content[i] != out_bytes[i]:
            j = i
            while j < len(stock_content) and stock_content[j] != out_bytes[j]:
                j += 1
            stock_runs.append({"offset": i, "length": j - i,
                               "stock_hex": stock_content[i:j].hex()[:80],
                               "variant_b_hex": out_bytes[i:j].hex()[:80]})
            i = j
        else:
            i += 1

    report = {
        "variant_b": {"path": a.out, "size": len(out_bytes), "sha256": sha(out_bytes),
                      "diff_vs_control_a": runs, "diff_vs_control_a_count": len(runs),
                      "diff_vs_stock_pre_avb": stock_runs,
                      "diff_vs_stock_pre_avb_count": len(stock_runs)},
        "control_a": {"path": a.control_a, "size": len(control), "sha256": sha(control)},
        "change": {"fdt_index": 4, "label_old": LABEL, "label_new": NEW_LABEL,
                   "byte_offset_in_image": pos, "old_byte_hex": hex(old_byte),
                   "new_byte_hex": hex(new_byte),
                   "container_offset": f4_off,
                   "string_offset_in_fdt": strings_off + rel},
        "header": {k: (bytes(v).hex() if isinstance(v, (bytes, bytearray)) else v)
                   for k, v in f.items()},
        "checks_total": len(checks), "checks_failed": [c["check"] for c in checks if not c["ok"]],
        "all_checks_passed": all(c["ok"] for c in checks), "checks": checks,
    }
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(report, w, indent=2)

    print("=" * 78)
    print("Variant B build")
    print("=" * 78)
    print("control A sha256 : %s" % sha(control))
    print("variant B sha256 : %s" % sha(out_bytes))
    print("variant B size   : %d B" % len(out_bytes))
    print("change           : FDT #4 __symbols__ %s -> %s, one byte at image offset %d (%s -> %s)"
          % (LABEL, NEW_LABEL, pos, hex(old_byte), hex(new_byte)))
    print("diff vs Control A: %d run(s) %s" % (len(runs), runs))
    print("diff vs stock    : %d run(s) %s" % (len(stock_runs),
                                                [(x["offset"], x["length"]) for x in stock_runs]))
    print("-" * 78)
    for c in checks:
        print("  [%s] %s" % ("PASS" if c["ok"] else "FAIL", c["check"]))
    print("RESULT: %s (%d checks)" % ("PASS" if report["all_checks_passed"] else "FAIL", len(checks)))
    if a.json:
        print("json -> %s" % a.json)


if __name__ == "__main__":
    main()
