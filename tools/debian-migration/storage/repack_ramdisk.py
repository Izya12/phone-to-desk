#!/usr/bin/env python3
"""Add the Debian wrapper to the PROVEN postmarketOS ramdisk without touching it.

Design rule (owner requirement): the proven pmOS initramfs must be preserved;
we only ADD one file (`/init.debian`) and let the kernel start it via
`rdinit=/init.debian`. Every original archive entry is copied byte-for-byte
(header, name, data, padding), so its content, mode, ownership and mtime are
exactly those of the ramdisk that boots on the device today.

Method: newc cpio archives are a flat sequence of entries followed by a
TRAILER!!! entry, so the archive can be rebuilt by byte surgery:

    new = original[0 : trailer_offset) + new_entries + original_trailer

That is verifiable afterwards and avoids any unpack/repack that could perturb
the original entries. The tool also *proves* the property:

  * every original entry (path, mode, uid, gid, mtime, size, data) compares
    byte-identical between the original and the new archive;
  * the set difference is exactly the added files;
  * the new archive parses to a valid trailer as its last entry.

Usage:
  repack_ramdisk.py inspect  --archive IN.cpio [--json OUT.json]
  repack_ramdisk.py add --archive IN.cpio --add LOCAL:DEST --mode 0755 \
                        --out OUT.cpio [--json REPORT.json]
"""
import argparse
import hashlib
import json
import os
import sys

NEWC_MAGIC = b"070701"
TRAILER_NAME = b"TRAILER!!!"
TRAILER_NAME_STR = "TRAILER!!!"
HDR_LEN = 110

# cpio/newc `mode` carries the POSIX file type in its high bits. A cpio parser
# (including the Linux kernel's initramfs unpacker) rejects an entry whose type
# bits are 0 with "unknown file type", so the type MUST be present:
#   0100000 = S_IFREG regular file, 0040000 = S_IFDIR directory, 0120000 = symlink.
S_IFMT = 0o170000
S_IFREG = 0o100000
S_IFDIR = 0o040000
S_IFLNK = 0o120000
MODE_CLASS = {S_IFREG: "regular", S_IFDIR: "directory", S_IFLNK: "symlink",
              0o020000: "char-dev", 0o060000: "block-dev", 0o010000: "fifo",
              0o140000: "socket"}


def filetype(mode):
    return MODE_CLASS.get(mode & S_IFMT, "UNKNOWN(0%06o)" % (mode & S_IFMT))


def with_filetype(mode, default=S_IFREG):
    """Return `mode` with a file type; assume `default` when none is supplied."""
    if (mode & S_IFMT) == 0:
        return default | mode
    return mode


def align4(n):
    return (n + 3) & ~3


class Entry:
    __slots__ = ("offset", "end", "name", "mode", "uid", "gid", "nlink",
                 "mtime", "filesize", "devmajor", "devminor", "rdevmajor",
                 "rdevminor", "data_off", "raw")

    def __repr__(self):
        return "<%s mode=0%o size=%d>" % (self.name, self.mode, self.filesize)


def parse(data):
    """Return (entries, trailer_entry_or_None, note)."""
    entries = []
    pos = 0
    n = len(data)
    while pos + HDR_LEN <= n:
        if data[pos:pos + 6] != NEWC_MAGIC:
            raise SystemExit("bad newc magic at offset %d: %r" % (pos, data[pos:pos + 6]))
        fields = []
        f = pos + 6
        for _ in range(13):
            fields.append(int(data[f:f + 8], 16))
            f += 8
        (ino, mode, uid, gid, nlink, mtime, filesize, devmajor, devminor,
         rdevmajor, rdevminor, namesize, check) = fields
        name_start = pos + HDR_LEN
        name = data[name_start:name_start + namesize - 1]
        # newc pads against the absolute archive offset (verified against the
        # proven pmOS ramdisk: a 2-byte name after the 110-byte header lands on
        # offset 112, i.e. already aligned).
        data_off = align4(name_start + namesize)
        end = align4(data_off + filesize)
        if end > n:
            raise SystemExit("entry %r runs past EOF" % name)
        e = Entry()
        e.offset = pos
        e.end = end
        e.name = name.decode("utf-8", "surrogateescape")
        e.mode = mode
        e.uid = uid
        e.gid = gid
        e.nlink = nlink
        e.mtime = mtime
        e.filesize = filesize
        e.devmajor = devmajor
        e.devminor = devminor
        e.rdevmajor = rdevmajor
        e.rdevminor = rdevminor
        e.data_off = data_off
        e.raw = data[pos:end]
        entries.append(e)
        pos = end
        if name == TRAILER_NAME:
            return entries, e, pos
    return entries, None, pos


