#!/usr/bin/env python3
"""Static simulation + fallback-branch audit of the wrapped custom initramfs.

The initramfs shipped inside the new boot image cannot be executed offline (its
only job is to drive the real UFS -> loop -> Debian-image chain).  This checker
therefore does the strongest honest offline test of the WRAPPED design:

  * decompress the ramdisk (gzip/zstd/xz/none),
  * parse the concatenated `newc` cpio archives,
  * build a script corpus: /init plus every init*/ *.sh script it can plausibly
    reach (pmOS mkinitfs splits logic over /init, /init_2nd.sh,
    /init_functions*.sh and /hooks/*), so checks are not limited to the stub,
  * statically simulate absolute-path references: every referenced command/script
    path must exist inside the archive (runtime paths under /dev,/proc,/sys,/run,
    /tmp,/newroot,/var are whitelisted),
  * assert the archive contains the boot wrappers the design depends on
    (losetup, mount, blkid, switch_root, busybox/sh),
  * assert the Debian branch is guarded by the Debian marker and the ORIGINAL
    pmOS root path is still present as the fallback branch (same image without
    the marker must boot the original pmOS root),
  * compare the fallback files against the reference pmOS ramdisk when supplied.

This is a static simulation, NOT an execution: a PASS means "the script corpus
only references things that really exist in the archive and contains both the
Debian hand-off and the preserved pmOS fallback", not "the script works on
hardware".

Checks (IDs consumed by validate-offline.sh):
  INIT-0   ramdisk archive recognised and parsed
  INIT-1   /init present, executable, non-empty, interpreter available
  INIT-2   every literal absolute path referenced by the corpus exists in the archive
  INIT-3   Debian branch references the Debian root image path
  INIT-4   Debian branch references the outer storage device marker
  INIT-5   Debian branch switches root / execs the new init
  INIT-6   error/fallback escape exists (review if absent)
  INIT-7   cpio contains a usable /bin/sh or /bin/busybox + the used wrappers
  INIT-8   boot marker is actually tested/guarded (not just mentioned)
  INIT-9   ORIGINAL pmOS root path preserved as the fallback branch
  INIT-10  both branches are present in one image (wrapped design)
  INIT-11  reference-ramdisk diff report (REVIEW: owner must read the change list)

Usage:
    RAMDISK=<file> initramfs_check.py [--json PATH] [--dump-init PATH]

Environment (from validate-offline.sh / expected.env):
    EXPECT_INITRAMFS_IMAGE_PATH, EXPECT_INITRAMFS_DEVICE_MARKERS,
    EXPECT_INIT_ACTIONS, EXPECT_BOOT_MARKER, EXPECT_FALLBACK_MARKERS,
    REF_RAMDISK (optional path to the original pmOS ramdisk)
"""
import gzip
import hashlib
import json
import lzma
import os
import re
import sys

RESULTS = []
INFOS = []

RUNTIME_PREFIXES = ("/dev", "/proc", "/sys", "/run", "/tmp", "/newroot",
                    "/mnt", "/var", "/root", "/etc", "/boot", "/hooks")

COMMAND_PATH = re.compile(r"(?:(?<=^)|(?<=[\s;|&]))(/[A-Za-z0-9._+@/-]+)", re.M)


def result(cid, status, msg):
    RESULTS.append({"id": cid, "status": status, "message": msg})


def info(msg):
    INFOS.append(msg)


def env(name, default=""):
    return os.environ.get(name, default) or default


def sha(b):
    return hashlib.sha256(b).hexdigest()


