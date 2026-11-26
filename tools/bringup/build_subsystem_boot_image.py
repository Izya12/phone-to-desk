#!/usr/bin/env python3
"""Assemble a GM1901 candidate boot image: installed baseline + new kernel/DTB.

Accepted baselines: the DP-2p image (SHA-256 45055780…) and the validated\nM2 SXMO image (SHA-256 fe0896ec…); their header, cmdline and initramfs are\npreserved and only the kernel payload is replaced.
Its legacy Android header (v0, page 4096, no second stage), cmdline and
initramfs are preserved; only the kernel payload is replaced by
`Image.gz + new DTB` (the layout the Qualcomm ABL hands to the kernel).

USB/ABL layout (mkbootimg v0): every blob is page aligned and the header sizes
are the unpadded file sizes:
    [ 1 page header ][ kernel + DTB ][ pad to page ][ ramdisk ][ pad to page ]

This tool never writes the device and never changes slot state. The resulting
image is a CANDIDATE: flashing or `fastboot boot` requires a separately
authorized hardware session.

Usage:
    build_subsystem_boot_image.py BASELINE_IMG IMAGE.gz DTB OUT_IMG
"""

import hashlib
import struct
import sys
from pathlib import Path

PAGE = 4096
BASELINE_SHAS = {
    "45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2",  # DP-2p
    "fe0896ecb7be3067122f448b9a47d30584816fa8b4685f5d6d297d482bdd9244",  # M2 SXMO
}
FDT_MAGIC = b"\xd0\x0d\xfe\xed"


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def pad(data: bytes, page: int = PAGE) -> bytes:
    rem = len(data) % page
    return data if rem == 0 else data + b"\x00" * (page - rem)


def find_trailing_dtb(payload: bytes):
    """Return (prefix_len, dtb) for an FDT blob ending exactly at payload end."""
    pos = 0
    while True:
        idx = payload.find(FDT_MAGIC, pos)
        if idx < 0:
            raise SystemExit("no FDT blob found in baseline kernel payload")
        total = struct.unpack_from(">I", payload, idx + 4)[0]
        if total >= 8 and idx + total == len(payload):
            return idx, payload[idx:]
        pos = idx + 4


def main(baseline: str, kernel_path: str, dtb_path: str, out_path: str) -> int:
    base = Path(baseline).read_bytes()
    base_hash = sha(base)
    if base_hash not in BASELINE_SHAS:
        raise SystemExit("baseline image SHA-256 mismatch: %s" % base_hash)
    if base[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")

    (ksize, kaddr, rsize, raddr, ssize, saddr, tags, page, version) = \
        struct.unpack_from("<9I", base, 8)
    if version != 0 or page != PAGE or ssize != 0:
        raise SystemExit("unexpected boot header (need legacy v0/page4096/no second)")
    if (page + ((ksize + page - 1) // page) * page) > len(base):
        raise SystemExit("baseline kernel area out of range")

    old_kernel_area = page + ((ksize + page - 1) // page) * page
    kernel_payload = base[page:page + ksize]
    prefix_len, old_dtb = find_trailing_dtb(kernel_payload)
    ramdisk = base[old_kernel_area:old_kernel_area + rsize]
    if len(ramdisk) != rsize:
        raise SystemExit("baseline ramdisk truncated")
    if kernel_payload[:2] != b"\x1f\x8b":
        raise SystemExit("baseline kernel prefix is not gzip")
    if ramdisk[:4] != b"\x28\xb5\x2f\xfd" and ramdisk[:2] != b"\x1f\x8b":
        raise SystemExit("baseline ramdisk is neither zstd nor gzip")

    new_kernel = Path(kernel_path).read_bytes()
    new_dtb = Path(dtb_path).read_bytes()
    if new_kernel[:2] != b"\x1f\x8b":
        raise SystemExit("new kernel is not gzip (Image.gz)")
    if not new_dtb.startswith(FDT_MAGIC):
        raise SystemExit("new DTB has no FDT magic")
    if struct.unpack_from(">I", new_dtb, 4)[0] != len(new_dtb):
        raise SystemExit("new DTB totalsize != file size")

    payload = new_kernel + new_dtb
    header = bytearray(base[:PAGE])
    struct.pack_into("<I", header, 8, len(payload))
    out = bytes(header) + pad(payload) + pad(ramdisk)

    out_path = Path(out_path)
    out_path.write_bytes(out)

    print("baseline    %s (%d bytes, %s)" % (Path(baseline).name, len(base), base_hash[:16]))
    print("old kernel  %d bytes (gzip %d + dtb %d %s), ramdisk %d bytes"
          % (len(kernel_payload), prefix_len, len(old_dtb), sha(old_dtb)[:16], rsize))
    print("new kernel  %d bytes %s" % (len(new_kernel), sha(new_kernel)[:16]))
    print("new dtb     %d bytes %s" % (len(new_dtb), sha(new_dtb)[:16]))
    print("layout      header %d + kernel-aligned %d + ramdisk %d + pad %d = %d"
          % (PAGE, len(pad(payload)), len(ramdisk), len(pad(ramdisk)), len(out)))
    print("output      %s" % out_path)
    print("output sha256 %s" % sha(out))
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    sys.exit(main(*sys.argv[1:]))
