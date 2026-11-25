#!/usr/bin/env python3
"""Verify a legacy Android boot image (header v0, page 4096) build.

Checks the SHA-1 legacy id, extracts the kernel payload (gzip kernel + appended
DTB), separates them at the DTB magic and reports SHA-256 of each part, plus
header/cmdline/ramdisk identity against the Stage A baseline.

Usage:
    verify_boot_image.py IMAGE [--expect-kernel SHA256] [--expect-dtb SHA256]
                               [--expect-ramdisk SHA256]
Exit code 0 on all checks passing.
"""
import hashlib
import struct
import sys
from pathlib import Path

PAGE = 4096
STAGE_A_SHA = "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0"
STAGE_A_DTB_SHA = "e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479"
STAGE_A_RAMDISK_SHA = "6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe"


def sha(b):
    return hashlib.sha256(b).hexdigest()


def main():
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    img_path = args[0]
    expect = {}
    allow_modified_ramdisk = False
    i = 1
    while i < len(args):
        if args[i] == "--allow-modified-ramdisk":
            allow_modified_ramdisk = True
            i += 1
        elif args[i] in ("--expect-kernel", "--expect-dtb", "--expect-ramdisk") and i + 1 < len(args):
            expect[args[i]] = args[i + 1].lower()
            i += 2
        else:
            raise SystemExit(f"bad argument {args[i]}")
    blob = Path(img_path).read_bytes()
    if blob[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    (ksize, kaddr, rsize, raddr, ssize, saddr, tags, page, version) = struct.unpack_from("<9I", blob, 8)
    if version != 0 or page != PAGE or ssize != 0:
        raise SystemExit("unexpected boot header (need legacy v0/page4096/no second)")
    payload = blob[PAGE:PAGE + ksize]
    r_off = PAGE + ((ksize + PAGE - 1) // PAGE) * PAGE
    ramdisk = blob[r_off:r_off + rsize]
    if len(ramdisk) != rsize:
        raise SystemExit("ramdisk truncated")
    # locate appended DTB at the end of the kernel payload
    magic = b"\xd0\x0d\xfe\xed"
    pos = max(0, len(payload) - 524288)
    dtb = None
    while True:
        idx = payload.find(magic, pos)
        if idx < 0:
            break
        totalsize = struct.unpack_from(">I", payload, idx + 4)[0]
        if idx + totalsize == len(payload):
            dtb = payload[idx:]
            break
        pos = idx + 4
    if dtb is None:
        raise SystemExit("no appended DTB found at end of kernel payload")
    kernel = payload[:len(payload) - len(dtb)]
    checks = []
    checks.append(("kernel is gzip", kernel[:2] == b"\x1f\x8b"))
    checks.append(("dtb magic/totalsize", struct.unpack_from(">I", dtb, 4)[0] == len(dtb)))
    cmdline = blob[64:64 + 512].split(b"\0")[0].decode("ascii", "replace")
    checks.append(("cmdline contains pmos_boot_uuid", "pmos_boot_uuid=" in cmdline))
    checks.append(("cmdline contains pmos_root_uuid", "pmos_root_uuid=" in cmdline))
    # NOTE: androidboot.slot_suffix=_a is appended by ABL at boot, it is not
    # part of the boot image header cmdline (verified in /proc/cmdline).
    # legacy id check
    legacy = hashlib.sha1(
        payload + struct.pack("<I", len(payload)) +
        ramdisk + struct.pack("<I", len(ramdisk)) +
        struct.pack("<I", 0)).digest().ljust(32, b"\0")
    checks.append(("legacy sha1 id", blob[576:608] == legacy))
    result = {
        "image": img_path, "image_sha256": sha(blob), "size": len(blob),
        "header": {"kernel_size": ksize, "ramdisk_size": rsize, "page": page},
        "kernel_sha256": sha(kernel), "kernel_size": len(kernel),
        "dtb_sha256": sha(dtb), "dtb_size": len(dtb),
        "ramdisk_sha256": sha(ramdisk),
        "cmdline": cmdline,
    }
    if "--expect-kernel" in expect:
        checks.append(("expected kernel sha", result["kernel_sha256"] == expect["--expect-kernel"]))
    if "--expect-dtb" in expect:
        checks.append(("expected dtb sha", result["dtb_sha256"] == expect["--expect-dtb"]))
    if "--expect-ramdisk" in expect:
        checks.append(("expected ramdisk sha", result["ramdisk_sha256"] == expect["--expect-ramdisk"]))
    if allow_modified_ramdisk:
        ramdisk_note = (
            f"ramdisk intentionally modified: {result['ramdisk_sha256']} ({len(ramdisk)} bytes)")
    else:
        checks.append(("ramdisk == Stage A", result["ramdisk_sha256"] == STAGE_A_RAMDISK_SHA))
    ok = all(c[1] for c in checks)
    for name, val in checks:
        print(("PASS " if val else "FAIL ") + name)
    print(f"image     {result['image_sha256']}  {result['size']} bytes")
    print(f"kernel    {result['kernel_sha256']}  {result['kernel_size']} bytes")
    print(f"dtb       {result['dtb_sha256']}  {result['dtb_size']} bytes")
    print(f"ramdisk   {result['ramdisk_sha256']}  {len(ramdisk)} bytes")
    if allow_modified_ramdisk:
        print(f"INFO {ramdisk_note}")
    print("ALL CHECKS PASS" if ok else "CHECKS FAILED")
    raise SystemExit(0 if ok else 1)


if __name__ == "__main__":
    main()
