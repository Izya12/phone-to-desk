#!/usr/bin/env python3
"""Independent verification of the built Variant B image (offline; no device access).

Checks, against BOTH the Control A image and the stock pre-AVB content:
  * size, header version, load addresses and cmdline identical to Control A;
  * kernel / ramdisk / second / recovery_dtbo sections byte-identical to Control A;
  * the DTB container is structurally intact (20 FDTs, full coverage) and differs
    from Control A's only in the one intended label byte;
  * FDT #4 still has 1 626 `/__symbols__` entries, with CPU0 absent and CPUQ present;
  * the whole image differs from Control A by exactly one byte;
  * no AVB footer (unavoidable: the image cannot be signed);
  * the complete libfdt-algorithm DTBO application: stock overlay entry 1 applies
    successfully to Control A's FDT #4 and fails with `FDT_ERR_NOTFOUND` against
    Variant B's FDT #4 (extracted from the built image).

Usage:
  python tools/verify_variant_b_image.py \
      --variant-b artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img \
      --control-a artifacts/pmos/2026-11-20-diag/control-a-diagtest.img \
      --json docs/evidence/2026-11-20-phase2-variant-b/verify-variant-b.json
"""
import argparse
import hashlib
import importlib.util
import json
import os
import struct
import sys

FDT_MAGIC = b"\xd0\x0d\xfe\xed"
ANDROID_MAGIC = b"ANDROID!"
EXPECTED_SIZE = 78893056
CONTROL_A_SHA = "4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5"
VARIANT_B_SHA = "4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34"
EXPECTED_DIFF_OFFSET = 71267366
DTBO = "artifacts/device/2026-11-20-slot-b/dtbo_b.img"
HERE = os.path.dirname(os.path.abspath(__file__))


def sha(b):
    return hashlib.sha256(b).hexdigest()


def be32(b, o):
    return struct.unpack_from(">I", b, o)[0]


