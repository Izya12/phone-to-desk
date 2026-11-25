#!/usr/bin/env python3
"""Build a boot image from a verified baseline by replacing only the appended
DTB.  Generalised from tools/phase3/build_ufs_production.py + build_bt_dtb_fix.

Guarantees enforced (all fail closed):
  * baseline image SHA-256 matches the expected value;
  * the baseline image ends with exactly the expected baseline DTB (SHA-256);
  * the header is Android boot v0, page size 4096, no second stage image;
  * the kernel payload before the DTB is preserved byte for byte;
  * the ramdisk, cmdline (~512 B) and extra_cmdline (1024 B) are preserved;
  * the AOSP legacy id is recomputed over the new sections;
  * output size arithmetic is exact.

Usage:
  build_boot_dtb.py BASELINE_IMG EXPECTED_IMG_SHA EXPECTED_DTB_SHA NEW_DTB OUT_IMG
"""
import hashlib
import struct
import sys
from pathlib import Path

PAGE = 4096


def sha(b):
    return hashlib.sha256(b).hexdigest()


def read_header(img):
    if img[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    (ksize, kaddr, rsize, raddr, ssize, saddr, tags, page, version) = struct.unpack_from(
        "<9I", img, 8)
    if version != 0:
        raise SystemExit(f"unexpected boot header version {version}")
    if page != PAGE:
        raise SystemExit(f"unexpected page size {page}")
    if ssize != 0:
        raise SystemExit("second stage image not supported by this builder")
    return dict(ksize=ksize, rsize=rsize, ssize=ssize, page=page)


def main(baseline, expect_img_sha, expect_dtb_sha, new_dtb, out_img):
    base = Path(baseline).read_bytes()
    base_sha = sha(base)
    if base_sha != expect_img_sha:
        raise SystemExit(f"baseline image SHA-256 mismatch: {base_sha}")

    h = read_header(base)
    kernel = base[PAGE:PAGE + h["ksize"]]
    dtb = Path(new_dtb).read_bytes()

    # Locate the appended baseline DTB: it must end exactly at the end of the
    # kernel payload and its FDT totalsize must place its magic at that offset.
    found = None
    magic = b"\xd0\x0d\xfe\xed"
    start = max(0, len(kernel) - 262144)
    pos = start
    while True:
        idx = kernel.find(magic, pos)
        if idx < 0:
            break
        if idx + 8 <= len(kernel):
            totalsize = struct.unpack_from(">I", kernel, idx + 4)[0]
            if idx + totalsize == len(kernel) and sha(kernel[idx:]) == expect_dtb_sha:
                found = len(kernel) - idx
                break
        pos = idx + 4
    if found is None:
        raise SystemExit("baseline DTB (expected SHA-256) not found at the end of the kernel payload")
    base_prefix = kernel[:-found]

    r_off = PAGE + ((h["ksize"] + PAGE - 1) // PAGE) * PAGE
    ramdisk = base[r_off:r_off + h["rsize"]]
    if len(ramdisk) != h["rsize"]:
        raise SystemExit("ramdisk truncated")

    new_kernel = base_prefix + dtb
    header = bytearray(base[:PAGE])
    struct.pack_into("<I", header, 8, len(new_kernel))
    # AOSP legacy id: sha1(kernel + kernel_size + ramdisk + ramdisk_size + second_size)
    legacy = hashlib.sha1(
        new_kernel + struct.pack("<I", len(new_kernel)) +
        ramdisk + struct.pack("<I", len(ramdisk)) +
        struct.pack("<I", 0)
    ).digest().ljust(32, b"\0")
    header[576:608] = legacy

    out = bytearray(header)
    out += new_kernel
    out += b"\0" * (PAGE - len(new_kernel) % PAGE)
    out += ramdisk
    out += b"\0" * (PAGE - len(ramdisk) % PAGE)

    Path(out_img).write_bytes(bytes(out))

    # --- verification -------------------------------------------------------
    chk = Path(out_img).read_bytes()
    h2 = read_header(chk)
    k2 = chk[PAGE:PAGE + h2["ksize"]]
    r2_off = PAGE + ((h2["ksize"] + PAGE - 1) // PAGE) * PAGE
    r2 = chk[r2_off:r2_off + h2["rsize"]]
    assert chk[:8] == base[:8]
    assert chk[12:64] == base[12:64]                 # kernel/ramdisk addrs, tags, page, version
    assert chk[64:576] == base[64:576]               # cmdline
    assert chk[608:1632] == base[608:1632]           # extra_cmdline
    assert k2[:len(base_prefix)] == base_prefix      # vmlinuz byte-identical
    assert sha(k2[-len(dtb):]) == sha(dtb)           # new DTB embedded
    assert r2 == ramdisk                             # initramfs byte-identical
    assert len(chk) == r2_off + ((len(ramdisk) + PAGE - 1) // PAGE) * PAGE
    assert chk[576:608] == legacy

    print(f"baseline image : {base_sha} ({len(base)} bytes)")
    print(f"baseline DTB   : {found} bytes sha256={expect_dtb_sha}")
    print(f"new DTB        : {len(dtb)} bytes sha256={sha(dtb)}")
    print(f"vmlinuz        : {len(base_prefix)} bytes sha256={sha(base_prefix)} (byte-identical)")
    print(f"ramdisk        : {len(ramdisk)} bytes sha256={sha(ramdisk)} (byte-identical)")
    print(f"output image   : {sha(bytes(out))} ({len(out)} bytes)")
    print("ALL IMAGE CHECKS PASS")


if __name__ == "__main__":
    if len(sys.argv) != 6:
        raise SystemExit(
            "usage: build_boot_dtb.py BASELINE_IMG EXPECTED_IMG_SHA EXPECTED_DTB_SHA NEW_DTB OUT_IMG")
    main(*sys.argv[1:6])
