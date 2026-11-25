#!/usr/bin/env python3
"""Android boot image verifier for the Debian-migration GATE 0 harness.

Reads the boot image produced by the storage plan (default:
build/debian-rootfs/boot-debian-test.img), parses the Android boot header
(v0/v1/v2), isolates the kernel / ramdisk / DTB payloads, and checks them
against the proven M2 references supplied through the environment
(tools/debian-migration/validation/expected.env).

Output protocol (parsed by validate-offline.sh):
    RESULT<TAB>ID<TAB>STATUS<TAB>message      STATUS = PASS|FAIL|NA|REVIEW|WARN
    INFO<TAB>message
Exit code is 0 for a successful *run*; PASS/FAIL is carried in the RESULT rows.
A crash / unreadable image yields a nonzero exit and is reported by the shell.

Usage:
    bootimg_check.py <image> [--extract-ramdisk PATH] [--json PATH]

Environment (set by validate-offline.sh from expected.env):
    EXPECT_BOOT_HEADER_VERSION, EXPECT_KERNEL_SHA256, EXPECT_KERNEL_SIZE,
    EXPECT_DTB_SHA256, EXPECT_DTB_SIZE, EXPECT_RAMDISK_MIN_BYTES,
    EXPECT_RAMDISK_NOT_SHA256, EXPECT_CMDLINE_REQUIRED/FORBIDDEN/REVIEW,
    PMOS_RAMDISK_SHA256, PMOS_RAMDISK_SIZE, BOOT_A_PARTITION_SIZE,
    MAX_DOWNLOAD_SIZE, EXPECT_KERNEL_FILE, EXPECT_DTB_FILE (optional paths)
"""
import hashlib
import json
import os
import struct
import sys

PAGE_DEFAULT = 4096
MAGIC = b"ANDROID!"
FDT_MAGIC = b"\xd0\x0d\xfe\xed"
COMPRESSION_MAGIC = [
    (b"\x1f\x8b", "gzip"),
    (b"\x28\xb5\x2f\xfd", "zstd"),
    (b"\xfd7zXZ\x00", "xz"),
    (b"\x02\x21\x4c\x18", "lz4"),
    (b"\x04\x22\x4d\x18", "lz4-legacy"),
    (b"\x5d\x00\x00", "lzma"),
]

results = []
infos = []


def result(cid, status, msg):
    results.append({"id": cid, "status": status, "message": msg})


def info(msg):
    infos.append(msg)


def sha(b):
    return hashlib.sha256(b).hexdigest()


def env(name, default=""):
    return os.environ.get(name, default) or default


def env_int(name, default=0):
    try:
        return int(env(name, str(default)))
    except ValueError:
        return default


