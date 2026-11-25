#!/usr/bin/env python3
"""Build a RAM-only GM1901 GPU candidate whose initramfs carries the firmware.

Baseline is the verified M2-based GPU candidate
(`build/hardware-gm1901/boot-m2-gpu.img`: pinned M2 kernel + GPU DTB + Stage A
initramfs, zstd-compressed cpio).

The built-in `msm` driver probes before userspace starts, so `request_firmware`
can only be satisfied from the initramfs. `Documentation/driver-api/early-userspace/
buffer-format.rst` states that a `TRAILER!!!` marker resets the parser state
"which permits archives which are generated independently to be concatenated",
and `lib/decompress_unzstd.c` stops at each zstd frame boundary, so this tool
appends a second, independently compressed newc archive that holds only the
Adreno firmware.

The installed rootfs is never written: the firmware reaches the GPU driver from
the initramfs, keeping this a pure RAM experiment.

Usage:
    build_gpu_initramfs_image.py OUTFILE
"""

from __future__ import annotations

import hashlib
import struct
import subprocess
import sys
from pathlib import Path

PAGE = 4096
BASE = Path("build/hardware-gm1901/boot-m2-gpu.img")
BASE_SHA = "cdcd87e6e78cc0d80daa39e0979f05f6e510a7fa1ac34219c9f33b8e43339c00"
KERNEL_SHA = "1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb"
DTB_SHA = "9ae8cd5bded7512372b25c2b5dcf656db50e07ff4871df71c33606800609371c"
FW_ROOT = Path("build/hardware-gm1901/firmware")
ZSTD = "/usr/bin/zstd"

# Destination path inside the initramfs -> file on the extraction manifest.
# The adreno driver prefixes SQE/GMU names with "qcom/" and uses the DTB
# zap-shader firmware-name verbatim for the signed ZAP.
#
# IMPORTANT: the distribution initramfs stores everything under /usr and makes
# /lib a SYMLINK to usr/lib. Files must therefore be added at their real
# usr/lib/firmware/... path; emitting a "lib" directory entry replaces the
# symlink, which breaks the dynamic loader inside the initramfs and prevents
# userspace (and therefore USB) from ever starting.
FIRMWARE = {
    "usr/lib/firmware/qcom/a630_sqe.fw": "qcom/a630_sqe.fw",
    "usr/lib/firmware/qcom/a640_gmu.bin": "qcom/a640_gmu.bin",
    "usr/lib/firmware/qcom/sm8150/oneplus7/a640_zap.mdt": "qcom/sm8150/oneplus7/a640_zap.mdt",
    "usr/lib/firmware/qcom/sm8150/oneplus7/a640_zap.b00": "qcom/sm8150/oneplus7/a640_zap.b00",
    "usr/lib/firmware/qcom/sm8150/oneplus7/a640_zap.b01": "qcom/sm8150/oneplus7/a640_zap.b01",
    "usr/lib/firmware/qcom/sm8150/oneplus7/a640_zap.b02": "qcom/sm8150/oneplus7/a640_zap.b02",
}

# Directories that may be created; each one must be ABSENT from the
# distribution archive, otherwise the archive would shadow an existing path.
DIRECTORIES = [
    "usr/lib/firmware/qcom",
    "usr/lib/firmware/qcom/sm8150",
    "usr/lib/firmware/qcom/sm8150/oneplus7",
]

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
    return subprocess.run(
        [ZSTD, "-d", "-c", "-q"], input=blob, stdout=subprocess.PIPE, check=True
    ).stdout


def zstd_compress(blob: bytes, level: str = "-19") -> bytes:
    return subprocess.run(
        [ZSTD, level, "-c", "-q", "--no-content-size"],
        input=blob,
        stdout=subprocess.PIPE,
        check=True,
    ).stdout