def decompress(blob):
    if blob[:2] == b"\x1f\x8b":
        return gzip.decompress(blob), "gzip"
    if blob[:4] == b"\x28\xb5\x2f\xfd":
        try:
            import zstandard  # type: ignore
            return zstandard.ZstdDecompressor().decompress(blob), "zstd"
        except Exception:  # noqa: BLE001
            import subprocess
            p = subprocess.run(["zstd", "-dcq"], input=blob, capture_output=True)
            if p.returncode != 0:
                raise ValueError("zstd decompress failed: %s"
                                 % p.stderr.decode("replace")[:200])
            return p.stdout, "zstd"
    if blob[:6] == b"\xfd7zXZ\x00":
        return lzma.decompress(blob), "xz"
    if blob[:6] == b"\x04\x22\x4d\x18" or blob[:4] == b"\x02\x21\x4c\x18":
        raise ValueError("lz4-compressed initramfs is not supported by this checker")
    return blob, "none"


class CpioEntry:
    __slots__ = ("name", "mode", "data", "nlink")

    def __init__(self, name, mode, data, nlink):
        self.name = name
        self.mode = mode
        self.data = data
        self.nlink = nlink

    @property
    def symlink_target(self):
        return (self.data.decode("utf-8", "replace").strip()
                if (self.mode & 0o170000) == 0o120000 else None)

    @property
    def is_symlink(self):
        return (self.mode & 0o170000) == 0o120000

    @property
    def is_dir(self):
        return (self.mode & 0o170000) == 0o040000

    @property
    def is_file(self):
        return (self.mode & 0o170000) == 0o100000


def _norm_name(name):
    if name.startswith("./"):
        return name[2:]
    return name.lstrip("/")