def entry_digest(data, e):
    """sha256 over the archived bytes of one entry (header+name+data+padding)."""
    return hashlib.sha256(data[e.offset:e.end]).hexdigest()


def summarise(data):
    entries, trailer, pos = parse(data)
    if trailer is None:
        raise SystemExit("archive has no TRAILER!!! entry")
    members = []
    for e in entries:
        if e.name == TRAILER_NAME_STR:
            continue
        payload = data[e.data_off:e.data_off + e.filesize]
        members.append({
            "path": e.name,
            "mode": "%04o" % (e.mode & 0o7777),
            "mode_full": "0%06o" % e.mode,
            "filetype": filetype(e.mode),
            "uid": e.uid, "gid": e.gid, "mtime": e.mtime,
            "size": e.filesize,
            "sha256": hashlib.sha256(payload).hexdigest(),
            "entry_sha256": entry_digest(data, e),
        })
    type_counts = {}
    bad_modes = []
    for m in members:
        type_counts[m["filetype"]] = type_counts.get(m["filetype"], 0) + 1
        if m["filetype"].startswith("UNKNOWN"):
            bad_modes.append({"path": m["path"], "mode_full": m["mode_full"]})
    return {
        "archive_size": len(data),
        "archive_sha256": hashlib.sha256(data).hexdigest(),
        "entry_count": len(entries),
        "member_count": len(members),
        "trailer_offset": trailer.offset,
        "trailer_end": trailer.end,
        "trailing_bytes": len(data) - trailer.end,
        "filetype_counts": type_counts,
        "entries_with_unknown_filetype": bad_modes,
        "modes_ok": not bad_modes,
        "members": members,
        "member_index": {m["path"]: m for m in members},
    }


def make_entry(dest, payload, mode, ino, mtime=0):
    name = dest.lstrip("/").encode()
    namesize = len(name) + 1
    # A newc entry without S_IF* bits is rejected by every cpio parser (the
    # kernel prints "unknown file type" and the file never appears). Default to
    # a regular file when the caller only supplies permission bits.
    mode = with_filetype(mode, S_IFREG)
    fields = [ino, mode, 0, 0, 1, mtime, len(payload), 0, 0, 0, 0, namesize, 0]
    header = NEWC_MAGIC + b"".join(b"%08x" % f for f in fields)
    assert len(header) == HDR_LEN, len(header)
    out = bytearray(header)
    out += name + b"\x00"
    out += b"\x00" * (align4(len(out)) - len(out))
    out += payload
    out += b"\x00" * (align4(len(out)) - len(out))
    return bytes(out)


def cmd_inspect(a):
    data = open(a.archive, "rb").read()
    s = summarise(data)
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(s, w, indent=2)
        print("wrote %s" % a.json)
    print("archive %s (%d B sha256 %s)" % (a.archive, s["archive_size"], s["archive_sha256"][:16]))
    print("entries %d, members %d, trailer at %d, trailing %d B"
          % (s["entry_count"], s["member_count"], s["trailer_offset"], s["trailing_bytes"]))
    print("file types: %s" % s["filetype_counts"])
    print("cpio modes ok: %s" % s["modes_ok"])
    for bad in s["entries_with_unknown_filetype"]:
        print("  BAD MODE %s mode=%s" % (bad["path"], bad["mode_full"]))
    for path in ("init", "init_2nd.sh", "init_functions.sh", "init_functions_2nd.sh", "init.debian"):
        m = s["member_index"].get(path)
        print("  %-22s %s" % (path, "MISSING" if not m else
                              "mode=%s (%s) size=%d sha256=%s"
                              % (m["mode_full"], m["filetype"], m["size"], m["sha256"][:16])))
    return 0 if s["modes_ok"] else 1