def newc_entry(name: str, data: bytes = b"", mode: int = S_IFREG | 0o644,
               ino: int = 1) -> bytes:
    """One newc (070701) cpio entry, name/data padded to 4 bytes."""
    raw_name = name.encode() + b"\0"
    nlink = 2 if mode & 0o170000 == S_IFDIR else 1
    fields = [
        ino & 0xFFFFFFFF,          # c_ino
        mode,                      # c_mode
        0,                         # c_uid
        0,                         # c_gid
        nlink,                     # c_nlink
        0,                         # c_mtime
        len(data),                 # c_filesize
        0,                         # c_devmajor
        0,                         # c_devminor
        0,                         # c_rdevmajor
        0,                         # c_rdevminor
        len(raw_name),             # c_namesize
        0,                         # c_check
    ]
    header = b"070701" + b"".join(b"%08x" % value for value in fields)
    out = header + raw_name
    out += b"\0" * (-len(out) % 4)
    out += data
    out += b"\0" * (-len(data) % 4)
    return out


def cpio_names(cpio: bytes) -> dict[str, str]:
    """Map every entry name in a newc archive to its kind (dir/file/symlink/...)."""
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


def build_firmware_archive(stage_a: dict[str, str]) -> tuple[bytes, list[tuple[str, int, str]]]:
    if stage_a.get("usr/lib/firmware") != "dir":
        raise SystemExit("distribution initramfs has no usr/lib/firmware directory")
    for directory in DIRECTORIES:
        if directory in stage_a:
            raise SystemExit(f"refusing to shadow existing initramfs path: {directory}")
    for dest in FIRMWARE:
        if dest in stage_a:
            raise SystemExit(f"refusing to shadow existing initramfs file: {dest}")
    if "lib" in stage_a and stage_a["lib"] != "symlink":
        raise SystemExit("unexpected layout: 'lib' is not a symlink in the distribution initramfs")

    archive = bytearray()
    ino = 1
    for directory in DIRECTORIES:
        archive += newc_entry(directory, mode=S_IFDIR | 0o755, ino=ino)
        ino += 1
    manifest: list[tuple[str, int, str]] = []
    for dest, source in FIRMWARE.items():
        path = FW_ROOT / source
        if not path.is_file():
            raise SystemExit(f"missing firmware file: {path}")
        data = path.read_bytes()
        archive += newc_entry(dest, data=data, ino=ino)
        ino += 1
        manifest.append((dest, len(data), sha(data)))
    archive += newc_entry("TRAILER!!!", ino=ino)
    return bytes(archive), manifest


def split_kernel_payload(payload: bytes) -> tuple[bytes, bytes]:
    magic = b"\xd0\x0d\xfe\xed"
    start = max(0, len(payload) - 524288)
    pos = start
    while True:
        idx = payload.find(magic, pos)
        if idx < 0:
            raise SystemExit("no appended DTB in the baseline kernel payload")
        totalsize = struct.unpack_from(">I", payload, idx + 4)[0]
        if idx + totalsize == len(payload):
            return payload[:idx], payload[idx:]
        pos = idx + 4


