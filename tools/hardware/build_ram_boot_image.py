#!/usr/bin/env python3
"""Build a GM1901 legacy (v0) RAM boot image from a kernel, a DTB and an
optional firmware payload inside the initramfs.

The baseline is the verified Stage A image: its header, cmdline and initramfs
are preserved. Only the kernel payload (Image.gz + DTB) is replaced, and when a
firmware directory is supplied a second cpio archive is appended to the
initramfs so a built-in driver can load firmware before userspace exists.

The distribution initramfs stores files under /usr and makes /lib a symlink to
usr/lib, so firmware is added at usr/lib/firmware/... and any path that already
exists in the archive aborts the build instead of shadowing it.

Usage:
    build_ram_boot_image.py --kernel Image.gz --dtb FILE.dtb --out IMAGE
                            [--firmware-dir DIR] [--base IMAGE]
"""

from __future__ import annotations

import argparse
import hashlib
import struct
import subprocess
from pathlib import Path

PAGE = 4096
BASELINE = Path("artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img")
BASELINE_SHA = "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0"
ZSTD = "/usr/bin/zstd"
S_IFMT = 0o170000
S_IFDIR = 0o040000
S_IFREG = 0o100000
TYPES = {
    0o040000: "dir",
    0o100000: "file",
    0o120000: "symlink",
    0o020000: "chr",
    0o060000: "blk",
    0o010000: "fifo",
    0o140000: "sock",
}


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def zstd_decompress(blob: bytes) -> bytes:
    return subprocess.run([ZSTD, "-d", "-c", "-q"], input=blob,
                          stdout=subprocess.PIPE, check=True).stdout


def zstd_compress(blob: bytes, level: str = "-19") -> bytes:
    return subprocess.run([ZSTD, level, "-c", "-q", "--no-content-size"], input=blob,
                          stdout=subprocess.PIPE, check=True).stdout


def cpio_names(cpio: bytes) -> dict[str, str]:
    names: dict[str, str] = {}
    off = 0
    while off + 110 <= len(cpio):
        if cpio[off:off + 6] != b"070701":
            while off < len(cpio) and cpio[off] == 0:
                off += 1
            if off + 110 > len(cpio) or cpio[off:off + 6] != b"070701":
                break
        fields = [int(cpio[off + 6 + i * 8: off + 6 + (i + 1) * 8], 16) for i in range(13)]
        mode, filesize, namesize = fields[1], fields[6], fields[11]
        name = cpio[off + 110: off + 110 + namesize - 1].decode("utf-8", "replace")
        data_off = off + 110 + namesize
        data_off += (-data_off) % 4
        if name == "TRAILER!!!":
            break
        names[name] = TYPES.get(mode & S_IFMT, oct(mode & S_IFMT))
        off = data_off + filesize
        off += (-off) % 4
    return names


def newc_entry(name: str, data: bytes = b"", mode: int = S_IFREG | 0o644,
               ino: int = 1) -> bytes:
    raw_name = name.encode() + b"\0"
    nlink = 2 if mode & 0o170000 == S_IFDIR else 1
    fields = [
        ino & 0xFFFFFFFF, mode, 0, 0, nlink, 0, len(data), 0, 0, 0, 0,
        len(raw_name), 0,
    ]
    out = b"070701" + b"".join(b"%08x" % v for v in fields) + raw_name
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(data) % 4)
    return out