def load_sim():
    spec = importlib.util.spec_from_file_location("fdt_overlay_sim",
                                                  os.path.join(HERE, "fdt_overlay_sim.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def parse_header(d):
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
        "name": bytes(d[48:64]),
        "cmdline": bytes(d[64:576]).split(b"\x00")[0].decode(),
        "id": bytes(d[576:608]),
        "extra_cmdline": bytes(d[608:1632]),
        "recovery_dtbo_size": struct.unpack_from("<I", d, 1632)[0],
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
    return f, ranges, off


def fdt_offsets(container):
    out, pos = [], 0
    while pos + 40 <= len(container) and container[pos:pos + 4] == FDT_MAGIC:
        total = be32(container, pos + 4)
        out.append((pos, total))
        pos += total
    return out, pos


def symbols_count(fdt_blob):
    """Count properties of /__symbols__ in one FDT via a strict token walk."""
    sim = load_sim()
    f = sim.Fdt(fdt_blob)
    node = f.find("/__symbols__")
    if node is None:
        return 0, False
    return len(node.props), True


def symbols_have(fdt_blob, names):
    sim = load_sim()
    f = sim.Fdt(fdt_blob)
    node = f.find("/__symbols__")
    if node is None:
        return {n: False for n in names}
    return {n: (n in node.props) for n in names}


def diff_runs(a, b, limit=10):
    runs, i = [], 0
    n = min(len(a), len(b))
    while i < n and len(runs) < limit:
        if a[i] != b[i]:
            j = i
            while j < n and a[j] != b[j]:
                j += 1
            runs.append({"offset": i, "length": j - i,
                         "a_hex": bytes(a[i:j]).hex()[:80],
                         "b_hex": bytes(b[i:j]).hex()[:80]})
            i = j
        else:
            i += 1
    return runs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--variant-b", default="artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img")
    ap.add_argument("--control-a", default="artifacts/pmos/2026-11-20-diag/control-a-diagtest.img")
    ap.add_argument("--json")
    a = ap.parse_args()

    sim = load_sim()
    b = open(a.variant_b, "rb").read()
    ca = open(a.control_a, "rb").read()
    checks = []

    def check(name, ok, detail):
        checks.append({"check": name, "ok": bool(ok), "detail": detail})
        return ok

    # identity
    check("variant_b_identity", sha(b) == VARIANT_B_SHA and len(b) == EXPECTED_SIZE,
          {"sha256": sha(b), "size": len(b), "expected_sha256": VARIANT_B_SHA})
    check("control_a_identity", sha(ca) == CONTROL_A_SHA, {"sha256": sha(ca)})

    fb, rb, cb_end = parse_header(b)
    fc, rc, cc_end = parse_header(ca)
    check("content_end_page_aligned", cb_end == len(b) == cc_end, {"content_end": cb_end})

    # header / addresses / cmdline identical
    header_keys = ("kernel_size", "kernel_addr", "ramdisk_size", "ramdisk_addr",
                   "second_size", "second_addr", "tags_addr", "page_size",
                   "header_version", "os_version", "name", "cmdline", "id",
                   "extra_cmdline", "recovery_dtbo_size", "header_size",
                   "dtb_size", "dtb_addr")
    differing = {k: {"variant_b": str(fb[k])[:60], "control_a": str(fc[k])[:60]}
                 for k in header_keys if fb[k] != fc[k]}
    check("header_and_cmdline_identical_to_control_a", not differing,
          {"differing_fields": differing, "cmdline_len": len(fb["cmdline"])})
    check("load_addresses_identical",
          all(fb[k] == fc[k] for k in ("kernel_addr", "ramdisk_addr", "second_addr",
                                       "tags_addr", "dtb_addr", "page_size")),
          {k: hex(fb[k]) for k in ("kernel_addr", "ramdisk_addr", "second_addr",
                                   "tags_addr", "dtb_addr")})

    # sections identical
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo"):
        i0, i1 = rb[nm]
        j0, j1 = rc[nm]
        check("section_identical_" + nm, b[i0:i1] == ca[j0:j1],
              {"size": i1 - i0, "sha256": sha(b[i0:i1])})

    # DTB container structure + the one intended difference
    d0, d1 = rb["dtb"]
    c0, c1 = rc["dtb"]
    dtb_b = b[d0:d1]
    dtb_c = ca[c0:c1]
    offs_b, cov_b = fdt_offsets(dtb_b)
    offs_c, cov_c = fdt_offsets(dtb_c)
    check("dtb_container_intact", len(offs_b) == 20 and cov_b == len(dtb_b),
          {"fdt_count": len(offs_b), "covered": cov_b, "size": len(dtb_b)})
    check("dtb_container_differs_by_one_byte_from_control_a",
          diff_runs(dtb_c, dtb_b) == [{"offset": EXPECTED_DIFF_OFFSET - d0, "length": 1,
                                       "a_hex": "30", "b_hex": "51"}],
          {"diff": diff_runs(dtb_c, dtb_b), "dtb_section_offset": d0})

    f4b_off, f4b_size = offs_b[4]
    f4c_off, f4c_size = offs_c[4]
    f4b = dtb_b[f4b_off:f4b_off + f4b_size]
    f4c = dtb_c[f4c_off:f4c_off + f4c_size]
    cnt_b, has_b = symbols_count(f4b)
    cnt_c, has_c = symbols_count(f4c)
    labels_b = symbols_have(f4b, ["CPU0", "CPUQ"])
    check("fdt4_symbols_count_preserved", has_b and has_c and cnt_b == cnt_c == 1626,
          {"variant_b": cnt_b, "control_a": cnt_c})
    check("cpu0_renamed_to_cpuq",
          labels_b == {"CPU0": False, "CPUQ": True},
          {"variant_b": labels_b, "control_a": symbols_have(f4c, ["CPU0", "CPUQ"])})

    # whole-image diff vs Control A
    runs = diff_runs(ca, b, limit=100)
    check("only_one_byte_differs_from_control_a",
          runs == [{"offset": EXPECTED_DIFF_OFFSET, "length": 1,
                    "a_hex": "30", "b_hex": "51"}], {"runs": runs})

    # diff vs stock pre-AVB content
    stock = open("artifacts/device/2026-11-20-slot-b/boot_b.img", "rb").read()[:EXPECTED_SIZE]
    sruns = diff_runs(stock, b, limit=100)
    check("diff_vs_stock_is_cmdline_plus_one_dtb_byte",
          sruns == [{"offset": 329, "length": 23,
                     "a_hex": "00" * 23,
                     "b_hex": (" " + "androidboot.diagtest=1").encode().hex()},
                    {"offset": EXPECTED_DIFF_OFFSET, "length": 1,
                     "a_hex": "30", "b_hex": "51"}],
          {"runs": sruns})

    # AVB
    check("no_avb_footer", b[-64:-60] != b"AVBf", {"last_64_prefix": b[-64:-60].hex()})

    # ---- boot image header v2 `id` field --------------------------------
    # The AOSP v2 digest is documented, and this vendor image does not follow it
    # (see docs/phase2-variant-b-id-investigation.md). Variant B must keep the
    # Control A value unchanged: it is a constant, not an experimental variable.
    def le32(n):
        return struct.pack("<I", n)

    def aosp_v2_id(img, f, r):
        h = hashlib.sha1()
        for nm in ("kernel", "ramdisk", "second"):
            i0, i1 = r[nm]
            h.update(img[i0:i1] + le32(i1 - i0))
        h.update(le32(0))                    # recovery_dtbo absent: size only
        i0, i1 = r["dtb"]
        h.update(img[i0:i1] + le32(i1 - i0))
        return h.digest().hex()

    stored_id_b = b[576:596].hex()
    stored_id_ca = ca[576:596].hex()
    aosp_b = aosp_v2_id(b, fb, rb)
    check("id_field_unchanged_vs_control_a", stored_id_b == stored_id_ca,
          {"variant_b": stored_id_b, "control_a": stored_id_ca})
    check("id_field_is_the_documented_vendor_value",
          stored_id_b == "d8beceae87bfb28d4a1b704937740ffb41403c65",
          {"stored": stored_id_b})
    check("aosp_v2_id_documented_for_variant_b",
          aosp_b == "5c98c5b58f40d600ad3b3a5aa2b33e01f792f894",
          {"aosp_v2_computed": aosp_b})
    check("id_field_not_aosp_consistent_as_documented",
          stored_id_b != aosp_b,
          {"stored": stored_id_b, "aosp_v2_computed": aosp_b,
           "note": "vendor/stale field; stock image behaves the same way and boots"})

    # full DTBO application validation, from the built images
    entry = sim.dtbo_entry_blob(DTBO, 1)
    apply_a = sim.apply_overlay(f4c, entry["blob"])
    apply_b = sim.apply_overlay(f4b, entry["blob"])
    check("overlay_applies_to_control_a_fdt4", apply_a.get("success") is True,
          {"labels": apply_a.get("fixups", {}).get("labels_resolved"),
           "entries": apply_a.get("fixups", {}).get("entries_patched"),
           "fragments": apply_a.get("merge", {}).get("fragments_applied")})
    check("overlay_fails_on_variant_b_fdt4_with_notfound",
          apply_b.get("success") is False and apply_b.get("error_code") == 1,
          {"error": apply_b.get("error"), "stage": apply_b.get("stage"),
           "error_code": apply_b.get("error_code")})
    check("variant_b_missing_label_is_cpu0",
          "CPU0" in (apply_b.get("error") or ""), {"error": apply_b.get("error")})

    ok = all(c["ok"] for c in checks)
    report = {
        "variant_b": {"path": a.variant_b, "size": len(b), "sha256": sha(b)},
        "control_a": {"path": a.control_a, "size": len(ca), "sha256": sha(ca)},
        "change": {"byte_offset": EXPECTED_DIFF_OFFSET, "from": "0x30", "to": "0x51",
                   "meaning": "FDT #4 /__symbols__ label CPU0 -> CPUQ (last character)"},
        "boot_image_id": {
            "variant_b_stored": stored_id_b,
            "control_a_stored": stored_id_ca,
            "variant_b_aosp_v2_computed": aosp_b,
            "aosp_v2_matches_stored": stored_id_b == aosp_b,
            "note": "vendor/stale field; stock image is also non-AOSP-consistent and boots",
        },
        "cmdline": fb["cmdline"],
        "loads": {k: hex(fb[k]) for k in ("kernel_addr", "ramdisk_addr", "second_addr",
                                         "tags_addr", "dtb_addr")},
        "dtbo_application": {
            "overlay": DTBO, "entry": 1,
            "control_a": {k: apply_a.get(k) for k in
                          ("success", "stage", "fixups", "merge", "error", "error_code")},
            "variant_b": {k: apply_b.get(k) for k in
                          ("success", "stage", "findups" if False else "fixups",
                           "error", "error_code")},
        },
        "checks_total": len(checks),
        "checks_failed": [c["check"] for c in checks if not c["ok"]],
        "all_checks_passed": ok,
        "checks": checks,
    }
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(report, w, indent=2)

    print("=" * 78)
    print("Variant B verification")
    print("=" * 78)
    print("variant B sha256 : %s" % sha(b))
    print("size             : %d B" % len(b))
    print("cmdline          : %s" % fb["cmdline"])
    print("loads            : %s" % json.dumps(report["loads"]))
    print("diff vs Control A: %s" % runs)
    print("diff vs stock    : %s" % [(x["offset"], x["length"]) for x in sruns])
    print("-" * 78)
    print("DTBO overlay entry 1 on Control A FDT#4: success=%s labels=%s/%s entries=%s/%s frags=%s/%s"
          % (apply_a.get("success"),
             apply_a.get("fixups", {}).get("labels_resolved"),
             apply_a.get("fixups", {}).get("labels_total"),
             apply_a.get("fixups", {}).get("entries_patched"),
             apply_a.get("fixups", {}).get("entries_total"),
             apply_a.get("merge", {}).get("fragments_applied"),
             apply_a.get("merge", {}).get("fragments")))
    print("DTBO overlay entry 1 on Variant B FDT#4: success=%s stage=%s code=%s"
          % (apply_b.get("success"), apply_b.get("stage"), apply_b.get("error_code")))
    print("   error: %s" % apply_b.get("error"))
    print("-" * 78)
    for c in checks:
        print("  [%s] %s" % ("PASS" if c["ok"] else "FAIL", c["check"]))
    print("RESULT: %s (%d checks, %d failed)"
          % ("PASS" if ok else "FAIL", len(checks), len(report["checks_failed"])))
    if a.json:
        print("json -> %s" % a.json)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