def main(out_path: Path) -> None:
    base = BASE.read_bytes()
    if sha(base) != BASE_SHA:
        raise SystemExit("baseline GPU image digest mismatch")
    if base[:8] != b"ANDROID!":
        raise SystemExit("not an Android boot image")

    ksize, _kaddr, rsize, _raddr, ssize, _saddr, _tags, page, version = struct.unpack_from(
        "<9I", base, 8
    )
    if version != 0 or page != PAGE or ssize != 0:
        raise SystemExit("unexpected boot header (need legacy v0/page4096/no second)")

    payload = base[PAGE:PAGE + ksize]
    kernel, dtb = split_kernel_payload(payload)
    if sha(kernel) != KERNEL_SHA:
        raise SystemExit("baseline kernel digest mismatch")
    if sha(dtb) != DTB_SHA:
        raise SystemExit("baseline GPU DTB digest mismatch")

    ram_off = PAGE + ((ksize + PAGE - 1) // PAGE) * PAGE
    ramdisk = base[ram_off:ram_off + rsize]
    if len(ramdisk) != rsize:
        raise SystemExit("baseline ramdisk truncated")

    stage_a_cpio = zstd_decompress(ramdisk)
    if stage_a_cpio[:6] != b"070701":
        raise SystemExit("baseline initramfs is not a newc cpio archive")

    firmware_cpio, manifest = build_firmware_archive(cpio_names(stage_a_cpio))
    new_cpio = stage_a_cpio + firmware_cpio
    new_ramdisk = zstd_compress(new_cpio)

    header = bytearray(base[:PAGE])
    struct.pack_into("<I", header, 16, len(new_ramdisk))
    legacy = hashlib.sha1(
        payload + struct.pack("<I", len(payload)) +
        new_ramdisk + struct.pack("<I", len(new_ramdisk)) +
        struct.pack("<I", 0)
    ).digest().ljust(32, b"\0")
    header[576:608] = legacy

    image = bytes(header) + payload.ljust((len(payload) + PAGE - 1) // PAGE * PAGE, b"\0")
    image += new_ramdisk.ljust((len(new_ramdisk) + PAGE - 1) // PAGE * PAGE, b"\0")
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_bytes(image)

    # --- independent read-back verification ---
    check = out_path.read_bytes()
    ks, _, rs, _, ss, _, _, pg, ver = struct.unpack_from("<9I", check, 8)
    if (ver, pg, ss) != (0, PAGE, 0):
        raise SystemExit("rebuilt header is not legacy v0/page4096/no second")
    payload2 = check[PAGE:PAGE + ks]
    if payload2 != payload:
        raise SystemExit("kernel payload changed")
    ram2_off = PAGE + ((ks + PAGE - 1) // PAGE) * PAGE
    ram2 = check[ram2_off:ram2_off + rs]
    if sha(ram2) != sha(new_ramdisk):
        raise SystemExit("ramdisk read-back mismatch")
    expect_legacy = hashlib.sha1(
        payload2 + struct.pack("<I", len(payload2)) +
        ram2 + struct.pack("<I", len(ram2)) + struct.pack("<I", 0)
    ).digest().ljust(32, b"\0")
    if check[576:608] != expect_legacy:
        raise SystemExit("legacy id read-back mismatch")
    if zstd_decompress(ram2) != new_cpio:
        raise SystemExit("initramfs read-back mismatch")
    if not zstd_decompress(ram2).startswith(stage_a_cpio):
        raise SystemExit("Stage A initramfs prefix lost")
    fw_names = cpio_names(firmware_cpio)
    if "lib" in fw_names:
        raise SystemExit("firmware archive must never emit a top-level /lib entry")
    for dest in FIRMWARE:
        if fw_names.get(dest) != "file":
            raise SystemExit(f"firmware path missing from the appended archive: {dest}")

    print(f"baseline image : {sha(base)} ({len(base)} bytes)")
    print(f"kernel         : {len(kernel)} bytes sha256={sha(kernel)} (unchanged)")
    print(f"dtb            : {len(dtb)} bytes sha256={sha(dtb)} (GPU candidate, unchanged)")
    print(f"stage A cpio   : {len(stage_a_cpio)} bytes sha256={sha(stage_a_cpio)}")
    print(f"firmware cpio  : {len(firmware_cpio)} bytes sha256={sha(firmware_cpio)}")
    print(f"new cpio       : {len(new_cpio)} bytes")
    print(f"ramdisk        : {len(ramdisk)} -> {len(new_ramdisk)} bytes (zstd -19)")
    print(f"rootfs writes  : none (firmware supplied from initramfs)")
    for dest, size, digest in manifest:
        print(f"  fw {dest:<48} {size:>7} bytes  {digest}")
    print(f"output image   : {sha(image)} ({len(image)} bytes)")
    print("ALL INITRAMFS IMAGE CHECKS PASS")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("usage: build_gpu_initramfs_image.py OUTFILE")
    main(Path(sys.argv[1]))
