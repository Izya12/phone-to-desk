#!/usr/bin/env python3
"""Build a byte-faithful Android boot image, header v2 (GM1901 Phase 2, Control A).

The tool is only trusted after it reproduces the stock image byte-for-byte from
the stock image's own sections and header fields (`--self-test`). Control A is
then produced by appending `androidboot.diagtest=1` to the cmdline of that exact
reconstruction.

Header v2 layout (1660 bytes, page 4096):
  0     magic[8] "ANDROID!"
  8     kernel_size            u32
  12    kernel_addr            u32
  16    ramdisk_size           u32
  20    ramdisk_addr           u32
  24    second_size            u32
  28    second_addr            u32
  32    tags_addr              u32
  36    page_size              u32
  40    header_version         u32
  44    os_version             u32
  48    name[16]
  64    cmdline[512]
  576   id[32]
  608   extra_cmdline[1024]
  1632  recovery_dtbo_size     u32
  1636  recovery_dtbo_offset   u64
  1644  header_size            u32
  1648  dtb_size               u32
  1652  dtb_addr               u64

Usage:
  python tools/mk_android_bootimg_v2.py --self-test
  python tools/mk_android_bootimg_v2.py --out <file> --append-cmdline TOKEN [--json J]

Read-only with respect to the source image; writes only the requested output.
"""
import argparse
import hashlib
import json
import os
import struct
import sys

ANDROID_MAGIC = b"ANDROID!"
PAGE = 4096
HEADER_SIZE_V2 = 1660


def sha(b):
    return hashlib.sha256(b).hexdigest()


