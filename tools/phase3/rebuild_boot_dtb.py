#!/usr/bin/env python3
"""Rebuild the GM1901 boot image with a replacement appended DTB.

The kernel payload (`vmlinuz`) and the initramfs are carried over byte-for-byte
from the installed baseline image; only the appended device tree changes, so the
result differs from the installed image by exactly the DTB content and the
recomputed legacy image ID / kernel size field.

Usage: rebuild_boot_dtb.py BASELINE_BOOT_IMG NEW_DTB OUTPUT_IMG
"""

import hashlib
import struct
import sys
from pathlib import Path

BASELINE = "220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9"
BASELINE_DTB_BYTES = 98028
BASELINE_DTB_SHA = "8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a"


def require(cond, msg):
    if not cond:
        raise ValueError(msg)


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def align(size, page):
    return (size + page - 1) // page * page


def legacy_id(kernel, ramdisk):
    digest = hashlib.sha1()
    for section in (kernel, ramdisk, b""):
        digest.update(section)
        digest.update(struct.pack("<I", len(section)))
    return digest.digest().ljust(32, b"\0")


def main():
    baseline, dtb_path, out_path = sys.argv[1], sys.argv[2], sys.argv[3]
    boot = Path(baseline).read_bytes()
    new_dtb = Path(dtb_path).read_bytes()

    require(sha256(boot) == BASELINE, "baseline boot image hash mismatch")
    (kernel_size, _, ramdisk_size, _, second_size, _, _,
     page, version) = struct.unpack_from("<9I", boot, 8)
    require(boot[:8] == b"ANDROID!" and version == 0 and page == 4096,
            "unexpected boot image header")
    require(second_size == 0, "unexpected second-stage size")

    kernel = boot[page:page + kernel_size]
    ramdisk_start = page + align(kernel_size, page)
    ramdisk = boot[ramdisk_start:ramdisk_start + ramdisk_size]

    vmlinuz = kernel[:kernel_size - BASELINE_DTB_BYTES]
    old_dtb = kernel[kernel_size - BASELINE_DTB_BYTES:]
    require(len(old_dtb) == BASELINE_DTB_BYTES, "baseline DTB length mismatch")
    require(sha256(old_dtb) == BASELINE_DTB_SHA, "baseline DTB hash mismatch")
    require(new_dtb[:4] == b"\xd0\x0d\xfe\xed", "new DTB has no FDT magic")
    require(struct.unpack_from(">I", new_dtb, 4)[0] == len(new_dtb),
            "new DTB totalsize does not match its length")

    header = bytearray(boot[:page])
    payload = vmlinuz + new_dtb
    struct.pack_into("<I", header, 8, len(payload))
    header[576:608] = legacy_id(payload, ramdisk)

    image = bytes(header) + payload.ljust(align(len(payload), page), b"\0")
    image += boot[ramdisk_start:]
    Path(out_path).write_bytes(image)

    print(f"baseline      : {baseline} ({len(boot)} bytes)")
    print(f"vmlinuz       : {len(vmlinuz)} bytes sha256={sha256(vmlinuz)}")
    print(f"initramfs     : {len(ramdisk)} bytes sha256={sha256(ramdisk)}")
    print(f"old dtb       : {len(old_dtb)} bytes sha256={sha256(old_dtb)}")
    print(f"new dtb       : {len(new_dtb)} bytes sha256={sha256(new_dtb)}")
    print(f"new kernel len: {len(payload)} bytes")
    print(f"output        : {out_path} ({len(image)} bytes)")
    print(f"output sha256 : {sha256(image)}")
    print(f"cmdline kept  : {image[64:576] == boot[64:576]}")


if __name__ == "__main__":
    main()