def parse_header(data):
    """Parse an Android boot image header. Returns dict + section list."""
    if len(data) < 8 or data[:8] != MAGIC:
        raise ValueError("not an Android boot image (magic != ANDROID!)")
    hv = struct.unpack_from("<I", data, 40)[0]
    ps = struct.unpack_from("<I", data, 36)[0]
    if ps not in (2048, 4096, 8192, 16384):
        raise ValueError("implausible page_size %r" % ps)
    h = {
        "header_version": hv,
        "page_size": ps,
        "kernel_size": struct.unpack_from("<I", data, 8)[0],
        "kernel_addr": struct.unpack_from("<I", data, 12)[0],
        "ramdisk_size": struct.unpack_from("<I", data, 16)[0],
        "ramdisk_addr": struct.unpack_from("<I", data, 20)[0],
        "second_size": struct.unpack_from("<I", data, 24)[0],
        "second_addr": struct.unpack_from("<I", data, 28)[0],
        "tags_addr": struct.unpack_from("<I", data, 32)[0],
        "os_version": struct.unpack_from("<I", data, 44)[0],
        "name": data[48:64].split(b"\x00")[0].decode("ascii", "replace"),
        "cmdline": data[64:576].split(b"\x00")[0].decode("ascii", "replace"),
        "id": data[576:608],
        "extra_cmdline": data[608:1632].split(b"\x00")[0].decode("ascii", "replace"),
        "recovery_dtbo_size": 0,
        "recovery_dtbo_offset": 0,
        "header_size": 1632,
        "dtb_size": 0,
        "dtb_addr": 0,
    }
    if hv >= 1:
        h["recovery_dtbo_size"] = struct.unpack_from("<I", data, 1632)[0]
        h["recovery_dtbo_offset"] = struct.unpack_from("<Q", data, 1636)[0]
        h["header_size"] = struct.unpack_from("<I", data, 1644)[0] or 1648
    if hv >= 2:
        h["dtb_size"] = struct.unpack_from("<I", data, 1648)[0]
        h["dtb_addr"] = struct.unpack_from("<Q", data, 1652)[0]
        h["header_size"] = struct.unpack_from("<I", data, 1644)[0] or 1660
    if h["header_version"] == 0:
        h["header_size"] = 1632
    # Round the header up to a whole page; all real images start sections there.
    off = ps * ((h["header_size"] + ps - 1) // ps)
    if off == 0:
        off = ps

    secs = {}
    order = ["kernel", "ramdisk", "second", "recovery_dtbo", "dtb"]
    sizes = {
        "kernel": h["kernel_size"],
        "ramdisk": h["ramdisk_size"],
        "second": h["second_size"],
        "recovery_dtbo": h["recovery_dtbo_size"],
        "dtb": h["dtb_size"],
    }
    for name in order:
        size = sizes[name]
        secs[name] = data[off:off + size]
        if len(secs[name]) != size:
            raise ValueError("section %s truncated (want %d, got %d)"
                             % (name, size, len(secs[name])))
        off += ps * ((size + ps - 1) // ps) if size else 0
    h["sections"] = secs
    h["content_end"] = off
    h["pmagic"] = [m for m, name in COMPRESSION_MAGIC if data[off - (off - 0):][:0]]  # unused
    return h


def split_appended_dtb(payload):
    """Split `payload` into (kernel, dtb) if a valid FDT ends the payload."""
    pos = max(0, len(payload) - 2 * 1024 * 1024)
    while True:
        idx = payload.find(FDT_MAGIC, pos)
        if idx < 0:
            return None
        if idx + 8 <= len(payload):
            totalsize = struct.unpack_from(">I", payload, idx + 4)[0]
            if totalsize >= 0x38 and idx + totalsize == len(payload):
                return payload[:idx], payload[idx:]
        pos = idx + 4


def compression_of(blob):
    for magic, name in COMPRESSION_MAGIC:
        if blob.startswith(magic):
            return name
    return None


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith("-"):
        raise SystemExit(__doc__)
    image_path = args[0]
    extract_ramdisk = None
    json_path = None
    i = 1
    while i < len(args):
        if args[i] == "--extract-ramdisk" and i + 1 < len(args):
            extract_ramdisk = args[i + 1]
            i += 2
        elif args[i] == "--json" and i + 1 < len(args):
            json_path = args[i + 1]
            i += 2
        else:
            raise SystemExit("bad argument: %r" % args[i])

    exp_hv = env_int("EXPECT_BOOT_HEADER_VERSION", 2)
    exp_k_sha = env("EXPECT_KERNEL_SHA256").lower()
    exp_k_size = env_int("EXPECT_KERNEL_SIZE")
    exp_d_sha = env("EXPECT_DTB_SHA256").lower()
    exp_d_size = env_int("EXPECT_DTB_SIZE")
    exp_rd_min = env_int("EXPECT_RAMDISK_MIN_BYTES", 1048576)
    rd_not_sha = env("EXPECT_RAMDISK_NOT_SHA256").lower()
    pmos_rd_sha = env("PMOS_RAMDISK_SHA256").lower()
    cmd_required = env("EXPECT_CMDLINE_REQUIRED").split()
    cmd_forbidden = env("EXPECT_CMDLINE_FORBIDDEN").split()
    cmd_review = env("EXPECT_CMDLINE_REVIEW").split()
    boot_a_size = env_int("BOOT_A_PARTITION_SIZE", 100663296)
    max_download = env_int("MAX_DOWNLOAD_SIZE", 805306368)
    exp_k_file = env("EXPECT_KERNEL_FILE")
    exp_d_file = env("EXPECT_DTB_FILE")

    try:
        data = open(image_path, "rb").read()
    except OSError as e:
        result("BOOT-0", "FAIL", "cannot read boot image %s: %s" % (image_path, e))
        emit(json_path, image_path, None)
        return 0

    size = len(data)
    info("boot image: %s (%d bytes, sha256 %s)" % (image_path, size, sha(data)))
    result("BOOT-1", "PASS" if size < boot_a_size else "FAIL",
           "image %d B < boot_a partition %d B%s"
           % (size, boot_a_size,
              "" if size < max_download else " (also exceeds fastboot max-download-size!)"))

    try:
        h = parse_header(data)
    except ValueError as e:
        result("BOOT-2", "FAIL", "header parse failed: %s" % e)
        emit(json_path, image_path, None)
        return 0

    hv = h["header_version"]
    info("header: version=%d page_size=%d header_size=%d os_version=0x%x"
         % (hv, h["page_size"], h["header_size"], h["os_version"]))
    info("header cmdline (%d B): %s" % (len(h["cmdline"]), h["cmdline"]))
    if h["extra_cmdline"]:
        info("header extra_cmdline: %s" % h["extra_cmdline"])

    result("BOOT-2", "PASS" if hv == exp_hv else "FAIL",
           "Android header version %d (expected v%d), page_size %d, magic OK"
           % (hv, exp_hv, h["page_size"]))
    if hv != exp_hv:
        info("NOTE: the M2 reference baseline itself is a legacy v0 image; the "
             "storage-plan contract for boot-debian-test.img is Android v2. "
             "If v0 is intentional, set EXPECT_BOOT_HEADER_VERSION=0 and record why.")

    # ---- kernel + DTB isolation -------------------------------------------
    kernel = h["sections"]["kernel"]
    dtb = h["sections"].get("dtb") or b""
    if hv >= 2 and dtb:
        kpart, dpart = kernel, dtb
        layout = "v2 separate dtb section"
    else:
        split = split_appended_dtb(kernel)
        if split is None:
            kpart, dpart = kernel, dtb
            layout = "no separate dtb section and no appended DTB found"
        else:
            kpart, dpart = split
            layout = "appended DTB at end of kernel payload"
    info("payload layout: %s (kernel-part %d B, dtb-part %d B)"
         % (layout, len(kpart), len(dpart)))

    k_sha, d_sha = sha(kpart), sha(dpart) if dpart else ""
    k_ok = (not exp_k_sha or k_sha == exp_k_sha) and (not exp_k_size or len(kpart) == exp_k_size)
    if exp_k_file and os.path.isfile(exp_k_file):
        k_ok = k_ok and open(exp_k_file, "rb").read() == kpart
    if not exp_k_sha and not exp_k_size:
        result("BOOT-3", "REVIEW", "kernel expected hash/size not configured")
    else:
        result("BOOT-3", "PASS" if k_ok else "FAIL",
               "kernel %d B sha256 %s (expected %d B %s)"
               % (len(kpart), k_sha, exp_k_size or len(kpart), (exp_k_sha or "?")[:16]))
    info("kernel-part sha256 full: %s" % k_sha)

    d_ok = (not exp_d_sha or d_sha == exp_d_sha) and (not exp_d_size or len(dpart) == exp_d_size)
    if exp_d_file and os.path.isfile(exp_d_file):
        d_ok = d_ok and open(exp_d_file, "rb").read() == dpart
    if not dpart:
        result("BOOT-4", "FAIL", "no DTB found in boot image")
    elif not exp_d_sha and not exp_d_size:
        result("BOOT-4", "REVIEW", "DTB expected hash/size not configured")
    else:
        result("BOOT-4", "PASS" if d_ok else "FAIL",
               "DTB %d B sha256 %s (expected %d B %s)"
               % (len(dpart), d_sha, exp_d_size or len(dpart), (exp_d_sha or "?")[:16]))
    info("dtb-part sha256 full: %s" % d_sha)

    # ---- ramdisk -----------------------------------------------------------
    ramdisk = h["sections"]["ramdisk"]
    rd_sha = sha(ramdisk)
    rd_comp = compression_of(ramdisk) if ramdisk else None
    if extract_ramdisk and ramdisk:
        with open(extract_ramdisk, "wb") as f:
            f.write(ramdisk)
        info("ramdisk extracted to %s" % extract_ramdisk)
    if not ramdisk:
        result("BOOT-5", "FAIL", "initramfs/ramdisk section is empty")
    else:
        msgs = []
        ok = True
        if len(ramdisk) < exp_rd_min:
            ok = False
            msgs.append("size %d < min %d" % (len(ramdisk), exp_rd_min))
        if not rd_comp:
            ok = False
            msgs.append("unrecognised compression magic")
        identical_pmos = rd_sha == pmos_rd_sha or (rd_not_sha and rd_sha == rd_not_sha)
        if identical_pmos:
            ok = False
            msgs.append("byte-identical to the old pmOS mkinitfs ramdisk "
                        "(custom initramfs was not built)")
        result("BOOT-5", "PASS" if ok else "FAIL",
               "ramdisk %d B sha256 %s, format %s%s"
               % (len(ramdisk), rd_sha[:16], rd_comp or "unknown",
                  "" if ok else " -- " + "; ".join(msgs)))
        info("ramdisk sha256 full: %s" % rd_sha)

    # ---- cmdline -----------------------------------------------------------
    cmdline = (h["cmdline"] + " " + h["extra_cmdline"]).strip()
    missing = [t for t in cmd_required if t not in cmdline]
    present_forbidden = [t for t in cmd_forbidden if t in cmdline]
    present_review = [t for t in cmd_review if t in cmdline]
    if not cmd_required:
        result("BOOT-6", "REVIEW", "no required cmdline tokens configured")
    elif missing or present_forbidden:
        result("BOOT-6", "FAIL",
               "cmdline: missing required %s; forbidden present %s"
               % (missing, present_forbidden))
    else:
        result("BOOT-6", "PASS",
               "cmdline contains all required tokens %s and no forbidden ones"
               % cmd_required)
    if present_review:
        info("cmdline review tokens present (ABL may append these at boot): %s"
             % present_review)

    # ---- legacy id / layout ------------------------------------------------
    if hv == 0:
        legacy = hashlib.sha1(
            h["sections"]["kernel"] + struct.pack("<I", h["kernel_size"]) +
            h["sections"]["ramdisk"] + struct.pack("<I", h["ramdisk_size"]) +
            struct.pack("<I", 0)).digest().ljust(32, b"\x00")
        info("legacy v0 id match: %s (stored %s, computed %s)"
             % (h["id"] == legacy, h["id"].hex()[:16], legacy.hex()[:16]))
    layout_ok = h["content_end"] == size
    result("BOOT-7", "PASS" if layout_ok else "REVIEW",
           "sections end at %d, file size %d%s"
           % (h["content_end"], size,
              "" if layout_ok else " (trailing bytes outside the header sections)"))
    avb = b"AVBf" in data[-4096:]
    result("BOOT-8", "REVIEW" if avb else "PASS",
           "AVB footer %s" % ("PRESENT (unsigned custom image; verify the "
                              "bootloader accepts it)" if avb else "absent (expected for unsigned fastboot boot)"))

    emit(json_path, image_path, {
        "image": image_path,
        "image_sha256": sha(data),
        "size": size,
        "header": {k: (v.hex() if isinstance(v, bytes) else v)
                   for k, v in h.items() if k != "sections"},
        "sections": {k: {"size": len(v), "sha256": sha(v) if v else None}
                     for k, v in h["sections"].items()},
        "kernel_part": {"size": len(kpart), "sha256": k_sha},
        "dtb_part": {"size": len(dpart), "sha256": d_sha},
        "ramdisk": {"size": len(ramdisk), "sha256": rd_sha, "compression": rd_comp},
        "cmdline": cmdline,
        "cmdline_missing": missing,
        "cmdline_forbidden_present": present_forbidden,
        "cmdline_review_present": present_review,
        "layout": layout,
    })
    return 0


def emit(json_path, image_path, report):
    for r in results:
        print("RESULT\t%s\t%s\t%s" % (r["id"], r["status"], r["message"]))
    for line in infos:
        print("INFO\t%s" % line)
    if json_path:
        payload = {
            "image": image_path,
            "checks": results,
            "info": infos,
            "report": report,
        }
        with open(json_path, "w", encoding="utf-8") as f:
            json.dump(payload, f, indent=2, sort_keys=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as e:  # noqa: BLE001 - harness must report, not traceback
        print("RESULT\tBOOT-0\tFAIL\tboot image checker crashed: %r" % (e,))
        print("INFO\tboot image checker crashed: %r" % (e,))
        sys.exit(1)