def parse_v2(path):
    """Return header fields and section bytes of a header-v2 boot image."""
    data = open(path, "rb").read()
    if data[:8] != ANDROID_MAGIC:
        raise SystemExit("%s: not an Android boot image" % path)
    hv = struct.unpack_from("<I", data, 40)[0]
    if hv != 2:
        raise SystemExit("%s: header_version %d, only v2 is supported here" % (path, hv))
    ps = struct.unpack_from("<I", data, 36)[0]
    hs = struct.unpack_from("<I", data, 1644)[0]
    f = {
        "kernel_size": struct.unpack_from("<I", data, 8)[0],
        "kernel_addr": struct.unpack_from("<I", data, 12)[0],
        "ramdisk_size": struct.unpack_from("<I", data, 16)[0],
        "ramdisk_addr": struct.unpack_from("<I", data, 20)[0],
        "second_size": struct.unpack_from("<I", data, 24)[0],
        "second_addr": struct.unpack_from("<I", data, 28)[0],
        "tags_addr": struct.unpack_from("<I", data, 32)[0],
        "page_size": ps,
        "header_version": hv,
        "os_version": struct.unpack_from("<I", data, 44)[0],
        "name": data[48:64],
        "cmdline_raw": data[64:576],
        "id_raw": data[576:608],
        "extra_cmdline_raw": data[608:1632],
        "recovery_dtbo_size": struct.unpack_from("<I", data, 1632)[0],
        "recovery_dtbo_offset": struct.unpack_from("<Q", data, 1636)[0],
        "header_size": hs,
        "dtb_size": struct.unpack_from("<I", data, 1648)[0],
        "dtb_addr": struct.unpack_from("<Q", data, 1652)[0],
    }

    def pages(n):
        return (n + ps - 1) // ps

    off = ps * ((hs + ps - 1) // ps if hs else 1)
    secs = {}
    for name, size in (("kernel", f["kernel_size"]), ("ramdisk", f["ramdisk_size"]),
                       ("second", f["second_size"]),
                       ("recovery_dtbo", f["recovery_dtbo_size"]),
                       ("dtb", f["dtb_size"])):
        secs[name] = data[off:off + size]
        off += ps * pages(size)
    f["sections"] = secs
    f["source_size"] = len(data)
    f["content_end"] = off
    return f


def build(f, cmdline=None):
    """Serialise header v2 + padded sections. cmdline=None keeps the stock bytes."""
    ps = f["page_size"]
    if ps != PAGE:
        raise SystemExit("unexpected page size %d" % ps)

    if cmdline is None:
        cmdline_raw = f["cmdline_raw"]
    else:
        b = cmdline.encode("utf-8")
        if len(b) + 1 > 512:
            raise SystemExit("cmdline does not fit in the 512-byte header field (%d bytes)" % len(b))
        cmdline_raw = b.ljust(512, b"\x00")

    h = bytearray(HEADER_SIZE_V2)
    struct.pack_into(">8s", h, 0, ANDROID_MAGIC)  # magic is fixed-width bytes
    struct.pack_into("<I", h, 8, f["kernel_size"])
    struct.pack_into("<I", h, 12, f["kernel_addr"])
    struct.pack_into("<I", h, 16, f["ramdisk_size"])
    struct.pack_into("<I", h, 20, f["ramdisk_addr"])
    struct.pack_into("<I", h, 24, f["second_size"])
    struct.pack_into("<I", h, 28, f["second_addr"])
    struct.pack_into("<I", h, 32, f["tags_addr"])
    struct.pack_into("<I", h, 36, f["page_size"])
    struct.pack_into("<I", h, 40, f["header_version"])
    struct.pack_into("<I", h, 44, f["os_version"])
    h[48:64] = f["name"]
    h[64:576] = cmdline_raw
    h[576:608] = f["id_raw"]
    h[608:1632] = f["extra_cmdline_raw"]
    struct.pack_into("<I", h, 1632, f["recovery_dtbo_size"])
    struct.pack_into("<Q", h, 1636, f["recovery_dtbo_offset"])
    struct.pack_into("<I", h, 1644, f["header_size"])
    struct.pack_into("<I", h, 1648, f["dtb_size"])
    struct.pack_into("<Q", h, 1652, f["dtb_addr"])

    def pad(data):
        n = (len(data) + ps - 1) // ps * ps
        if not data:
            return b""
        return data + b"\x00" * (n - len(data))

    return (pad(bytes(h)) + pad(f["sections"]["kernel"]) + pad(f["sections"]["ramdisk"]) +
            pad(f["sections"]["second"]) + pad(f["sections"]["recovery_dtbo"]) +
            pad(f["sections"]["dtb"]))


def diff_runs(a, b, limit=64):
    runs = []
    n = min(len(a), len(b))
    i = 0
    while i < n and len(runs) < limit:
        if a[i] != b[i]:
            j = i
            while j < n and a[j] != b[j]:
                j += 1
            runs.append({"offset": i, "length": j - i,
                         "a_hex": a[i:j].hex()[:120], "b_hex": b[i:j].hex()[:120]})
            i = j
        else:
            i += 1
    return runs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--source", default="artifacts/device/2026-11-20-slot-b/boot_b.img")
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument("--out")
    ap.add_argument("--append-cmdline", default=None,
                    help="token appended to the stock cmdline with one space")
    ap.add_argument("--json")
    a = ap.parse_args()

    f = parse_v2(a.source)
    stock = open(a.source, "rb").read()
    stock_content = stock[:f["content_end"]]
    rebuilt = build(f)
    runs = diff_runs(stock_content, rebuilt)
    print("source              %s (%d B)" % (a.source, len(stock)))
    print("kernel              %d B sha256 %s" % (f["kernel_size"], sha(f["sections"]["kernel"])))
    print("ramdisk             %d B sha256 %s" % (f["ramdisk_size"], sha(f["sections"]["ramdisk"])))
    print("dtb                 %d B sha256 %s" % (f["dtb_size"], sha(f["sections"]["dtb"])))
    print("content_end         %d B (+%d B page padding)"
          % (f["content_end"], f["content_end"] - (f["content_end"] // PAGE * PAGE)))
    print("rebuild             %d B sha256 %s" % (len(rebuilt), sha(rebuilt)))
    print("self-test diff runs %d %s" % (len(runs), "IDENTICAL" if not runs else runs[:3]))

    res = {
        "source": a.source, "source_size": len(stock),
        "content_size": f["content_end"], "rebuilt_sha256": sha(rebuilt),
        "rebuilt_size": len(rebuilt),
        "sections": {k: {"size": len(v), "sha256": sha(v)} for k, v in f["sections"].items()},
        "header": {k: f[k] for k in ("kernel_addr", "ramdisk_addr", "second_addr", "tags_addr",
                                     "page_size", "header_version", "os_version", "header_size",
                                     "dtb_size", "dtb_addr", "recovery_dtbo_size")},
        "self_test_identical": not runs,
        "self_test_diff_runs": runs,
    }

    if a.self_test:
        if runs:
            print("SELF-TEST FAILED: packer does not reproduce the stock image")
            sys.exit(1)
        print("SELF-TEST PASSED: packer reproduces the stock image byte-for-byte")

    if a.out:
        stock_cmd = f["cmdline_raw"].split(b"\x00")[0].decode()
        if a.append_cmdline:
            new_cmd = stock_cmd + " " + a.append_cmdline
        else:
            new_cmd = stock_cmd
        img = build(f, new_cmd)
        os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
        with open(a.out, "wb") as w:
            w.write(img)
        d = diff_runs(stock_content, img, limit=1000)
        res.update({
            "out": a.out, "out_size": len(img), "out_sha256": sha(img),
            "cmdline": new_cmd, "cmdline_len": len(new_cmd),
            "cmdline_fits_512": len(new_cmd) + 1 <= 512,
            "diff_vs_stock_content_runs": d, "diff_vs_stock_content_count": len(d),
            "avb_footer_present": img[-64:-60] == b"AVBf",
        })
        print()
        print("wrote %s (%d B) sha256 %s" % (a.out, len(img), sha(img)))
        print("cmdline (%d B): %s" % (len(new_cmd), new_cmd))
        print("diff vs stock content: %d run(s) %s" % (len(d), d))

    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(res, w, indent=2)
        print("json -> %s" % a.json)


if __name__ == "__main__":
    main()
