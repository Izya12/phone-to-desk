#!/usr/bin/env python3
"""Pack an Android boot image (header v0) for the OnePlus 7 / GM1901.

Layout matches `postmarketos-installkernel` with deviceinfo_append_dtb="true":
the device tree blob is appended to the kernel bytes (kernel_size covers
`Image.gz` + DTB), header v0, 4096-byte pages, no separate dtb section.

Usage:
  python mk_android_bootimg.py --kernel Image.gz --dtb sm8150-oneplus-guacamoleb.dtb \
      --ramdisk initramfs.gz --cmdline "console=tty0 ..." --out boot.img [--name diag]

Offsets default to the GM1901 deviceinfo values.
"""
import argparse
import hashlib
import struct

PAGE = 4096


def pad(data, page=PAGE):
    n = (len(data) + page - 1) // page * page
    return data + b"\x00" * (n - len(data))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kernel", required=True)
    ap.add_argument("--dtb", required=True)
    ap.add_argument("--ramdisk", required=True)
    ap.add_argument("--cmdline", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--name", default="gm1901-diag")
    ap.add_argument("--page-size", type=int, default=PAGE)
    ap.add_argument("--kernel-addr", type=lambda x: int(x, 0), default=0x00008000)
    ap.add_argument("--ramdisk-addr", type=lambda x: int(x, 0), default=0x01000000)
    ap.add_argument("--second-addr", type=lambda x: int(x, 0), default=0x00F00000)
    ap.add_argument("--tags-addr", type=lambda x: int(x, 0), default=0x00000100)
    a = ap.parse_args()

    kernel = open(a.kernel, "rb").read()
    dtb = open(a.dtb, "rb").read()
    ramdisk = open(a.ramdisk, "rb").read()
    kernel_blob = kernel + dtb  # append_dtb layout

    cmdline = a.cmdline.encode()
    if len(cmdline) > 512:
        raise SystemExit("cmdline too long for header v0")
    name = a.name.encode()[:15]
    second = b""

    # legacy mkbootimg id: sha1(kernel+ramdisk+second).hexdigest()[:32]
    ident = hashlib.sha1(kernel_blob + ramdisk + second).hexdigest().encode()[:32]

    header = bytearray()
    header += b"ANDROID!"                                     # magic
    header += struct.pack("<I", len(kernel_blob))             # kernel_size
    header += struct.pack("<I", a.kernel_addr)                # kernel_addr
    header += struct.pack("<I", len(ramdisk))                 # ramdisk_size
    header += struct.pack("<I", a.ramdisk_addr)               # ramdisk_addr
    header += struct.pack("<I", len(second))                  # second_size
    header += struct.pack("<I", a.second_addr)                # second_addr
    header += struct.pack("<I", a.tags_addr)                  # tags_addr
    header += struct.pack("<I", a.page_size)                  # page_size
    header += struct.pack("<I", 0)                            # header_version
    header += struct.pack("<I", 0)                            # os_version
    header += name.ljust(16, b"\x00")                         # name
    header += cmdline.ljust(512, b"\x00")                     # cmdline
    header += ident.ljust(32, b"\x00")                        # id
    header += b"\x00" * 1024                                  # extra_cmdline
    assert len(header) == 1632, len(header)

    image = pad(bytes(header), a.page_size)
    image += pad(kernel_blob, a.page_size)
    image += pad(ramdisk, a.page_size)
    if second:
        image += pad(second, a.page_size)

    with open(a.out, "wb") as f:
        f.write(image)
    print(f"wrote {a.out}: {len(image)} bytes")
    print(f"  kernel_blob={len(kernel_blob)} (kernel {len(kernel)} + dtb {len(dtb)})")
    print(f"  ramdisk={len(ramdisk)}  page={a.page_size}  cmdline={len(cmdline)}B")
    print(f"  sha256={hashlib.sha256(image).hexdigest()}")


if __name__ == "__main__":
    main()