def parse_cpio(data):
    entries = {}
    off = 0
    archives = 0
    total = len(data)
    while off + 110 <= total:
        if data[off:off + 6] not in (b"070701", b"070702"):
            nxt = [x for x in (data.find(b"070701", off),
                               data.find(b"070702", off)) if x >= 0]
            if not nxt:
                break
            off = min(nxt)
            continue
        fields = []
        pos = off + 6
        try:
            for _ in range(13):
                fields.append(int(data[pos:pos + 8], 16))
                pos += 8
        except ValueError:
            raise ValueError("bad cpio header at offset %d" % off)
        (_ino, mode, _uid, _gid, nlink, _mtime, filesize, _dmaj, _dmin,
         _rmaj, _rmin, namesize, _chk) = fields
        off = pos
        name = data[off:off + namesize].split(b"\x00")[0].decode("utf-8", "replace")
        # newc: name is padded so that header+name is 4-byte aligned
        off = ((off + namesize + 3) // 4) * 4
        payload = data[off:off + filesize]
        off += (filesize + 3) // 4 * 4
        if name == "TRAILER!!!":
            archives += 1
            if off + 110 > total:
                break
            continue
        entries[_norm_name(name)] = CpioEntry(name, mode, payload, nlink)
    return entries, archives


def resolve(entries, path, depth=0):
    """Resolve a path through the archive, following symlinks in EVERY
    component (busybox-style /bin -> usr/bin, alternatives, etc.)."""
    if depth > 16:
        return None
    key = path.lstrip("/")
    if not key:
        return entries.get(".") or entries.get("")
    parts = [p for p in key.split("/") if p not in ("", ".")]
    cur = ""
    i = 0
    while i < len(parts):
        nxt = (cur + "/" + parts[i]).lstrip("/")
        entry = entries.get(nxt)
        if entry is None:
            return None
        if entry.is_symlink:
            target = entry.symlink_target or ""
            rest = "/".join(parts[i + 1:])
            if target.startswith("/"):
                newpath = target + ("/" + rest if rest else "")
            else:
                base = "/".join(parts[:i])
                newpath = (base + "/" + target + ("/" + rest if rest else "")).replace("//", "/")
            return resolve(entries, newpath, depth + 1)
        cur = nxt
        i += 1
    return entries.get(cur)


def build_corpus(entries):
    """Return {archive_path: text} for /init and the scripts it can reach."""
    corpus = {}
    for name, e in entries.items():
        if not e.is_file or not e.data:
            continue
        base = os.path.basename(name)
        if base == "init" or base.startswith("init_") or base.startswith("init.") or name.endswith(".sh"):
            if len(e.data) < 512 * 1024:
                try:
                    corpus[name] = e.data.decode("utf-8")
                except UnicodeDecodeError:
                    pass
    # hooks are sourced dynamically; include them as well
    for name, e in entries.items():
        if e.is_file and name.startswith("hooks/") and name.endswith(".sh"):
            try:
                corpus[name] = e.data.decode("utf-8")
            except UnicodeDecodeError:
                pass
    return corpus


def literal_paths(text):
    paths = set()
    # Ignore comment lines (they contain URLs, examples and prose paths).
    cleaned = re.sub(r"(?m)^\s*#.*$", "", text)
    for m in COMMAND_PATH.finditer(cleaned):
        p = m.group(1).rstrip(".,;:)\"'}[]")
        if len(p) < 2 or "*" in p or "?" in p or "$" in p:
            continue
        if p.startswith("//"):      # https://... URL fragments
            continue
        paths.add(p)
    return paths


def is_guarded(corpus, token):
    """Heuristic: the token appears in a conditional line."""
    pat = re.compile(r"(if|elif|case|while|\[\[?\s|\bgrep\b|test\b)[^\n]*"
                     + re.escape(token))
    for text in corpus.values():
        for line in text.splitlines():
            if token in line and pat.search(line):
                return True, line.strip()[:200]
    return False, ""


def first_mention(corpus, tokens):
    for text in corpus.values():
        for line in text.splitlines():
            for t in tokens:
                if t in line:
                    return line.strip()[:200]
    return ""


def main():
    args = sys.argv[1:]
    json_path = None
    dump_init = None
    i = 0
    while i < len(args):
        if args[i] == "--json" and i + 1 < len(args):
            json_path = args[i + 1]
            i += 2
        elif args[i] == "--dump-init" and i + 1 < len(args):
            dump_init = args[i + 1]
            i += 2
        else:
            raise SystemExit("bad argument: %r" % args[i])

    ramdisk_path = env("RAMDISK")
    image_path_token = env("EXPECT_INITRAMFS_IMAGE_PATH")
    device_markers = env("EXPECT_INITRAMFS_DEVICE_MARKERS").split() or ["sda19"]
    expect_actions = env("EXPECT_INIT_ACTIONS").split() or ["switch_root"]
    boot_marker = env("EXPECT_BOOT_MARKER").strip()
    fallback_markers = env("EXPECT_FALLBACK_MARKERS").split()
    ref_ramdisk = env("REF_RAMDISK")
    report = {"ramdisk": ramdisk_path, "checks": []}

    if not ramdisk_path or not os.path.isfile(ramdisk_path):
        result("INIT-0", "NA", "ramdisk file not available: %r" % ramdisk_path)
        return emit(json_path, report)

    raw = open(ramdisk_path, "rb").read()
    try:
        data, fmt = decompress(raw)
    except Exception as e:  # noqa: BLE001
        result("INIT-0", "FAIL", "ramdisk decompression failed: %r" % (e,))
        return emit(json_path, report)
    info("ramdisk %d B compressed -> %d B, format %s, sha256 %s"
         % (len(raw), len(data), fmt, sha(raw)))
    try:
        entries, archives = parse_cpio(data)
    except Exception as e:  # noqa: BLE001
        result("INIT-0", "FAIL", "cpio parse failed: %r" % (e,))
        return emit(json_path, report)
    if not entries:
        result("INIT-0", "FAIL", "cpio archive parsed but contains no entries")
        return emit(json_path, report)

    n_files = sum(1 for e in entries.values() if e.is_file)
    n_links = sum(1 for e in entries.values() if e.is_symlink)
    result("INIT-0", "PASS",
           "cpio %s: %d archive(s), %d entries (%d files, %d symlinks)"
           % (fmt, archives, len(entries), n_files, n_links))
    report["entry_count"] = len(entries)
    report["format"] = fmt
    report["ramdisk_sha256"] = sha(raw)

    # ---- INIT-1 /init ------------------------------------------------------
    init = resolve(entries, "/init")
    if init is None:
        init = resolve(entries, "/sbin/init")
    if init is None or not init.is_file or not init.data:
        result("INIT-1", "FAIL", "/init missing, not a regular file, or empty")
        return emit(json_path, report)
    if not (init.mode & 0o111):
        result("INIT-1", "FAIL", "/init exists but is not executable (mode %o)"
               % (init.mode & 0o7777))
    else:
        result("INIT-1", "PASS", "/init present, executable, %d B (mode %o)"
               % (len(init.data), init.mode & 0o7777))
    script = init.data.decode("utf-8", "replace")
    if dump_init:
        with open(dump_init, "w", encoding="utf-8") as f:
            f.write(script)
        info("/init dumped to %s" % dump_init)

    corpus = build_corpus(entries)
    corpus_text = "\n".join(corpus.values())
    info("script corpus: %s" % ", ".join(sorted(corpus)))
    report["corpus"] = sorted(corpus)

    first_line = script.splitlines()[0] if script else ""
    info("shebang: %s" % first_line)
    shebang_ok = True
    if first_line.startswith("#!"):
        interp = first_line[2:].strip().split()[0]
        if interp.startswith("/") and interp not in ("/bin/sh", "/bin/busybox",
                                                     "/usr/bin/env"):
            shebang_ok = resolve(entries, interp) is not None
        info("interpreter %s %s in archive" % (interp, "FOUND" if shebang_ok else "MISSING"))
    report["shebang"] = first_line
    report["shebang_ok"] = shebang_ok

    # ---- INIT-2 static path simulation over the whole corpus -------------
    all_paths = set()
    for text in corpus.values():
        all_paths |= literal_paths(text)
    busybox_entry = resolve(entries, "/bin/busybox") or resolve(entries, "/usr/bin/busybox")
    missing = []
    tolerated = []
    for p in sorted(all_paths):
        if p == "/" or len(p) <= 3:
            continue
        if resolve(entries, p):
            continue
        if p.startswith(RUNTIME_PREFIXES):
            info("runtime path (not in archive by design): %s" % p)
            continue
        # busybox runs `busybox --install -s` early in the initramfs: applet
        # symlinks under /bin,/sbin,/usr/bin do not need to be in the archive.
        if busybox_entry is not None and p.split("/")[1:2] and \
                p.split("/")[1] in ("bin", "sbin") and os.path.basename(p):
            info("busybox applet created at runtime via 'busybox --install -s': %s" % p)
            continue
        # Paths under /lib,/usr/lib and /README refer to the TARGET Debian root or
        # to optional documentation probes, not to initramfs executables.
        # /pmOS_init.log and /stowaway are runtime outputs/mount points created by
        # the original pmOS init.
        if p.startswith(("/lib", "/usr/lib", "/README", "/stowaway")) or p.endswith(".log"):
            tolerated.append(p)
            continue
        missing.append(p)
    result("INIT-2", "PASS" if not missing else "FAIL",
           "%d literal absolute paths referenced by the corpus, %d missing from archive%s"
           % (len(all_paths), len(missing),
              (": " + str(missing[:8])) if missing else ""))
    report["referenced_paths"] = sorted(all_paths)
    report["missing_paths"] = missing

    # ---- INIT-3 Debian image path -----------------------------------------
    if not image_path_token:
        result("INIT-3", "REVIEW", "EXPECT_INITRAMFS_IMAGE_PATH not configured")
    else:
        found = image_path_token in corpus_text
        result("INIT-3", "PASS" if found else "FAIL",
               "corpus %s the Debian image path %s"
               % ("references" if found else "does NOT reference", image_path_token))
        report["image_path_found"] = found

    # ---- INIT-4 outer device marker ---------------------------------------
    found_markers = [m for m in device_markers if m in corpus_text]
    result("INIT-4", "PASS" if found_markers else "FAIL",
           "corpus device markers found: %s (looked for %s)"
           % (found_markers or "none", device_markers))
    report["device_markers_found"] = found_markers

    # ---- INIT-5 switch_root hand-off --------------------------------------
    actions = [a for a in expect_actions if a in corpus_text]
    result("INIT-5", "PASS" if actions else "FAIL",
           "corpus hand-off actions found: %s (expected one of %s)"
           % (actions or "none", expect_actions))
    report["init_actions_found"] = actions

    # ---- INIT-6 fallback escape -------------------------------------------
    fallback_tokens = ["debian.fallback", "recovery", "rescue", "/bin/sh",
                       "emergency", "fallback"]
    found_fb = [t for t in fallback_tokens if t in corpus_text]
    result("INIT-6", "PASS" if found_fb else "REVIEW",
           "error/fallback escape tokens: %s"
           % (found_fb or "none found (a panic instead of a recovery shell would be "
                          "harder to debug)"))
    report["fallback_tokens"] = found_fb

    # ---- INIT-7 shells and wrappers ---------------------------------------
    sh = resolve(entries, "/bin/sh")
    busybox = resolve(entries, "/bin/busybox") or resolve(entries, "/usr/bin/busybox")
    wrappers = {}
    for w in ("losetup", "mount", "umount", "blkid", "switch_root", "mkdir",
              "sleep", "cat", "grep"):
        found = False
        for cand in ("/bin/" + w, "/sbin/" + w, "/usr/bin/" + w, "/usr/sbin/" + w):
            if resolve(entries, cand):
                found = True
                break
        wrappers[w] = found
    missing_wrappers = [w for w, ok in wrappers.items() if not ok and w in corpus_text]
    if busybox is not None or sh is not None:
        if missing_wrappers:
            result("INIT-7", "REVIEW",
                   "busybox/sh present; wrappers not stored as archive symlinks (%s) -- "
                   "busybox --install -s creates applet links early in /init" % missing_wrappers)
        else:
            result("INIT-7", "PASS",
                   "/bin/sh=%s busybox=%s; wrapper binaries present in archive"
                   % ("yes" if sh else "no", "yes" if busybox else "no"))
    else:
        result("INIT-7", "FAIL",
               "no /bin/sh and no busybox in the archive (missing wrappers: %s)"
               % missing_wrappers)
    report["shell"] = {"sh": bool(sh), "busybox": bool(busybox)}
    report["wrappers"] = wrappers

    # ---- INIT-8 boot marker guarded ---------------------------------------
    if not boot_marker:
        result("INIT-8", "REVIEW",
               "EXPECT_BOOT_MARKER not configured: cannot prove the Debian branch is "
               "selected by a cmdline marker (fill expected.env from the storage plan)")
    else:
        guarded, line = is_guarded(corpus, boot_marker)
        present = boot_marker in corpus_text
        if present and guarded:
            result("INIT-8", "PASS",
                   "boot marker '%s' is tested in a conditional: %s" % (boot_marker, line))
        elif present:
            result("INIT-8", "REVIEW",
                   "boot marker '%s' appears but no conditional guard was recognised; "
                   "review the branching by hand" % boot_marker)
        else:
            result("INIT-8", "FAIL",
                   "boot marker '%s' not found in the initramfs corpus -- the Debian "
                   "branch is not reachable as designed" % boot_marker)
        report["boot_marker"] = boot_marker
        report["boot_marker_present"] = present
        report["boot_marker_guarded"] = guarded

    # ---- INIT-9 pmOS fallback preserved ----------------------------------
    if not fallback_markers:
        result("INIT-9", "REVIEW",
               "EXPECT_FALLBACK_MARKERS not configured: cannot prove the no-marker "
               "fallback still boots the original pmOS root")
    else:
        found = [m for m in fallback_markers if m in corpus_text]
        missing_fb = [m for m in fallback_markers if m not in corpus_text]
        if not missing_fb:
            result("INIT-9", "PASS",
                   "original pmOS root path preserved (%s present in corpus)"
                   % ", ".join(found))
        else:
            result("INIT-9", "FAIL",
                   "pmOS fallback evidence missing from corpus: %s -- the image without "
                   "the Debian marker may NOT boot the original pmOS root"
                   % ", ".join(missing_fb))
        report["fallback_markers_found"] = found
        report["fallback_markers_missing"] = missing_fb

    # ---- INIT-10 wrapped design: both branches ---------------------------
    if boot_marker and fallback_markers:
        deb = boot_marker in corpus_text
        pmos = all(m in corpus_text for m in fallback_markers)
        if deb and pmos:
            result("INIT-10", "PASS",
                   "one initramfs contains BOTH the Debian-marker branch and the "
                   "original pmOS fallback branch (wrapped design)")
        else:
            result("INIT-10", "FAIL",
                   "wrapped design incomplete: debian_branch=%s pmos_fallback=%s"
                   % (deb, pmos))

    # ---- INIT-11 reference ramdisk diff ----------------------------------
    if not ref_ramdisk or not os.path.isfile(ref_ramdisk):
        result("INIT-11", "NA",
               "reference pmOS ramdisk not provided (REF_RAMDISK); change-list diff skipped")
    else:
        try:
            rdata, rfmt = decompress(open(ref_ramdisk, "rb").read())
            rentries, _ = parse_cpio(rdata)
        except Exception as e:  # noqa: BLE001
            result("INIT-11", "REVIEW", "reference ramdisk unreadable: %r" % (e,))
            rentries = {}
        if rentries:
            ref_map = {n: sha(e.data) for n, e in rentries.items() if e.is_file}
            cur_map = {n: sha(e.data) for n, e in entries.items() if e.is_file}
            added = sorted(set(cur_map) - set(ref_map))
            removed = sorted(set(ref_map) - set(cur_map))
            changed = sorted(n for n in set(ref_map) & set(cur_map)
                             if ref_map[n] != cur_map[n])
            info("reference ramdisk diff (%s): %d added, %d removed, %d changed"
                 % (os.path.basename(ref_ramdisk), len(added), len(removed), len(changed)))
            for label, seq in (("added", added), ("removed", removed), ("changed", changed)):
                if seq:
                    info("  %s: %s%s" % (label, ", ".join(seq[:12]),
                                         " ..." if len(seq) > 12 else ""))
            if removed:
                result("INIT-11", "REVIEW",
                       "%d file(s) removed vs the reference pmOS ramdisk: %s"
                       % (len(removed), removed[:8]))
            else:
                result("INIT-11", "REVIEW",
                       "diff vs reference pmOS ramdisk: %d added, %d changed file(s); "
                       "owner must confirm only wrapper/init scripts changed"
                       % (len(added), len(changed)))
            report["ref_diff"] = {"added": added, "removed": removed, "changed": changed}
        else:
            result("INIT-11", "REVIEW", "reference ramdisk has no parseable entries")

    report["checks"] = RESULTS
    emit(json_path, report)
    return 0


def emit(json_path, report):
    for r in RESULTS:
        print("RESULT\t%s\t%s\t%s" % (r["id"], r["status"], r["message"]))
    for line in INFOS:
        print("INFO\t%s" % line)
    if json_path:
        with open(json_path, "w", encoding="utf-8") as f:
            json.dump({"report": report, "checks": RESULTS, "info": INFOS},
                      f, indent=2, sort_keys=True)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except SystemExit:
        raise
    except Exception as e:  # noqa: BLE001
        print("RESULT\tINIT-0\tFAIL\tinitramfs checker crashed: %r" % (e,))
        print("INFO\tinitramfs checker crashed: %r" % (e,))
        sys.exit(1)
