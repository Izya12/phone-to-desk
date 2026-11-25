#!/usr/bin/env python3
"""Android boot image reader/builder for the GM1901 Debian migration (Phase B).

Read-only with respect to every input. Two jobs:

  1. `extract` / `info` - parse a REAL boot image (header v0/v1/v2), split it into
     header.json + kernel + ramdisk + dtb (+ second / recovery_dtbo), and, for the
     legacy v0 images used on this device, separate the appended DTB from the
     gzip kernel (postmarketOS boot-deploy appends the board DTB to the kernel
     payload; the M2 image on boot_a is exactly that shape).

  2. `build` - assemble a NEW image from explicit files and an explicit cmdline,
     reusing the header geometry (addresses, page_size, os_version, name) of a
     reference image. Sections are page-padded exactly like mkbootimg and the
     legacy `id` field is recomputed with the AOSP algorithm.

Header v2 layout (mkbootimg, 1660-byte header, page 4096):
  0     magic[8]  "ANDROID!"
  8     kernel_size u32        12  kernel_addr u32
  16    ramdisk_size u32       20  ramdisk_addr u32
  24    second_size u32        28  second_addr u32
  32    tags_addr u32          36  page_size u32
  40    header_version u32     44  os_version u32
  48    name[16]               64  cmdline[512]
  576   id[32]                 608 extra_cmdline[1024]
  1632  recovery_dtbo_size u32 1636 recovery_dtbo_offset u64
  1644  header_size u32        1648 dtb_size u32
  1652  dtb_addr u64

Legacy v0 has the same first 608 bytes but no header_size/dtb fields; the
sections are header page + kernel + ramdisk + second only, and any board DTB is
appended INSIDE the kernel payload.

The `id` field is the AOSP SHA-1 over (payload || LE32(len)) for each payload
present, in file order, depending on header version:
  v0: kernel, ramdisk, second
  v1: + recovery_dtbo
  v2: + dtb
(see tools/check_bootimg_id.py for the derivation from mkbootimg.py.)

Usage:
  python tools/debian-migration/storage/bootimg_v2.py info IMAGE
  python tools/debian-migration/storage/bootimg_v2.py extract IMAGE --out DIR
  python tools/debian-migration/storage/bootimg_v2.py build \
      --reference build/m2-dp2p/boot-m2-dp2p.img \
      --kernel-kernel K.gz --kernel-dtb D.dtb \
      --ramdisk R --cmdline "..." --out build/debian-rootfs/boot-debian-test.img
"""
import argparse
import hashlib
import json
import os
import struct
import sys

MAGIC = b"ANDROID!"
FDT_MAGIC = b"\xd0\x0d\xfe\xed"
PAGE = 4096
HEADER_SIZE_V2 = 1660
# Upper bound for how far back from the end of the kernel payload an appended
# DTB may start. 1 MiB covers every guacamoleb DTB seen so far (100 618 B).
APPENDED_DTB_SEARCH_BYTES = 1024 * 1024


def sha(b):
    return hashlib.sha256(b).hexdigest()


def pages(n, ps=PAGE):
    return (n + ps - 1) // ps


def split_appended_dtb(payload):
    """Split `payload` into (kernel, dtb): dtb is a trailing FDT whose header
    totalsize ends exactly at the payload end. Returns (payload, b"") when no
    such FDT exists inside the search window."""
    start = max(0, len(payload) - APPENDED_DTB_SEARCH_BYTES)
    pos = start
    while True:
        idx = payload.find(FDT_MAGIC, pos)
        if idx < 0:
            return payload, b""
        if idx + 8 <= len(payload):
            totalsize = struct.unpack_from(">I", payload, idx + 4)[0]
            if totalsize > 0 and idx + totalsize == len(payload):
                return payload[:idx], payload[idx:]
        pos = idx + 4


