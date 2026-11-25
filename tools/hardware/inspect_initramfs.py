#!/usr/bin/env python3
"""Inspect the initramfs inside a GM1901 legacy boot image.

Decompresses the whole ramdisk (zstd handles concatenated frames), then walks
every cpio archive in order and prints each entry. A conflict probe shows
whether paths used by a hand-built firmware archive already exist in the
distribution initramfs, which is what a bad directory entry would collide with.

Usage:
    inspect_initramfs.py IMAGE [--grep SUBSTRING] [--limit N] [--probe]
"""

from __future__ import annotations

import struct
import subprocess
import sys
from pathlib import Path

PAGE = 4096
ZSTD = "/usr/bin/zstd"
S_IFMT = 0o170000
TYPES = {
    0o040000: "dir",
    0o100000: "file",
    0o120000: "symlink",
    0o020000: "chr",
    0o060000: "blk",
    0o010000: "fifo",
    0o140000: "sock",
}


def zstd_decompress(blob: bytes) -> bytes:
    return subprocess.run(
        [ZSTD, "-d", "-c", "-q"], input=blob, stdout=subprocess.PIPE, check=True
    ).stdout


def walk(cpio: bytes):
    """Yield (archive_index, name, kind, mode, size) across concatenated archives."""
    off = 0
    archive = 0
    while off + 110 <= len(cpio):
        if cpio[off:off + 6] != b"070701":
            # skip NUL padding between archives
            while off < len(cpio) and cpio[off] == 0:
                off += 1
            if off + 110 > len(cpio) or cpio[off:off + 6] != b"070701":
                if off < len(cpio):
                    print(f"  !! unparsed tail at {off}: {cpio[off:off+16]!r}")
                return
        fields = [int(cpio[off + 6 + i * 8: off + 6 + (i + 1) * 8], 16) for i in range(13)]
        mode, filesize, namesize = fields[1], fields[6], fields[11]
        name = cpio[off + 110: off + 110 + namesize - 1].decode("utf-8", "replace")
        data_off = off + 110 + namesize
        data_off += (-data_off) % 4
        if name == "TRAILER!!!":
            yield archive, name, "trailer", mode, 0
            off = data_off
            archive += 1
            continue
        yield archive, name, TYPES.get(mode & S_IFMT, oct(mode & S_IFMT)), mode, filesize
        off = data_off + filesize
        off += (-off) % 4


def main() -> None:
    args = sys.argv[1:]
    if not args:
        raise SystemExit(__doc__)
    image = Path(args[0])
    grep = None
    limit = 200
    probe = False
    i = 1
    while i < len(args):
        if args[i] == "--grep" and i + 1 < len(args):
            grep = args[i + 1].lower()
            i += 2
        elif args[i] == "--limit" and i + 1 < len(args):
            limit = int(args[i + 1])
            i += 2
        elif args[i] == "--probe":
            probe = True
            i += 1
        else:
            raise SystemExit(f"bad argument {args[i]}")

    blob = image.read_bytes()
    if blob[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    ksize, _, rsize, _, _, _, _, page, version = struct.unpack_from("<9I", blob, 8)
    if version != 0 or page != PAGE:
        raise SystemExit("unexpected boot header")
    r_off = PAGE + ((ksize + PAGE - 1) // PAGE) * PAGE
    ramdisk = blob[r_off:r_off + rsize]

    cpio = zstd_decompress(ramdisk)
    items = list(walk(cpio))
    archives = max(a for a, *_ in items) + 1 if items else 0
    print(f"image    {image}")
    print(f"ramdisk  {len(ramdisk)} bytes -> {len(cpio)} cpio bytes, {archives} archive(s), {len(items)} entries")

    shown = 0
    for archive, name, kind, mode, size in items:
        if grep is not None and grep not in name.lower():
            continue
        if shown < limit:
            print(f"  [{archive}] {kind:<7} {oct(mode & 0o7777):<7} {size:>9}  {name}")
            shown += 1
        elif shown == limit:
            print("  ... (limit reached)")
            shown += 1

    if probe:
        known = {name: kind for _a, name, kind, _m, _s in items}
        print("\n--- path probe (kind in this image) ---")
        for path in ("lib", "lib/firmware", "lib/firmware/qcom",
                     "lib/firmware/qcom/sm8150", "lib/firmware/qcom/sm8150/oneplus7",
                     "lib/firmware/qcom/a640_gmu.bin"):
            print(f"  {path:<44} {known.get(path, 'ABSENT')}")


if __name__ == "__main__":
    main()