def build_firmware_archive(fw_dir: Path, stage_a: dict[str, str]):
    """Return (archive bytes, manifest) for fw_dir laid out as qcom/... etc."""
    files = sorted(p for p in fw_dir.rglob("*") if p.is_file() and p.name != "SHA256SUMS")
    if not files:
        raise SystemExit(f"no firmware files under {fw_dir}")

    dests: list[tuple[str, Path]] = []
    needed_dirs: list[str] = []
    for path in files:
        rel = path.relative_to(fw_dir).as_posix()
        dest = f"usr/lib/firmware/{rel}"
        if dest in stage_a:
            raise SystemExit(f"refusing to shadow existing initramfs file: {dest}")
        parent = dest.rpartition("/")[0]
        parts = parent.split("/")
        for i in range(1, len(parts) + 1):
            candidate = "/".join(parts[:i])
            if candidate in stage_a:
                continue
            if candidate not in needed_dirs:
                needed_dirs.append(candidate)
        dests.append((dest, path))

    if "lib" in stage_a and stage_a["lib"] != "symlink":
        raise SystemExit("unexpected layout: 'lib' is not a symlink")

    archive = bytearray()
    ino = 1
    for directory in needed_dirs:
        archive += newc_entry(directory, mode=S_IFDIR | 0o755, ino=ino)
        ino += 1
    manifest = []
    for dest, path in dests:
        data = path.read_bytes()
        archive += newc_entry(dest, data=data, ino=ino)
        ino += 1
        manifest.append((dest, len(data), sha(data)))
    archive += newc_entry("TRAILER!!!", ino=ino)
    return bytes(archive), manifest


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--kernel", required=True, type=Path)
    parser.add_argument("--dtb", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--base", type=Path, default=BASELINE)
    parser.add_argument("--firmware-dir", type=Path)
    args = parser.parse_args()

    base = args.base.read_bytes()
    if sha(base) != BASELINE_SHA:
        raise SystemExit("baseline image digest mismatch")
    if base[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")
    ksize, _ka, rsize, _ra, ssize, _sa, _tags, page, version = struct.unpack_from("<9I", base, 8)
    if version != 0 or page != PAGE or ssize != 0:
        raise SystemExit("unexpected boot header (need legacy v0/page4096/no second)")

    kernel = args.kernel.read_bytes()
    dtb = args.dtb.read_bytes()
    if kernel[:2] != b"\x1f\x8b":
        raise SystemExit("kernel is not gzip")
    if dtb[:4] != b"\xd0\x0d\xfe\xed" or struct.unpack_from(">I", dtb, 4)[0] != len(dtb):
        raise SystemExit("DTB magic/totalsize invalid")

    ram_off = PAGE + ((ksize + PAGE - 1) // PAGE) * PAGE
    ramdisk = base[ram_off:ram_off + rsize]
    if len(ramdisk) != rsize:
        raise SystemExit("baseline ramdisk truncated")

    manifest = []
    new_ramdisk = ramdisk
    if args.firmware_dir:
        stage_a_cpio = zstd_decompress(ramdisk)
        if stage_a_cpio[:6] != b"070701":
            raise SystemExit("baseline initramfs is not a newc cpio archive")
        fw_cpio, manifest = build_firmware_archive(args.firmware_dir,
                                                   cpio_names(stage_a_cpio))
        fw_names = cpio_names(fw_cpio)
        shadow = [n for n in fw_names if n == "lib" or n.startswith("lib/")]
        if shadow:
            raise SystemExit(f"firmware archive must not touch /lib: {shadow[:3]}")
        new_ramdisk = zstd_compress(stage_a_cpio + fw_cpio)

    payload = kernel + dtb
    header = bytearray(base[:PAGE])
    struct.pack_into("<I", header, 8, len(payload))
    struct.pack_into("<I", header, 16, len(new_ramdisk))
    legacy = hashlib.sha1(
        payload + struct.pack("<I", len(payload)) +
        new_ramdisk + struct.pack("<I", len(new_ramdisk)) +
        struct.pack("<I", 0)
    ).digest().ljust(32, b"\0")
    header[576:608] = legacy

    image = bytes(header) + payload.ljust((len(payload) + PAGE - 1) // PAGE * PAGE, b"\0")
    image += new_ramdisk.ljust((len(new_ramdisk) + PAGE - 1) // PAGE * PAGE, b"\0")
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_bytes(image)

    # read-back verification
    check = args.out.read_bytes()
    ks, _, rs, _, ss, _, _, pg, ver = struct.unpack_from("<9I", check, 8)
    if (ver, pg, ss) != (0, PAGE, 0):
        raise SystemExit("rebuilt header invalid")
    payload2 = check[PAGE:PAGE + ks]
    if payload2 != payload:
        raise SystemExit("kernel payload read-back mismatch")
    r2_off = PAGE + ((ks + PAGE - 1) // PAGE) * PAGE
    ram2 = check[r2_off:r2_off + rs]
    if sha(ram2) != sha(new_ramdisk):
        raise SystemExit("ramdisk read-back mismatch")
    if check[576:608] != hashlib.sha1(
            payload2 + struct.pack("<I", len(payload2)) +
            ram2 + struct.pack("<I", len(ram2)) + struct.pack("<I", 0)
    ).digest().ljust(32, b"\0"):
        raise SystemExit("legacy id read-back mismatch")
    if args.firmware_dir and not zstd_decompress(ram2).startswith(zstd_decompress(ramdisk)):
        raise SystemExit("baseline initramfs prefix lost")

    print(f"baseline  {sha(base)} ({len(base)} bytes)")
    print(f"kernel    {len(kernel)} bytes sha256={sha(kernel)}")
    print(f"dtb       {len(dtb)} bytes sha256={sha(dtb)}")
    print(f"ramdisk   {len(ramdisk)} -> {len(new_ramdisk)} bytes")
    for dest, size, digest in manifest:
        print(f"  fw {dest:<48} {size:>7} bytes  {digest}")
    print(f"image     {sha(image)} ({len(image)} bytes)")
    print("ALL RAM IMAGE CHECKS PASS")


if __name__ == "__main__":
    main()