def parse(path):
    """Return every header field plus raw section bytes for a v0/v1/v2 image."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != MAGIC:
        raise SystemExit("%s: not an Android boot image (magic %r)" % (path, data[:8]))
    hv = struct.unpack_from("<I", data, 40)[0]
    if hv not in (0, 1, 2):
        raise SystemExit("%s: header_version %d unsupported (only 0/1/2)" % (path, hv))
    ps = struct.unpack_from("<I", data, 36)[0] or PAGE
    if ps != PAGE:
        raise SystemExit("%s: page_size %d unsupported (only 4096 is handled)" % (path, ps))

    f = {
        "path": path,
        "file_size": len(data),
        "kernel_size": struct.unpack_from("<I", data, 8)[0],
        "kernel_addr": struct.unpack_from("<I", data, 12)[0],
        "ramdisk_size": struct.unpack_from("<I", data, 16)[0],
        "ramdisk_addr": struct.unpack_from("<I", data, 20)[0],
        "second_size": struct.unpack_from("<I", data, 24)[0],
        "second_addr": struct.unpack_from("<I", data, 28)[0],
        "tags_addr": struct.unpack_from("<I", data, 32)[0],
        "page_size": ps,
        "header_version": hv,
        "os_version": struct.unpack_from("<I", data, 44)[0],
        "name": data[48:64].split(b"\x00")[0].decode("ascii", "replace"),
        "cmdline": data[64:576].split(b"\x00")[0].decode("ascii", "replace"),
        "id_raw": data[576:608],
        "extra_cmdline": data[608:1632].split(b"\x00")[0].decode("ascii", "replace"),
    }
    if hv >= 1:
        f["recovery_dtbo_size"] = struct.unpack_from("<I", data, 1632)[0]
        f["recovery_dtbo_offset"] = struct.unpack_from("<Q", data, 1636)[0]
        f["header_size"] = struct.unpack_from("<I", data, 1644)[0]
    else:
        f["recovery_dtbo_size"] = 0
        f["recovery_dtbo_offset"] = 0
        f["header_size"] = 0
    if hv >= 2:
        f["dtb_size"] = struct.unpack_from("<I", data, 1648)[0]
        f["dtb_addr"] = struct.unpack_from("<Q", data, 1652)[0]
    else:
        f["dtb_size"] = 0
        f["dtb_addr"] = 0

    hs = f["header_size"]
    off = ps * (max(1, pages(hs, ps)) if hs else 1)
    f["header_bytes_in_file"] = off

    secs = {}
    layout = []
    for name, size in (
        ("kernel", f["kernel_size"]),
        ("ramdisk", f["ramdisk_size"]),
        ("second", f["second_size"]),
        ("recovery_dtbo", f["recovery_dtbo_size"]),
        ("dtb", f["dtb_size"]),
    ):
        if size and off + size > len(data):
            raise SystemExit("%s: section %s at %d size %d runs past EOF (%d)"
                             % (path, name, off, size, len(data)))
        secs[name] = data[off:off + size] if size else b""
        pad = ps * pages(size, ps) if size else 0
        layout.append({"name": name, "offset": off, "size": size, "padded": pad,
                       "sha256": sha(secs[name]) if size else None})
        off += pad
    f["sections"] = secs
    f["layout"] = layout
    f["content_end"] = off

    # Legacy v0: the board DTB is appended to the kernel payload.
    if hv == 0:
        k, d = split_appended_dtb(secs["kernel"])
        f["kernel_payload"] = k
        f["appended_dtb"] = d
        f["appended_dtb_found"] = bool(d)
    else:
        f["kernel_payload"] = secs["kernel"]
        f["appended_dtb"] = b""
        f["appended_dtb_found"] = False
    f["trailing_bytes"] = len(data) - off
    f["avb_footer_present"] = data[-64:-60] == b"AVBf"
    return f


def compute_id(secs, header_version):
    """AOSP mkbootimg `id`: SHA-1 over (payload || LE32(len)) per section."""
    h = hashlib.sha1()

    def upd(payload):
        if payload:
            h.update(payload)
            h.update(struct.pack("<I", len(payload)))
        else:
            h.update(struct.pack("<I", 0))

    order = ["kernel", "ramdisk", "second"]
    if header_version >= 1:
        order.append("recovery_dtbo")
    if header_version >= 2:
        order.append("dtb")
    for name in order:
        upd(secs.get(name, b""))
    return struct.pack("<32s", h.digest())


def pack(f, secs):
    """Serialise header + sections like mkbootimg. `f` supplies header fields."""
    ps = f["page_size"]
    hv = f["header_version"]
    hs = f["header_size"] if hv >= 1 and f.get("header_size") else HEADER_SIZE_V2
    h = bytearray(hs)
    struct.pack_into(">8s", h, 0, MAGIC)
    struct.pack_into("<I", h, 8, len(secs["kernel"]))
    struct.pack_into("<I", h, 12, f["kernel_addr"])
    struct.pack_into("<I", h, 16, len(secs["ramdisk"]))
    struct.pack_into("<I", h, 20, f["ramdisk_addr"])
    struct.pack_into("<I", h, 24, len(secs["second"]))
    struct.pack_into("<I", h, 28, f["second_addr"])
    struct.pack_into("<I", h, 32, f["tags_addr"])
    struct.pack_into("<I", h, 36, ps)
    struct.pack_into("<I", h, 40, hv)
    struct.pack_into("<I", h, 44, f["os_version"])
    h[48:64] = f["name"].encode("ascii")[:16].ljust(16, b"\x00")
    cb = f["cmdline"].encode("utf-8")
    if len(cb) + 1 > 512:
        raise SystemExit("cmdline does not fit the 512-byte header field (%d B)" % len(cb))
    h[64:576] = cb.ljust(512, b"\x00")
    h[576:608] = compute_id(secs, hv)
    h[608:1632] = b"\x00" * 1024
    if hv >= 1:
        struct.pack_into("<I", h, 1632, len(secs["recovery_dtbo"]))
        struct.pack_into("<Q", h, 1636, f["recovery_dtbo_offset"])
        struct.pack_into("<I", h, 1644, hs)
    if hv >= 2:
        struct.pack_into("<I", h, 1648, len(secs["dtb"]))
        struct.pack_into("<Q", h, 1652, f["dtb_addr"])

    def pad(b):
        if not b:
            return b""
        return b + b"\x00" * (pages(len(b), ps) * ps - len(b))

    out = pad(bytes(h)) + pad(secs["kernel"]) + pad(secs["ramdisk"])
    if hv >= 1:
        out += pad(secs["second"]) + pad(secs["recovery_dtbo"])
    if hv >= 2:
        out += pad(secs["dtb"])
    return out


def header_summary(f):
    keys = ("kernel_size", "kernel_addr", "ramdisk_size", "ramdisk_addr",
            "second_size", "second_addr", "tags_addr", "page_size",
            "header_version", "os_version", "name", "cmdline", "extra_cmdline",
            "recovery_dtbo_size", "recovery_dtbo_offset", "header_size",
            "dtb_size", "dtb_addr")
    return {k: f[k] for k in keys}


def cmd_info(a):
    f = parse(a.source)
    info = {
        "file": a.source,
        "size": f["file_size"],
        "file_sha256": sha(open(a.source, "rb").read()),
        "header": header_summary(f),
        "cmdline_bytes": len(f["cmdline"].encode()),
        "id_field_hex": f["id_raw"].hex(),
        "id_field_matches_aosp_sha1": f["id_raw"] == compute_id(f["sections"], f["header_version"]),
        "sections": {n: {"offset": e["offset"], "size": e["size"],
                         "padded": e["padded"], "sha256": e["sha256"]}
                     for n, e in ((e["name"], e) for e in f["layout"])},
        "legacy_v0_appended_dtb": {
            "found": f["appended_dtb_found"],
            "kernel_only_size": len(f["kernel_payload"]),
            "kernel_only_sha256": sha(f["kernel_payload"]),
            "dtb_size": len(f["appended_dtb"]),
            "dtb_sha256": sha(f["appended_dtb"]) if f["appended_dtb"] else None,
        } if f["header_version"] == 0 else None,
        "content_end": f["content_end"],
        "trailing_bytes": f["trailing_bytes"],
        "avb_footer_present": f["avb_footer_present"],
    }
    print(json.dumps(info, indent=2))
    return 0


def cmd_extract(a):
    f = parse(a.source)
    out = a.out or os.path.join("artifacts", "debian-migration", "storage", "bootimg-extract")
    os.makedirs(out, exist_ok=True)
    written = {}

    def dump(name, blob):
        if not blob:
            return
        p = os.path.join(out, name)
        with open(p, "wb") as w:
            w.write(blob)
        written[name] = {"path": p, "size": len(blob), "sha256": sha(blob)}

    dump("kernel", f["kernel_payload"])
    if f["appended_dtb"]:
        dump("dtb", f["appended_dtb"])
    dump("ramdisk", f["sections"]["ramdisk"])
    dump("second", f["sections"]["second"])
    dump("recovery_dtbo", f["sections"]["recovery_dtbo"])
    if f["sections"]["dtb"]:            # v2 separate dtb section
        dump("dtb", f["sections"]["dtb"])

    meta = {
        "source": os.path.abspath(a.source),
        "source_sha256": sha(open(a.source, "rb").read()),
        "source_size": f["file_size"],
        "header": header_summary(f),
        "id_field_hex": f["id_raw"].hex(),
        "id_field_matches_aosp_sha1": f["id_raw"] == compute_id(f["sections"], f["header_version"]),
        "section_layout": f["layout"],
        "content_end": f["content_end"],
        "trailing_bytes": f["trailing_bytes"],
        "avb_footer_present": f["avb_footer_present"],
        "extracted": written,
        "note": ("kernel/ramdisk/dtb are the exact bytes stored in the image. For "
                 "header v0 the board DTB is appended to the kernel payload and is "
                 "split out here; no decompression of the kernel/ramdisk is done."),
    }
    with open(os.path.join(out, "header.json"), "w", encoding="utf-8") as w:
        json.dump(meta, w, indent=2)
    print(json.dumps(meta, indent=2))
    return 0


def cmd_build(a):
    ref = parse(a.reference)
    secs = {"second": b"", "recovery_dtbo": b"", "dtb": b""}
    with open(a.kernel, "rb") as fh:
        kernel = fh.read()
    with open(a.ramdisk, "rb") as fh:
        secs["ramdisk"] = fh.read()
    if a.kernel_dtb:
        with open(a.kernel_dtb, "rb") as fh:
            dtb = fh.read()
        if ref["header_version"] == 0:
            # v0: board DTB rides at the end of the kernel payload.
            secs["kernel"] = kernel + dtb
        else:
            secs["dtb"] = dtb
    else:
        secs["kernel"] = kernel
    if a.second:
        with open(a.second, "rb") as fh:
            secs["second"] = fh.read()
    if a.recovery_dtbo:
        with open(a.recovery_dtbo, "rb") as fh:
            secs["recovery_dtbo"] = fh.read()

    cmdline = a.cmdline if a.cmdline is not None else ref["cmdline"]
    hdr = {
        "kernel_addr": ref["kernel_addr"],
        "ramdisk_addr": ref["ramdisk_addr"],
        "second_addr": ref["second_addr"],
        "tags_addr": ref["tags_addr"],
        "page_size": ref["page_size"],
        "header_version": ref["header_version"],
        "os_version": ref["os_version"],
        "name": ref["name"],
        "cmdline": cmdline,
        "recovery_dtbo_offset": ref["recovery_dtbo_offset"],
        "header_size": ref["header_size"],
        "dtb_addr": ref["dtb_addr"],
    }
    img = pack(hdr, secs)
    os.makedirs(os.path.dirname(os.path.abspath(a.out)), exist_ok=True)
    with open(a.out, "wb") as w:
        w.write(img)

    # Re-parse what was written: the writer must describe its own output.
    chk = parse(a.out)
    problems = []
    if chk["sections"]["kernel"] != secs["kernel"]:
        problems.append("kernel section does not round-trip")
    if chk["sections"]["ramdisk"] != secs["ramdisk"]:
        problems.append("ramdisk section does not round-trip")
    if chk["cmdline"] != cmdline:
        problems.append("cmdline does not round-trip")
    if chk["id_raw"] != compute_id(secs, hdr["header_version"]):
        problems.append("id field is not the AOSP SHA-1 for this header version")
    if chk["content_end"] != len(img):
        problems.append("content_end %d != file size %d" % (chk["content_end"], len(img)))
    if ref["header_version"] == 0:
        if chk["kernel_payload"] != kernel:
            problems.append("v0 split of kernel payload does not return the input kernel")
        if a.kernel_dtb and chk["appended_dtb"] != secs["kernel"][len(kernel):]:
            problems.append("v0 appended DTB does not round-trip")

    res = {
        "out": a.out,
        "out_size": len(img),
        "out_sha256": sha(img),
        "reference": a.reference,
        "reference_sha256": sha(open(a.reference, "rb").read()),
        "header_version": hdr["header_version"],
        "cmdline": cmdline,
        "cmdline_bytes": len(cmdline.encode()),
        "cmdline_fits_512": len(cmdline.encode()) + 1 <= 512,
        "sections": {k: {"size": len(v), "sha256": sha(v)} for k, v in secs.items() if v},
        "kernel_payload": {"size": len(kernel), "sha256": sha(kernel)},
        "appended_dtb": ({"size": len(secs["kernel"]) - len(kernel),
                          "sha256": sha(secs["kernel"][len(kernel):])}
                         if a.kernel_dtb and ref["header_version"] == 0 else None),
        "header": {k: hdr[k] for k in ("kernel_addr", "ramdisk_addr", "second_addr",
                                       "tags_addr", "page_size", "header_version",
                                       "os_version", "header_size", "dtb_addr")},
        "round_trip_ok": not problems,
        "round_trip_problems": problems,
        "avb_footer_present": chk["avb_footer_present"],
    }
    print(json.dumps(res, indent=2))
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(res, w, indent=2)
    if problems:
        print("ROUND TRIP FAILED: %s" % "; ".join(problems), file=sys.stderr)
    return 0 if not problems else 1


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)

    i = sub.add_parser("info", help="print header + section hashes as JSON")
    i.add_argument("source")
    i.set_defaults(func=cmd_info)

    e = sub.add_parser("extract", help="split an image into header.json + sections")
    e.add_argument("source")
    e.add_argument("--out")
    e.set_defaults(func=cmd_extract)

    b = sub.add_parser("build", help="assemble a new image from explicit files")
    b.add_argument("--reference", required=True,
                   help="image whose header geometry is reused (addresses/os_version/name)")
    b.add_argument("--kernel", required=True, help="gzip kernel payload (Image.gz)")
    b.add_argument("--kernel-dtb", default=None,
                   help="board DTB; for v0 references it is appended to the kernel payload")
    b.add_argument("--ramdisk", required=True)
    b.add_argument("--second")
    b.add_argument("--recovery-dtbo")
    b.add_argument("--cmdline", default=None,
                   help="full cmdline; omit to copy the reference cmdline")
    b.add_argument("--out", required=True)
    b.add_argument("--json")
    b.set_defaults(func=cmd_build)

    a = ap.parse_args()
    return a.func(a)


if __name__ == "__main__":
    sys.exit(main() or 0)
