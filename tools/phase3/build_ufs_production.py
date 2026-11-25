#!/usr/bin/env python3
"""Build the GM1901 production boot image: installed payload + HS-G3 cap only.

Unlike build_ufs_gear_pair.py this variant does not touch the command line. The
only semantic change against the installed baseline is the addition of
`limit-hs-gear = <3>` on the UFS host node. No debug shell, no trace events, no
log-size override, so the image boots into the installed rootfs by itself.

Usage: build_ufs_production.py BASELINE_BOOT_IMG LIBFDT_SO OUTPUT_DIR
"""

import argparse
import hashlib
import json
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from fdt_overlay_sim import Fdt

BASELINE = "220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9"
BASELINE_DTB = "8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a"
HOST_NODE = "/soc@0/ufshc@1d84000"
GEAR_PROPERTY = "limit-hs-gear"
GEAR_VALUE = struct.pack(">I", 3)

# The instrumented pair appended this; production must not.
FORBIDDEN_TOKENS = (b"pmos.debug-shell", b"trace_event=", b"log_buf_len=",
                    b"trace_buf_size=")


def require(condition, message):
    if not condition:
        raise ValueError(message)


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


def set_gear(blob, library):
    import ctypes
    libfdt = ctypes.CDLL(str(library.resolve()))
    libfdt.fdt_open_into.argtypes = (ctypes.c_void_p, ctypes.c_void_p, ctypes.c_int)
    libfdt.fdt_path_offset.argtypes = (ctypes.c_void_p, ctypes.c_char_p)
    libfdt.fdt_setprop_namelen.argtypes = (
        ctypes.c_void_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int,
        ctypes.c_void_p, ctypes.c_int
    )
    libfdt.fdt_pack.argtypes = (ctypes.c_void_p,)
    dtb = ctypes.create_string_buffer(len(blob) + 512)
    require(libfdt.fdt_open_into(blob, dtb, len(dtb)) == 0, "libfdt open failed")
    node = libfdt.fdt_path_offset(dtb, HOST_NODE.encode())
    require(node >= 0, "UFS host missing")
    name = GEAR_PROPERTY.encode()
    require(libfdt.fdt_setprop_namelen(dtb, node, name, len(name),
                                       GEAR_VALUE, len(GEAR_VALUE)) == 0,
            "libfdt setprop failed")
    require(libfdt.fdt_pack(dtb) == 0, "libfdt pack failed")
    result = dtb.raw[:struct.unpack_from(">I", dtb, 4)[0]]

    original, changed = Fdt(blob), Fdt(result)
    require(original.valid and changed.valid, "invalid compiled device tree")
    before = {(n.path(), prop): original.getprop(n, prop)
              for n in original.iter_nodes() for prop in n.props}
    after = {(n.path(), prop): changed.getprop(n, prop)
             for n in changed.iter_nodes() for prop in n.props}
    require((HOST_NODE, GEAR_PROPERTY) not in before, "baseline already has a gear cap")
    require(after.pop((HOST_NODE, GEAR_PROPERTY)) == GEAR_VALUE and before == after,
            "unexpected DT property changes")
    require([n.path() for n in original.iter_nodes()] ==
            [n.path() for n in changed.iter_nodes()], "DT node order changed")
    require(blob[original.rsvmap_off:struct.unpack_from(">I", blob, 8)[0]] ==
            result[changed.rsvmap_off:struct.unpack_from(">I", result, 8)[0]],
            "DT memory reservation map changed")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("libfdt", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    boot = args.baseline.read_bytes()
    require(sha256(boot) == BASELINE, "unexpected baseline boot image SHA-256")
    kernel_size, _, ramdisk_size, _, second_size, _, _, page, version = (
        struct.unpack_from("<9I", boot, 8)
    )
    require(boot[:8] == b"ANDROID!" and version == 0 and page == 4096 and not second_size,
            "unexpected boot image layout")
    kernel = boot[page:page + kernel_size]
    ramdisk_start = page + align(kernel_size, page)
    ramdisk = boot[ramdisk_start:ramdisk_start + ramdisk_size]
    require(boot[576:608] == legacy_id(kernel, ramdisk), "invalid baseline image ID")
    require(len(boot) == ramdisk_start + align(ramdisk_size, page), "unexpected boot trailer")

    vmlinuz, dtb = kernel[:16998183], kernel[16998183:]
    require(sha256(dtb) == BASELINE_DTB, "unexpected baseline DTB")
    limited = set_gear(dtb, args.libfdt)

    header = bytearray(boot[:page])
    baseline_cmdline = header[64:576].split(b"\0", 1)[0]
    for token in FORBIDDEN_TOKENS:
        require(token not in baseline_cmdline,
                f"baseline cmdline unexpectedly contains {token!r}")

    payload = vmlinuz + limited
    struct.pack_into("<I", header, 8, len(payload))
    header[576:608] = legacy_id(payload, ramdisk)
    image = bytes(header) + payload.ljust(align(len(payload), page), b"\0")
    image += boot[ramdisk_start:]

    # The command line must be byte-identical to the installed baseline.
    require(image[64:576] == boot[64:576], "cmdline drifted from the baseline")

    args.output.mkdir(parents=True, exist_ok=True)
    name = "ufs-production-g3"
    (args.output / f"{name}.img").write_bytes(image)
    (args.output / f"{name}.dtb").write_bytes(limited)
    manifest = {
        "input_boot_sha256": BASELINE,
        "kernel_sha256": sha256(vmlinuz),
        "initramfs_sha256": sha256(ramdisk),
        "header_cmdline": baseline_cmdline.decode(),
        "instrumentation": "none",
        "note": "installed payload with limit-hs-gear = <3> only; cmdline unchanged",
        "images": {name: {"boot_sha256": sha256(image), "bytes": len(image),
                          "dtb_sha256": sha256(limited)}},
    }
    (args.output / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n",
                                               encoding="utf-8")
    print(json.dumps(manifest, indent=2))


if __name__ == "__main__":
    main()
