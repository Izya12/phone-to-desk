#!/usr/bin/env python3
"""Check the Android boot image header v2 `id` field (offline; no device access).

The AOSP algorithm (system/tools/mkbootimg/mkbootimg.py, `write_header` v0-v2):

    def update_sha(sha, f):
        if f:
            sha.update(f.read())          # whole payload from position 0
            f.seek(0)
            sha.update(pack('I', filesize(f)))   # little-endian uint32 size
        else:
            sha.update(pack('I', 0))

    sha = sha1()
    update_sha(sha, kernel)
    update_sha(sha, ramdisk)
    update_sha(sha, second)
    if header_version > 0: update_sha(sha, recovery_dtbo)   # None -> pack('I',0)
    if header_version > 1: update_sha(sha, dtb)
    img_id = pack('32s', sha.digest())          # 20-byte SHA-1, zero padded

So for header v2 with no recovery_dtbo:
  id = SHA1(kernel + LE32(kernel_size) + ramdisk + LE32(ramdisk_size) +
            second + LE32(second_size) + LE32(0) + dtb + LE32(dtb_size))

For investigation the tool also evaluates alternative constructions, so that a
vendor difference can be documented instead of guessed.

Usage:
  python tools/check_bootimg_id.py \
      --image artifacts/device/2026-11-20-slot-b/boot_b.img \
      --image artifacts/pmos/2026-11-20-diag/control-a-diagtest.img \
      --image artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img \
      --json docs/evidence/2026-11-20-phase2-variant-b/bootimg-id.json
"""
import argparse
import hashlib
import json
import os
import struct
import sys

MAGIC = b"ANDROID!"
PAGE = 4096


def le32(n):
    return struct.pack("<I", n)


def parse(d):
    if d[:8] != MAGIC:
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
        "name": bytes(d[48:64]),
        "cmdline": bytes(d[64:576]).split(b"\x00")[0].decode(errors="replace"),
        "id_stored": bytes(d[576:608]),
        "extra_cmdline": bytes(d[608:1632]),
        "recovery_dtbo_size": struct.unpack_from("<I", d, 1632)[0],
        "recovery_dtbo_offset": struct.unpack_from("<Q", d, 1636)[0],
        "header_size": struct.unpack_from("<I", d, 1644)[0],
        "dtb_size": struct.unpack_from("<I", d, 1648)[0],
        "dtb_addr": struct.unpack_from("<Q", d, 1652)[0],
    }
    ps = f["page_size"]
    hs = f["header_size"]

    def pages(n):
        return (n + ps - 1) // ps

    off = ps * ((hs + ps - 1) // ps)
    ranges = {}
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        size = f[nm + "_size"]
        ranges[nm] = (off, off + size)
        off += ps * pages(size)
    f["content_end"] = off
    return f, ranges


def payloads(d, f, r):
    out = {}
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        i0, i1 = r[nm]
        out[nm] = d[i0:i1]
    out["sizes"] = {nm: len(out[nm]) for nm in out}
    return out


def aosp_v2_id(p):
    """The exact AOSP v2 construction (recovery_dtbo is empty here)."""
    h = hashlib.sha1()
    h.update(p["kernel"] + le32(len(p["kernel"])))
    h.update(p["ramdisk"] + le32(len(p["ramdisk"])))
    h.update(p["second"] + le32(len(p["second"])))
    h.update(le32(0))                       # recovery_dtbo is None -> size only
    h.update(p["dtb"] + le32(len(p["dtb"])))
    return h.digest()


def aosp_v1_id(p):
    h = hashlib.sha1()
    h.update(p["kernel"] + le32(len(p["kernel"])))
    h.update(p["ramdisk"] + le32(len(p["ramdisk"])))
    h.update(p["second"] + le32(len(p["second"])))
    return h.digest()


def alternatives(p, f):
    """Other plausible constructions, for documenting a vendor difference."""
    k, r, s, d = p["kernel"], p["ramdisk"], p["second"], p["dtb"]
    out = {}
    out["v2_without_empty_recovery_slot"] = hashlib.sha1(
        k + le32(len(k)) + r + le32(len(r)) + s + le32(len(s)) + d + le32(len(d))).digest()
    out["v2_with_recovery_bytes_and_size"] = hashlib.sha1(
        k + le32(len(k)) + r + le32(len(r)) + s + le32(len(s)) +
        p["recovery_dtbo"] + le32(len(p["recovery_dtbo"])) + d + le32(len(d))).digest()
    out["v2_payloads_only_no_sizes"] = hashlib.sha1(k + r + s + d).digest()
    out["v2_payloads_and_sizes_no_dtbo"] = hashlib.sha1(
        k + le32(len(k)) + r + le32(len(r)) + s + le32(len(s))).digest()
    out["v2_including_cmdline"] = hashlib.sha1(
        k + le32(len(k)) + r + le32(len(r)) + s + le32(len(s)) + le32(0) +
        d + le32(len(d)) + f["cmdline"].encode() + f["extra_cmdline"]).digest()
    out["v1"] = aosp_v1_id(p)
    return out


def analyse(path):
    raw = open(path, "rb").read()
    f, r = parse(raw)
    p = payloads(raw, f, r)
    expected = aosp_v2_id(p)
    stored = f["id_stored"]
    stored20 = stored[:20]
    alts = alternatives(p, f)
    alt_match = [name for name, dig in alts.items() if dig[:20] == stored20]
    return {
        "path": path,
        "size": len(raw),
        "header_version": f["header_version"],
        "page_size": f["page_size"],
        "header_size": f["header_size"],
        "sections": p["sizes"],
        "cmdline_len": len(f["cmdline"]),
        "content_end": f["content_end"],
        "stored_id_hex": stored.hex(),
        "stored_id_sha1_part_hex": stored20.hex(),
        "stored_id_tail_hex": stored[20:].hex(),
        "aosp_v2_expected_hex": expected.hex(),
        "aosp_v2_matches_stored": expected == stored20,
        "aosp_v2_expected_full32_hex": (expected + b"\x00" * 12).hex(),
        "alternatives_sha1_hex": {k: v.hex() for k, v in alts.items()},
        "alternative_matches": alt_match,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--image", action="append", required=True)
    ap.add_argument("--json")
    a = ap.parse_args()
    results = [analyse(p) for p in a.image]
    ok = all(r["aosp_v2_matches_stored"] for r in results)
    for r in results:
        print("=" * 78)
        print("image            : %s" % r["path"])
        print("size             : %d B" % r["size"])
        print("header           : v%d page=%d header_size=%d sections=%s"
              % (r["header_version"], r["page_size"], r["header_size"], r["sections"]))
        print("stored id        : %s" % r["stored_id_hex"])
        print("  sha1 part      : %s" % r["stored_id_sha1_part_hex"])
        print("  tail (pad)     : %s" % r["stored_id_tail_hex"])
        print("AOSP v2 computed : %s" % r["aosp_v2_expected_hex"])
        print("MATCH            : %s" % r["aosp_v2_matches_stored"])
        if r["alternative_matches"]:
            print("alt hypotheses matching stored id: %s" % r["alternative_matches"])
    report = {"all_images_match_aosp_v2": ok, "images": results}
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(report, w, indent=2)
        print("json -> %s" % a.json)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
