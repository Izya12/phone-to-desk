#!/usr/bin/env python3
"""Probe which construction produces the vendor boot image header v2 `id`.

Stock/OOS images often come from a vendor mkbootimg fork. The AOSP v2 algorithm
(see tools/check_bootimg_id.py) does not reproduce the stored digest for the
dumped boot_a/boot_b images, so this tool enumerates plausible constructions and
reports any that match the stored 20-byte digest.

Offline only; reads local files.
"""
import hashlib
import itertools
import struct
import sys

PAGE = 4096
MAGIC = b"ANDROID!"


def le32(n):
    return struct.pack("<I", n)


def be32(n):
    return struct.pack(">I", n)


def parse(d):
    f = {
        "kernel_size": struct.unpack_from("<I", d, 8)[0],
        "ramdisk_size": struct.unpack_from("<I", d, 16)[0],
        "second_size": struct.unpack_from("<I", d, 24)[0],
        "page_size": struct.unpack_from("<I", d, 36)[0],
        "header_version": struct.unpack_from("<I", d, 40)[0],
        "id": bytes(d[576:608]),
        "recovery_dtbo_size": struct.unpack_from("<I", d, 1632)[0],
        "header_size": struct.unpack_from("<I", d, 1644)[0],
        "dtb_size": struct.unpack_from("<I", d, 1648)[0],
    }
    ps = f["page_size"]
    off = ps * ((f["header_size"] + ps - 1) // ps)

    def pages(n):
        return (n + ps - 1) // ps

    r = {}
    for nm in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        size = f[nm + "_size"]
        r[nm] = (off, off + size)
        off += ps * pages(size)
    f["content_end"] = off
    return f, r


def pad(b, n=PAGE):
    return b + b"\x00" * ((n - len(b) % n) % n)


def sha1(*parts):
    h = hashlib.sha1()
    for p in parts:
        h.update(p)
    return h.digest()


def probe(path):
    d = open(path, "rb").read()
    f, r = parse(d)
    sec = {nm: d[i0:i1] for nm, (i0, i1) in r.items()}
    ps = f["page_size"]
    padded = {nm: pad(sec[nm], ps) for nm in sec}
    stored = f["id"][:20]
    matches = []

    def try_candidate(name, digest):
        if digest[:20] == stored:
            matches.append(name)

    # ---- single-section and simple concatenations -----------------------
    for nm in sec:
        try_candidate("sha1(%s)" % nm, sha1(sec[nm]))
        try_candidate("sha1(%s_padded)" % nm, sha1(padded[nm]))
    for combo in itertools.chain(
            itertools.combinations(("kernel", "ramdisk", "second", "dtb"), 2),
            itertools.combinations(("kernel", "ramdisk", "second", "dtb"), 3),
            [("kernel", "ramdisk", "second", "dtb")]):
        raw = b"".join(sec[x] for x in combo)
        pdd = b"".join(padded[x] for x in combo)
        try_candidate("sha1(payload:%s)" % ",".join(combo), sha1(raw))
        try_candidate("sha1(padded:%s)" % ",".join(combo), sha1(pdd))
        try_candidate("sha1(sizes+payload:%s)" % ",".join(combo),
                      sha1(b"".join(le32(len(sec[x])) for x in combo) + raw))
        try_candidate("sha1(payload+sizes:%s)" % ",".join(combo),
                      sha1(raw + b"".join(le32(len(sec[x])) for x in combo)))
        try_candidate("sha1(per-section-sha1:%s)" % ",".join(combo),
                      sha1(b"".join(hashlib.sha1(sec[x]).digest() for x in combo)))

    # ---- AOSP-like, with variations -------------------------------------
    names = ("kernel", "ramdisk", "second", "dtb")
    for order in itertools.permutations(names):
        raw = [sec[x] for x in order]
        pdd = [padded[x] for x in order]
        sz = [len(x) for x in raw]
        psz = [len(x) for x in pdd]
        payload = b"".join(raw)
        payload_p = b"".join(pdd)
        sizes_le = b"".join(le32(n) for n in sz)
        sizes_be = b"".join(be32(n) for n in sz)
        psizes_le = b"".join(le32(n) for n in psz)
        after_le = b"".join(raw[i] + le32(sz[i]) for i in range(4))
        after_ple = b"".join(pdd[i] + le32(psz[i]) for i in range(4))
        after_le_rec = (b"".join(raw[i] + le32(sz[i]) for i in range(3)) +
                        le32(0) + raw[3] + le32(sz[3]))
        after_ple_rec = (b"".join(pdd[i] + le32(psz[i]) for i in range(3)) +
                         le32(0) + pdd[3] + le32(sz[3]))
        after_be = b"".join(raw[i] + be32(sz[i]) for i in range(4))
        cands = {
            "payload": payload,
            "payload_padded": payload_p,
            "after_le": after_le,
            "after_le+emptyrec": after_le_rec,
            "after_padded_le+emptyrec": after_ple_rec,
            "after_padded_le": after_ple,
            "after_be": after_be,
            "sizes_then_payload": sizes_le + payload,
            "padded_sizes_then_padded_payload": psizes_le + payload_p,
            "payload_then_sizes": payload + sizes_le,
            "payload_padded_then_padded_sizes": payload_p + psizes_le,
            "payload_then_sizes_be": payload + sizes_be,
            "sizes_be_then_payload": sizes_be + payload,
        }
        for kname, blob in cands.items():
            try_candidate("sha1(%s|%s)" % (kname, ",".join(order)), sha1(blob))

    # ---- whole-image constructions (content_end is exact) ---------------
    hdr_page = d[:ps]
    id_zeroed_hdr = bytearray(hdr_page)
    id_zeroed_hdr[576:608] = b"\x00" * 32
    whole_zeroed = bytearray(d)
    whole_zeroed[576:608] = b"\x00" * 32
    try_candidate("sha1(header_page)", sha1(hdr_page))
    try_candidate("sha1(header_page_id_zeroed)", sha1(bytes(id_zeroed_hdr)))
    try_candidate("sha1(header_1660)", sha1(d[:f["header_size"]]))
    try_candidate("sha1(payload_region)", sha1(d[ps:f["content_end"]]))
    try_candidate("sha1(whole_content)", sha1(d[:f["content_end"]]))
    try_candidate("sha1(whole_content_id_zeroed)", sha1(bytes(whole_zeroed[:f["content_end"]])))
    try_candidate("sha1(whole_file)", sha1(d))
    try_candidate("sha1(whole_file_id_zeroed)", sha1(bytes(whole_zeroed)))
    try_candidate("sha1(header_id_zeroed+payload)",
                  sha1(bytes(id_zeroed_hdr) + d[ps:f["content_end"]]))

    # ---- sizes-only (files read at EOF) ---------------------------------
    sz = [len(sec[x]) for x in names]
    for rec in (False, True):
        blob = b"".join(le32(n) for n in sz[:3])
        blob += le32(0) if rec else b""
        blob += le32(sz[3])
        try_candidate("sha1(sizes_only%s)" % ("+rec" if rec else ""), sha1(blob))

    # ---- kernel wrapper variants (OnePlus UNCOMPRESSED_IMG) -------------
    kern = sec["kernel"]
    idx = kern.find(b"ARM\x64")
    inner = None
    if kern[:16] == b"UNCOMPRESSED_IMG" and idx >= 56:
        inner = kern[idx - 56:]                     # arm64 Image starts at ARMd-56
        try_candidate("sha1(inner_image)", sha1(inner))
        for order in itertools.permutations(("kernel", "ramdisk", "second", "dtb")):
            parts = []
            for x in order:
                raw = inner if x == "kernel" else sec[x]
                parts.append(raw + le32(len(raw)))
            try_candidate("sha1(after_le|inner:%s)" % ",".join(order), sha1(b"".join(parts)))
            parts = []
            for x in order:
                raw = inner if x == "kernel" else sec[x]
                parts.append(raw)
            try_candidate("sha1(payload|inner:%s)" % ",".join(order), sha1(b"".join(parts)))

    return {
        "path": path,
        "stored_id_sha1_hex": stored.hex(),
        "matches": matches,
        "kernel_armd_offset": idx,
        "inner_image_size": len(inner) if inner else None,
        "content_end": f["content_end"],
    }


def main():
    paths = sys.argv[1:] or ["artifacts/device/2026-11-20-slot-b/boot_b.img"]
    print("Probing vendor boot image id construction")
    for p in paths:
        res = probe(p)
        print("=" * 78)
        print("image  : %s" % res["path"])
        print("stored : %s" % res["stored_id_sha1_hex"])
        print("content_end: %s  ARMd offset: %s  inner image: %s"
              % (res["content_end"], res["kernel_armd_offset"], res["inner_image_size"]))
        if res["matches"]:
            print("MATCHES:")
            for m in sorted(set(res["matches"])):
                print("  - %s" % m)
        else:
            print("MATCHES: none of the probed constructions")


if __name__ == "__main__":
    main()
