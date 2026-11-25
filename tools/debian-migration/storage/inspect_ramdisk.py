#!/usr/bin/env python3
"""Inspect the proven pmOS ramdisk tree (offline, read-only).

Purpose (Phase B storage plan):
  * list every cpio member with mode/size/sha256 so the rebuild can prove the
    original members are byte-identical after our wrapper is added;
  * identify which binaries implement losetup / blkid / switch_root / mount in
    this exact ramdisk (ELF interpreter + embedded strings), because the wrapper
    must use the SAME proven tools rather than a different provider;
  * report which busybox applets are pre-installed as symlinks (so the wrapper
    knows what it can call before the original /init runs `busybox --install`).

Usage:
  python tools/debian-migration/storage/inspect_ramdisk.py \
      --root artifacts/debian-migration/storage/ramdisk-root \
      --json artifacts/debian-migration/storage/ramdisk-inspect.json
"""
import argparse
import hashlib
import json
import os
import struct
import sys

INTERESTING = [
    "init", "init_2nd.sh", "init_functions.sh", "init_functions_2nd.sh",
    "usr/bin/busybox", "usr/bin/busybox-extras", "usr/bin/losetup",
    "usr/bin/blkid", "usr/bin/switch_root", "usr/bin/mount", "usr/bin/umount",
    "usr/bin/parted", "usr/bin/e2fsck", "usr/bin/kmod", "usr/bin/mdev",
]


def sha_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def elf_info(path):
    """Return {class, machine, type, interp, comment} for an ELF file."""
    with open(path, "rb") as f:
        d = f.read()
    if d[:4] != b"\x7fELF":
        return {"elf": False}
    is64 = d[4] == 2
    machine = struct.unpack_from("<H", d, 18)[0]
    etype = struct.unpack_from("<H", d, 16)[0]
    out = {"elf": True, "class": "ELF64" if is64 else "ELF32",
           "machine": {0xB7: "aarch64", 0x3E: "x86-64"}.get(machine, hex(machine)),
           "type": {1: "REL", 2: "EXEC", 3: "DYN/PIE"}.get(etype, hex(etype)),
           "interp": None}
    try:
        if is64:
            phoff = struct.unpack_from("<Q", d, 32)[0]
            phentsize = struct.unpack_from("<H", d, 54)[0]
            phnum = struct.unpack_from("<H", d, 56)[0]
            for i in range(phnum):
                off = phoff + i * phentsize
                ptype = struct.unpack_from("<I", d, off)[0]
                if ptype == 3:  # PT_INTERP
                    p_off = struct.unpack_from("<Q", d, off + 8)[0]
                    p_fsz = struct.unpack_from("<Q", d, off + 32)[0]
                    out["interp"] = d[p_off:p_off + p_fsz].rstrip(b"\x00").decode("ascii", "replace")
    except Exception as exc:                                # noqa: BLE001
        out["interp_error"] = str(exc)
    for marker in (b"klibc", b"BusyBox", b"util-linux", b"kinit", b"pmOS"):
        if marker in d:
            out.setdefault("markers", []).append(marker.decode())
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="artifacts/debian-migration/storage/ramdisk-root")
    ap.add_argument("--json")
    a = ap.parse_args()

    root = a.root
    if not os.path.isdir(root):
        raise SystemExit("%s: not a directory (unpack the ramdisk first)" % root)

    members = []
    symlinks = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(filenames):
            p = os.path.join(dirpath, name)
            rel = os.path.relpath(p, root).replace(os.sep, "/")
            st = os.lstat(p)
            if os.path.islink(p):
                symlinks.append({"path": rel, "target": os.readlink(p)})
                continue
            members.append({
                "path": rel,
                "mode": oct(st.st_mode & 0o7777),
                "size": st.st_size,
                "sha256": sha_file(p),
            })
    members.sort(key=lambda m: m["path"])
    symlinks.sort(key=lambda m: m["path"])

    total = sum(m["size"] for m in members)
    applets = [s for s in symlinks if s["target"].endswith("busybox")
               or s["target"].endswith("busybox-extras")]

    binaries = {}
    for rel in INTERESTING:
        p = os.path.join(root, rel)
        if not os.path.exists(p):
            binaries[rel] = {"present": False}
            continue
        st = os.lstat(p)
        entry = {"present": True, "size": st.st_size,
                 "is_symlink": os.path.islink(p)}
        if not os.path.islink(p):
            entry.update(elf_info(p))
        binaries[rel] = entry

    out = {
        "root": os.path.abspath(root),
        "member_count": len(members),
        "symlink_count": len(symlinks),
        "total_regular_bytes": total,
        "members": members,
        "symlinks": symlinks,
        "busybox_applet_symlink_count": len(applets),
        "init_scripts": {m["path"]: m["sha256"] for m in members
                         if m["path"].count("/") == 0},
        "interesting_binaries": binaries,
    }
    text = json.dumps(out, indent=2)
    if a.json:
        os.makedirs(os.path.dirname(os.path.abspath(a.json)), exist_ok=True)
        with open(a.json, "w", encoding="utf-8") as w:
            w.write(text + "\n")
        print("wrote %s" % a.json)
    print("%d regular members, %d symlinks, %d bytes of regular files"
          % (len(members), len(symlinks), total))
    print("busybox applet symlinks: %d" % len(applets))
    print("\ninteresting binaries:")
    for rel, e in binaries.items():
        if not e["present"]:
            print("  %-28s MISSING" % rel)
            continue
        print("  %-28s %8d B symlink=%s elf=%s %s interp=%s markers=%s"
              % (rel, e["size"], e["is_symlink"], e.get("elf"),
                 e.get("machine", ""), e.get("interp"), e.get("markers")))
    print("\ntop-level members:")
    for m in members:
        if m["path"].count("/") == 0:
            print("  %-24s %s %8d B %s" % (m["path"], m["mode"], m["size"], m["sha256"][:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
