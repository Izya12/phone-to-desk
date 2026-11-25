#!/usr/bin/env python3
"""Build a legacy (header v0) GM1901 boot image with a new gzip kernel + DTB.

Baseline is the verified Stage A image (SHA-256 3b55051b...), whose kernel
payload is gzip Image.gz followed by the Stage A DTB (e23b31e0...).  This tool
preserves the baseline header, cmdline and initramfs byte-for-byte and replaces
only the kernel payload: NEW_KERNEL.gz + NEW_DTB.

Usage: build_boot_kernel_panel.py BASELINE_IMG NEW_KERNEL.gz NEW_DTB OUT_IMG
"""
import hashlib
import struct
import sys
from pathlib import Path

PAGE = 4096
BASELINE_SHA = "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0"
BASELINE_DTB_SHA = "e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479"


def sha(b):
    return hashlib.sha256(b).hexdigest()


def main(baseline, new_kernel_path, new_dtb_path, out_img):
    base = Path(baseline).read_bytes()
    if sha(base) != BASELINE_SHA:
        raise SystemExit("baseline image SHA-256 mismatch")

    if base[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    (ksize, kaddr, rsize, raddr, ssize, saddr, tags, page, version) = struct.unpack_from(
        "<9I", base, 8)
    if version != 0 or page != PAGE or ssize != 0:
        raise SystemExit("unexpected boot header (need legacy v0/page4096/no second)")

    kernel = base[PAGE:PAGE + ksize]
    # Locate and verify the baseline DTB at the end of the kernel payload.
    magic = b"\xd0\x0d\xfe\xed"
    start = max(0, len(kernel) - 262144)
    pos = start
    found = None
    while True:
        idx = kernel.find(magic, pos)
        if idx < 0:
            break
        totalsize = struct.unpack_from(">I", kernel, idx + 4)[0]
        if idx + totalsize == len(kernel) and sha(kernel[idx:]) == BASELINE_DTB_SHA:
            found = len(kernel) - idx
            break
        pos = idx + 4
    if found is None:
        raise SystemExit("baseline DTB not found at end of kernel payload")
    base_prefix = kernel[:-found]
    if not (base_prefix[:2] == b"\x1f\x8b"):
        raise SystemExit("baseline kernel prefix is not gzip")

    new_kernel = Path(new_kernel_path).read_bytes()
    new_dtb = Path(new_dtb_path).read_bytes()
    if new_kernel[:2] != b"\x1f\x8b":
        raise SystemExit("new kernel is not gzip")
    if new_dtb[:4] != magic or struct.unpack_from(">I", new_dtb, 4)[0] != len(new_dtb):
        raise SystemExit("new DTB magic/totalsize invalid")

    r_off = PAGE + ((ksize + PAGE - 1) // PAGE) * PAGE
    ramdisk = base[r_off:r_off + rsize]
    if len(ramdisk) != rsize:
        raise SystemExit("ramdisk truncated")

    payload = new_kernel + new_dtb
    header = bytearray(base[:PAGE])
    struct.pack_into("<I", header, 8, len(payload))
    legacy = hashlib.sha1(
        payload + struct.pack("<I", len(payload)) +
        ramdisk + struct.pack("<I", len(ramdisk)) +
        struct.pack("<I", 0)
    ).digest().ljust(32, b"\0")
    header[576:608] = legacy

    out = bytes(header) + payload.ljust((len(payload) + PAGE - 1) // PAGE * PAGE, b"\0")
    out += ramdisk.ljust((len(ramdisk) + PAGE - 1) // PAGE * PAGE, b"\0")
    Path(out_img).write_bytes(out)

    chk = Path(out_img).read_bytes()
    h2 = struct.unpack_from("<9I", chk, 8)
    k2 = chk[PAGE:PAGE + h2[0]]
    r2_off = PAGE + ((h2[0] + PAGE - 1) // PAGE) * PAGE
    r2 = chk[r2_off:r2_off + h2[2]]
    assert chk[:8] == base[:8]
    assert chk[12:64] == base[12:64]
    assert chk[64:576] == base[64:576]
    assert chk[608:1632] == base[608:1632]
    assert k2[-len(new_dtb):] == new_dtb
    assert k2[-len(new_dtb) - len(new_kernel):-len(new_dtb)] == new_kernel
    assert r2 == ramdisk
    assert chk[576:608] == legacy
    assert len(chk) == r2_off + ((len(ramdisk) + PAGE - 1) // PAGE) * PAGE

    print(f"baseline image : {sha(base)} ({len(base)} bytes)")
    print(f"baseline DTB   : {found} bytes sha256={BASELINE_DTB_SHA}")
    print(f"old vmlinuz    : {len(base_prefix)} bytes sha256={sha(base_prefix)}")
    print(f"new Image.gz   : {len(new_kernel)} bytes sha256={sha(new_kernel)}")
    print(f"new DTB        : {len(new_dtb)} bytes sha256={sha(new_dtb)}")
    print(f"ramdisk        : {len(ramdisk)} bytes sha256={sha(ramdisk)} (byte-identical)")
    print(f"output image   : {sha(out)} ({len(out)} bytes)")
    print("ALL IMAGE CHECKS PASS")


if __name__ == "__main__":
    if len(sys.argv) != 5:
        raise SystemExit("usage: build_boot_kernel_panel.py BASELINE_IMG NEW_KERNEL.gz NEW_DTB OUT_IMG")
    main(*sys.argv[1:5])