def cmd_add(a):
    orig = open(a.archive, "rb").read()
    before = summarise(orig)
    entries, trailer, pos = parse(orig)
    if trailer is None:
        raise SystemExit("original archive has no trailer")
    if before["trailing_bytes"]:
        print("NOTE: original archive has %d trailing bytes after the trailer"
              % before["trailing_bytes"], file=sys.stderr)

    # Highest inode number in the archive, so added entries do not collide.
    max_ino = 0
    for e in entries:
        # re-derive inode from the raw header
        max_ino = max(max_ino, int(e.raw[6:14], 16))
    ino = max_ino + 1

    added_blobs = []
    added_meta = []
    for spec in a.add:
        if ":" not in spec:
            raise SystemExit("--add expects LOCAL:DEST, got %r" % spec)
        local, dest = spec.split(":", 1)
        if not dest.startswith("/"):
            raise SystemExit("destination must be absolute: %r" % dest)
        payload = open(local, "rb").read()
        blob = make_entry(dest, payload, a.mode, ino)
        added_blobs.append(blob)
        added_meta.append({
            "path": dest,
            "mode": "%04o" % a.mode,
            "size": len(payload),
            "sha256": hashlib.sha256(payload).hexdigest(),
            "source": os.path.abspath(local),
        })
        ino += 1

    new = orig[:trailer.offset] + b"".join(added_blobs) + orig[trailer.offset:]
    if len(new) % 4:
        raise SystemExit("new archive is not 4-byte aligned")

    # ---- proof: original entries must be byte-identical ---------------------
    after = summarise(new)
    problems = []
    for path, m in before["member_index"].items():
        m2 = after["member_index"].get(path)
        if m2 is None:
            problems.append("original member %s disappeared" % path)
        elif m2["entry_sha256"] != m["entry_sha256"]:
            problems.append("original member %s changed (mode/mtime/data)" % path)
    for meta in added_meta:
        if meta["path"] not in after["member_index"]:
            problems.append("added member %s missing from the result" % meta["path"])
    for extra in set(after["member_index"]) - set(before["member_index"]):
        if extra not in {m["path"] for m in added_meta}:
            problems.append("unexpected new member %s" % extra)
    if after["trailer_offset"] != len(new) - (len(new) - after["trailer_end"]) - \
            (after["trailer_end"] - after["trailer_offset"]):
        pass  # trailer position is implicit; the parser already validated it
    if len(new) - after["trailer_end"] != before["trailing_bytes"]:
        problems.append("trailing padding changed")

    report = {
        "source_archive": os.path.abspath(a.archive),
        "source_archive_sha256": before["archive_sha256"],
        "source_archive_size": before["archive_size"],
        "output_archive": os.path.abspath(a.out),
        "output_archive_sha256": after["archive_sha256"],
        "output_archive_size": after["archive_size"],
        "original_member_count": before["member_count"],
        "output_member_count": after["member_count"],
        "added": added_meta,
        "original_members_byte_identical": not problems,
        "problems": problems,
        "original_init_mode": before["member_index"].get("init", {}).get("mode"),
        "original_init_sha256": before["member_index"].get("init", {}).get("sha256"),
    }
    os.makedirs(os.path.dirname(os.path.abspath(a.out)) or ".", exist_ok=True)
    with open(a.out, "wb") as w:
        w.write(new)
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            json.dump(report, w, indent=2)
    print(json.dumps(report, indent=2))
    if problems:
        print("FAILED: %s" % problems, file=sys.stderr)
        return 1
    print("OK: %d original members byte-identical, added %d member(s), "
          "%d -> %d bytes" % (before["member_count"], len(added_meta),
                              before["archive_size"], after["archive_size"]))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    i = sub.add_parser("inspect")
    i.add_argument("--archive", required=True)
    i.add_argument("--json")
    i.set_defaults(func=cmd_inspect)
    a = sub.add_parser("add")
    a.add_argument("--archive", required=True)
    a.add_argument("--add", action="append", required=True, metavar="LOCAL:DEST")
    a.add_argument("--mode", type=lambda s: int(s, 8), default=0o755)
    a.add_argument("--out", required=True)
    a.add_argument("--json")
    a.set_defaults(func=cmd_add)
    args = ap.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main() or 0)
