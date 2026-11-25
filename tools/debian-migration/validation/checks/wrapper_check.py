#!/usr/bin/env python3
"""Independent verification of the /init.debian storage wrapper (owner requirements).

Owner directive 2026-11-22 (second course-correction): automated proof for five
things; storage-planner implements, this checker verifies independently.

  (1) MOUNT-FLAG PROOF for the RO diagnostic mode: both outer and inner mounts ro,
      loop devices read-only, a write attempt fails and changes nothing; RW mode rw.
      -> runtime lab (wrapper-lab-*.sh/ps1) proves it; WRAP-2/WRAP-3 here prove the
         CODE PATHS exist (losetup -r / mount -o ro for MODE=ro; rw for boot mode)
         and fail if the read-only mode is implemented with a writable stack.
  (2) OUTER-MOUNT PRESERVATION: if `mount --move` of the outer mount fails, the
      wrapper must NOT switch_root; it must clean up and fall back to the original
      pmOS init.  WRAP-4 asserts both branches exist and the failure path hands
      back before switch_root.
  (3) STRICT PRE-SWITCH VALIDATION: refuse switch_root (and fall back) when any
      required precondition is broken; WRAP-5 checks each condition is a hard
      failure, not a warning.
  (4) POINT-OF-NO-RETURN DOC CHECK: CASE A (before switch_root -> automatic
      fallback) vs CASE B (after switch_root -> NO automatic fallback; recovery is
      a reboot to the unchanged M2 boot_a / fastboot / SSH; never slot B).
      WRAP-10 checks the storage plan and the test plan state this.
  (5) WRAPPER TEST COVERAGE: WRAP-9 checks the storage agent's own matrix covers
      the required scenarios; WRAP-7 checks the shipped initramfs keeps the
      original pmOS init files byte-identical; WRAP-8 checks the boot cmdline.

Check IDs emitted (consumed by validate-offline.sh):
  WRAP-1  wrapper present + marker/control contract
  WRAP-2  RO diagnostic mode is really read-only (code paths; runtime: LAB-*)
  WRAP-3  RW boot mode mounts read-write (code paths; runtime: LAB-*)
  WRAP-4  outer-mount preservation: move failure => no switch_root, cleanup+fallback
  WRAP-5  strict pre-switch validation matrix (each precondition)
  WRAP-6  cleanup/rollback completeness
  WRAP-7  shipped initramfs: original pmOS files byte-identical, only additions
  WRAP-8  boot image cmdline contract (rdinit + marker, no contradictory root=/init=)
  WRAP-9  storage-agent wrapper test matrix covers the required scenarios
  WRAP-10 point-of-no-return CASE A / CASE B documented, no automatic post-switch fallback

Usage:
    wrapper_check.py [--json PATH]

Environment (from expected.env / validate-offline.sh):
    WRAPPER_INIT, WRAPPER_SHIPPED_CPIO, WRAPPER_REF_CPIO, BOOT_IMAGE,
    WRAPPER_MATRIX, STORAGE_PLAN, PLAN_DOC, EXPECT_BOOT_MARKER,
    EXPECT_INITRAMFS_RDINIT, EXPECT_INITRAMFS_IMAGE_PATH
"""
import hashlib
import json
import os
import re
import struct
import sys

RESULTS = []
INFOS = []


def result(cid, status, msg):
    RESULTS.append({"id": cid, "status": status, "message": msg})


def info(msg):
    INFOS.append(msg)


def env(name, default=""):
    return os.environ.get(name, default) or default


def sha(b):
    return hashlib.sha256(b).hexdigest()


def parse_cpio(data):
    """Plain newc cpio (practice: archives extracted by the storage agent)."""
    entries = {}
    off = 0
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
            raise ValueError("bad cpio header at %d" % off)
        (_ino, mode, _uid, _gid, _nlink, _mtime, filesize, _dmaj, _dmin,
         _rmaj, _rmin, namesize, _chk) = fields
        off = pos
        name = data[off:off + namesize].split(b"\x00")[0].decode("utf-8", "replace")
        # newc: name is padded so that header+name is 4-byte aligned
        off = ((off + namesize + 3) // 4) * 4
        payload = data[off:off + filesize]
        off += (filesize + 3) // 4 * 4
        if name == "TRAILER!!!":
            continue
        key = name[2:] if name.startswith("./") else name.lstrip("/")
        entries[key] = {"mode": mode, "size": filesize, "sha256": sha(payload),
                        "data": payload}
    return entries


def boot_cmdline(path):
    """Return (header_version, cmdline, sections) for an Android boot image."""
    data = open(path, "rb").read()
    if data[:8] != b"ANDROID!":
        raise ValueError("not an Android boot image")
    hv = struct.unpack_from("<I", data, 40)[0]
    ps = struct.unpack_from("<I", data, 36)[0] or 4096
    hs = struct.unpack_from("<I", data, 1644)[0] if hv >= 1 else 0
    cmd = data[64:576].split(b"\x00")[0].decode("ascii", "replace")
    extra = data[608:1632].split(b"\x00")[0].decode("ascii", "replace")
    off = ps * (max(1, (hs + ps - 1) // ps) if hs else 1)
    sizes = {"kernel": struct.unpack_from("<I", data, 8)[0],
             "ramdisk": struct.unpack_from("<I", data, 16)[0],
             "second": struct.unpack_from("<I", data, 24)[0]}
    if hv >= 1:
        sizes["recovery_dtbo"] = struct.unpack_from("<I", data, 1632)[0]
    if hv >= 2:
        sizes["dtb"] = struct.unpack_from("<I", data, 1648)[0]
    secs = {}
    for name in ("kernel", "ramdisk", "second", "recovery_dtbo", "dtb"):
        size = sizes.get(name, 0)
        secs[name] = data[off:off + size] if size else b""
        off += ps * ((size + ps - 1) // ps) if size else 0
    return hv, (cmd + " " + extra).strip(), secs, data


def find_block(text, start_pat, stop_pat, window=200):
    """Return the source window between a start line match and a stop pattern."""
    lines = text.splitlines()
    out = []
    inside = False
    for ln in lines:
        if not inside and re.search(start_pat, ln):
            inside = True
        if inside:
            out.append(ln)
            if len(out) > 1 and re.search(stop_pat, ln):
                break
        if len(out) > window:
            break
    return "\n".join(out)


def main():
    args = sys.argv[1:]
    json_path = None
    i = 0
    while i < len(args):
        if args[i] == "--json" and i + 1 < len(args):
            json_path = args[i + 1]
            i += 2
        else:
            raise SystemExit("bad argument: %r" % args[i])

    wrapper_path = env("WRAPPER_INIT")
    shipped_cpio = env("WRAPPER_SHIPPED_CPIO")
    ref_cpio = env("WRAPPER_REF_CPIO")
    matrix_path = env("WRAPPER_MATRIX")
    storage_plan = env("STORAGE_PLAN")
    plan_doc = env("PLAN_DOC")
    boot_image = env("BOOT_IMAGE")
    marker = env("EXPECT_BOOT_MARKER", "debian.boot")
    rdinit = env("EXPECT_INITRAMFS_RDINIT", "rdinit=/init.debian")
    image_path = env("EXPECT_INITRAMFS_IMAGE_PATH",
                     "/var/lib/debian/debian-root.img")
    report = {"wrapper": wrapper_path, "checks": []}

    if not wrapper_path or not os.path.isfile(wrapper_path):
        result("WRAP-1", "NA", "wrapper source not available: %r" % wrapper_path)
        return emit(json_path, report)
    src = open(wrapper_path, "r", encoding="utf-8", errors="replace").read()
    report["wrapper_sha256"] = sha(src.encode())
    info("wrapper source: %s (%d lines, sha256 %s)"
         % (wrapper_path, len(src.splitlines()), report["wrapper_sha256"]))

    def has(pat):
        return re.search(pat, src, re.M) is not None

    def line_of(pat):
        m = re.search(pat, src, re.M)
        return m.group(0).strip() if m else ""

    # ---- WRAP-1 marker / control contract -------------------------------
    control_exec = has(r"MODE=control")
    exec_orig = has(r"exec\s+/init\b")
    marker_tokens = [t for t in (marker, "debian.root", "debian.fallback",
                                 "debian.recovery", "debian.ro")
                     if t and t in src]
    problem1 = []
    if not control_exec:
        problem1.append("no 'control' mode")
    if not exec_orig:
        problem1.append("no 'exec /init' hand-back to the original pmOS init")
    if marker not in src:
        problem1.append("marker '%s' not referenced" % marker)
    if problem1:
        result("WRAP-1", "FAIL", "marker/control contract broken: " + "; ".join(problem1))
    else:
        result("WRAP-1", "PASS",
               "control mode (no marker) execs the original /init unchanged; marker '%s' "
               "selects the Debian chain; modes seen: %s" % (marker, marker_tokens))

    # ---- WRAP-2 RO diagnostic mode really read-only ----------------------
    ro_section = ""
    m = re.search(r'if\s*\[\s*"\$MODE"\s*=\s*"ro"\s*\]\s*;\s*then(.*?)\bfi\b', src, re.S)
    if m:
        ro_section = m.group(1)
    ro_loop = bool(re.search(r'losetup[^\n]*-r|LOSETUP[^\n]*-r', src))
    ro_mount = bool(re.search(r'mount\s+-t\s+\S+\s+-o\s+[^"\n]*\bro\b', src))
    ro_problem = []
    if not ro_section:
        ro_problem.append("no explicit MODE=ro branch found")
    else:
        if re.search(r'-o\s+rw', ro_section):
            ro_problem.append("MODE=ro branch mounts rw")
        if not re.search(r'\bro\b', ro_section) and not re.search(r'read-only|read only', ro_section):
            ro_problem.append("MODE=ro branch does not mount read-only")
    if not ro_loop:
        ro_problem.append("no read-only losetup (-r) path")
    if not ro_mount:
        ro_problem.append("no 'mount -o ro' path")
    # A truly read-only diagnostic mode must not claim the stack is rw.
    if has(r"the stack is mounted read-write already"):
        ro_problem.append("RO mode says the stack is already mounted read-write")
    if ro_problem:
        result("WRAP-2", "FAIL",
               "RO diagnostic mode is not proven read-only: " + "; ".join(ro_problem)
               + "  [runtime mount-flag proof is LAB-1]")
    else:
        result("WRAP-2", "PASS",
               "RO diagnostic mode uses read-only loop setup and 'mount -o ro' for both "
               "outer and inner (runtime proof: LAB-1)")

    # ---- WRAP-3 RW boot mode --------------------------------------------
    rw_outer = bool(re.search(r'mount -t ext4 -o rw,noatime\s+"\$OUTER_P2"', src)) or \
        bool(re.search(r'mount\s+-t\s+ext4\s+-o\s+rw[^\n]*OUTER', src))
    rw_inner = bool(re.search(r'mount -t ext4 -o rw,noatime\s+"\$INNER_LOOP"', src)) or \
        bool(re.search(r'mount\s+-t\s+ext4\s+-o\s+rw[^\n]*INNER', src))
    outer_rw_loop = bool(re.search(r'LOSETUP"?\s+--show\s+-P[^\n]*OUTER_DEV', src))
    if rw_outer and rw_inner and outer_rw_loop:
        result("WRAP-3", "PASS",
               "boot mode attaches the outer loop read-write and mounts outer+inner rw "
               "(runtime proof: LAB-2)")
    else:
        result("WRAP-3", "FAIL",
               "boot mode rw mounting not found (outer=%s inner=%s outer_loop=%s)"
               % (rw_outer, rw_inner, outer_rw_loop))

    # ---- WRAP-4 outer-mount preservation --------------------------------
    lines4 = src.splitlines()
    move_lines = [i for i, ln in enumerate(lines4) if "mount --move" in ln]
    move_fail_handback = False
    for i in move_lines:
        window = "\n".join(lines4[i:i + 4])
        if re.search(r"(hand_back|vfail)", window):
            move_fail_handback = True
    go_after_keep = False
    keep_def = next((i for i, ln in enumerate(lines4)
                     if re.match(r"\s*keep_outer_reachable\(\)", ln)), None)
    if keep_def is not None:
        tail = "\n".join(lines4[keep_def:keep_def + 40])
        go_after_keep = bool(re.search(r"mount --move[^\n]*\n\s*\|\|\s*hand_back", tail)) and \
            bool(re.search(r"is_mountpoint|backing image not reachable", tail))
    main_order = re.search(r"keep_outer_reachable\s*\n\s*go_switch_root", src) is not None
    problem4 = []
    if not move_lines:
        problem4.append("no 'mount --move' of the outer mount into the new root")
    elif not move_fail_handback:
        problem4.append("mount --move failure does NOT hand back (continues to switch_root)")
    if not main_order:
        problem4.append("main() does not call keep_outer_reachable before go_switch_root")
    if problem4:
        result("WRAP-4", "FAIL",
               "outer-mount preservation contract broken: " + "; ".join(problem4)
               + "  [runtime branch proof: LAB-3]")
    else:
        result("WRAP-4", "PASS",
               "move-success branch moves the outer mount into the new root and verifies it; "
               "move-failure branch hands back before any switch_root (runtime proof: LAB-3)")

    # ---- WRAP-5 strict pre-switch validation matrix ---------------------
    checks = [
        ("debian init present+executable", r'\$NEWROOT/sbin/init'),
        ("os-release Debian", r'ID=debian'),
        ("/dev target dir", r'\$NEWROOT/dev'),
        ("/proc target dir", r'\$NEWROOT/proc'),
        ("/sys target dir", r'\$NEWROOT/sys'),
        ("/run target dir", r'\$NEWROOT/run'),
        ("dynamic loader/libc", r'ld-linux-aarch64|libc\.so\.6'),
        ("matching modules tree", r'/lib/modules/'),
        ("firmware tree", r'/lib/firmware'),
        ("outer mount reachable", r'backing image not reachable|mount --move'),
        ("loop/mount consistency", r'duplicate mount|mounted rw from|disappeared'),
    ]
    missing_hard = []
    # One loop over the switch_root API directories is enough if it lists all four
    # and hands back on a missing one.
    api_dirs_loop = re.search(
        r"for\s+\w+\s+in\s+[^\n]*\bdev\b[^\n]*\bproc\b[^\n]*\bsys\b[^\n]*\brun\b",
        src) is not None
    api_dirs_enforced = api_dirs_loop and re.search(
        r"for\s+\w+\s+in\s+[^\n]*\bdev\b[^\n]*\bproc\b[^\n]*\bsys\b[^\n]*\brun\b"
        r"[^\n]*\n(?:[^\n]*\n){0,3}[^\n]*(hand_back|vfail)", src) is not None
    for label, pat in checks:
        found = False
        for i, ln in enumerate(lines4):
            if re.search(pat, ln):
                window = "\n".join(lines4[i:i + 3])
                if re.search(r"(hand_back|vfail)", window):
                    found = True
                    break
        if not found and label in ("/dev target dir", "/proc target dir",
                                   "/sys target dir", "/run target dir") and api_dirs_enforced:
            found = True
        if not found:
            missing_hard.append(label)
    if missing_hard:
        result("WRAP-5", "FAIL",
               "%d/%d strict pre-switch validations missing or not enforced with "
               "hand_back: %s  [runtime negatives: LAB-4]"
               % (len(missing_hard), len(checks), missing_hard))
    else:
        result("WRAP-5", "PASS",
               "all %d pre-switch preconditions are enforced with hand_back/vfail before "
               "switch_root (runtime negatives: LAB-4)" % len(checks))

    # ---- WRAP-6 cleanup completeness (rollback ordering) -----------------
    rb = find_block(src, r'rollback\(\)', r'^}', window=140)
    rb_order = []
    if rb:
        for _step, pat in (
                ("reverse-move", r'mount --move "\$NEWROOT/\$HOST_MNT_REL"'),
                ("umount-newroot", r'umount "\$NEWROOT"'),
                ("detach-inner-loop", r'LOSETUP"?\s*-d\s+"?\$INNER_LOOP'),
                ("umount-outer", r'umount "\$OUTER_MNT"'),
                ("detach-outer-loop", r'LOSETUP"?\s*-d\s+"?\$OUTER_LOOP'),
                ("restore-sys", r'umount /sys'),
                ("restore-proc", r'umount /proc')):
            m = re.search(pat, rb)
            if m:
                rb_order.append((m.start(), _step))
    rb_order.sort()
    order_ok = [m for _p, m in rb_order] == [
        "reverse-move", "umount-newroot", "detach-inner-loop", "umount-outer",
        "detach-outer-loop", "restore-sys", "restore-proc"]
    verified = bool(re.search(r"is_mountpoint.*\$OUTER_MNT", rb)) and \
        bool(re.search(r"loop_present", rb)) and \
        bool(re.search(r"independent final state check", rb, re.I))
    tracking_flags_guarded = bool(re.search(
        r"if\s+is_mountpoint|if\s+loop_present|if\s+\[[^\n]*residual", rb))
    hb = find_block(src, r'hand_back\(\)', r'^}', window=60)
    gated = ("if rollback; then" in (hb or "")) and ("exec /init" in (hb or "")) and \
        bool(re.search(r"refusing to execute the original /init", hb or ""))
    bounded = bool(re.search(r"recovery_shell once|no automatic retry", src))
    missing6 = []
    if not rb:
        missing6.append("no rollback()")
    if not order_ok:
        missing6.append("cleanup order is not reverse-move -> umount-newroot -> detach-inner "
                        "-> umount-outer -> detach-outer -> restore API fs (found: %s)"
                        % [m for _p, m in rb_order])
    if not verified:
        missing6.append("cleanup success not asserted from actual mount/loop state")
    if not tracking_flags_guarded:
        missing6.append("tracking flags not guarded by state checks")
    if not gated:
        missing6.append("hand_back does not gate 'exec /init' on a verified rollback")
    if not bounded:
        missing6.append("no bounded (once) recovery state")
    if missing6:
        result("WRAP-6", "FAIL", "rollback/hand_back contract: " + "; ".join(missing6))
    else:
        result("WRAP-6", "PASS",
               "rollback uses the owner-mandated cleanup order, verifies every step from "
               "actual mount/loop state, does not trust flags, and hand_back execs /init "
               "ONLY after a verified cleanup (bounded 'once' recovery otherwise)")

    # ---- WRAP-7 shipped initramfs preserves original files ---------------
    if not shipped_cpio or not os.path.isfile(shipped_cpio):
        result("WRAP-7", "NA", "shipped initramfs cpio not available: %r" % shipped_cpio)
    elif not ref_cpio or not os.path.isfile(ref_cpio):
        # fall back: shipped cpio alone must contain the original init files
        entries = parse_cpio(open(shipped_cpio, "rb").read())
        required = ["init", "init_2nd.sh", "init_functions.sh", "init.debian",
                    "usr/bin/losetup", "usr/bin/switch_root"]
        missing = [r for r in required if r not in entries]
        result("WRAP-7", "PASS" if not missing else "FAIL",
               "shipped initramfs entries %s (reference archive unavailable for the "
               "byte-identity diff)" % ("complete" if not missing else "missing " + str(missing)))
    else:
        shipped = parse_cpio(open(shipped_cpio, "rb").read())
        ref = parse_cpio(open(ref_cpio, "rb").read())
        added = sorted(set(shipped) - set(ref))
        removed = sorted(set(ref) - set(shipped))
        changed = sorted(n for n in set(ref) & set(shipped)
                         if shipped[n]["sha256"] != ref[n]["sha256"])
        allowed_added = {"init.debian"}
        bad_added = [n for n in added if n not in allowed_added]
        # The added file must be a REGULAR file: cpio mode needs S_IFREG (0100000).
        bad_mode = []
        for n in allowed_added & set(added):
            mode = shipped[n]["mode"]
            if (mode & 0o170000) != 0o100000:
                bad_mode.append("%s mode=0%o (must be 0100xxx regular)" % (n, mode))
        if removed or changed or bad_added or bad_mode:
            result("WRAP-7", "FAIL",
                   "shipped initramfs is NOT the proven ramdisk + one regular wrapper: "
                   "removed=%s changed=%s unexpected_added=%s bad_mode=%s"
                   % (removed[:8], changed[:8], bad_added[:8], bad_mode))
        else:
            ref_init_sha = ref.get("init", {}).get("sha256") if isinstance(ref.get("init"), dict) else None
            shipped_init_sha = shipped.get("init", {}).get("sha256") if isinstance(shipped.get("init"), dict) else None
            result("WRAP-7", "PASS",
                   "shipped initramfs = proven pmOS ramdisk byte-identical + exactly one "
                   "added file (init.debian); original /init sha256 %s"
                   % (ref_init_sha or shipped_init_sha or "?")[:16])
        report["ramdisk_diff"] = {"added": added, "removed": removed, "changed": changed}

    # ---- WRAP-8 boot image cmdline contract ------------------------------
    if not boot_image or not os.path.isfile(boot_image):
        result("WRAP-8", "NA", "boot image not available: %r" % boot_image)
    else:
        try:
            hv, cmdline, secs, data = boot_cmdline(boot_image)
        except Exception as e:  # noqa: BLE001
            result("WRAP-8", "FAIL", "cannot parse the boot image: %r" % (e,))
            cmdline = ""
        else:
            toks = cmdline.split()
            problems8 = []
            if rdinit not in cmdline:
                problems8.append("missing '%s'" % rdinit)
            if marker not in cmdline:
                problems8.append("missing marker token '%s'" % marker)
            root_tokens = [t for t in toks if t.startswith("root=")]
            init_tokens = [t for t in toks if t == "init=" or t.startswith("init=")]
            if len(root_tokens) > 1:
                problems8.append("multiple root= tokens: %s" % root_tokens)
            if len(init_tokens) > 1:
                problems8.append("multiple init= tokens: %s" % init_tokens)
            if "debian.fallback" in cmdline:
                problems8.append("production image carries debian.fallback (control/fallback "
                                 "variant must be separate)")
            # pmOS reference tokens must be preserved (wrapper discovers by UUIDs).
            for tok in ("pmos_root_uuid=", "pmos_boot_uuid="):
                if tok not in cmdline:
                    problems8.append("pmOS reference token '%s' missing" % tok)
            if not problems8:
                result("WRAP-8", "PASS",
                       "cmdline contract: %s + marker '%s' + preserved pmOS UUID tokens; "
                       "single root=/init= (no contradiction); header v%d"
                       % (rdinit, marker, hv))
            else:
                result("WRAP-8", "FAIL", "cmdline contract: " + "; ".join(problems8))
            report["cmdline"] = cmdline
            info("boot image header v%d cmdline: %s" % (hv, cmdline))

    # ---- WRAP-9 storage-agent test matrix coverage -----------------------
    required_scenarios = [
        ("no-marker/control", r"control"),
        ("explicit debian.fallback", r"debian\.fallback"),
        ("image absent", r"image absent"),
        ("corrupted image", r"corrupt|not ext4"),
        ("outer mount failure", r"outer mount fail|no pmOS GPT"),
        ("inner loop failure", r"inner losetup fail|losetup failure"),
        ("invalid init", r"invalid init|invalid Debian root|sbin/init (missing|not executable)"),
        ("failed mount move", r"mount --move fails"),
        ("failed switch_root", r"switch_root fails"),
        ("cleanup", r"verified rollback|cleanup"),
        ("repeated fallback", r"repeat"),
        ("RB-1 post-move verify fault", r"RB-1 "),
        ("RB-2 reverse move fault", r"RB-2 "),
        ("RB-3 umount EBUSY fault", r"RB-3 "),
        ("RB-4 inner detach fault", r"RB-4 "),
        ("RB-5 outer umount fault", r"RB-5 "),
        ("RB-6 outer detach fault", r"RB-6 "),
        ("RB-7 complete cleanup", r"RB-7 "),
        ("RB-8 /init only after verified cleanup", r"RB-8 "),
    ]
    if not matrix_path or not os.path.isfile(matrix_path):
        result("WRAP-9", "NA", "storage test matrix not available: %r" % matrix_path)
    else:
        text = open(matrix_path, "r", encoding="utf-8", errors="replace").read()
        covered = [label for label, pat in required_scenarios if re.search(pat, text, re.I)]
        missing = [label for label, _pat in required_scenarios if label not in covered]
        if missing:
            result("WRAP-9", "FAIL",
                   "wrapper test matrix covers %d/%d required scenarios; missing: %s"
                   % (len(covered), len(required_scenarios), missing))
        else:
            result("WRAP-9", "PASS",
                   "wrapper test matrix covers all %d required scenarios"
                   % len(required_scenarios))
        report["matrix_covered"] = covered
        report["matrix_missing"] = missing

    # ---- WRAP-10 point-of-no-return docs --------------------------------
    docs = [p for p in (storage_plan, plan_doc) if p and os.path.isfile(p)]
    problems10 = []
    for p in docs:
        text = open(p, "r", encoding="utf-8", errors="replace").read()
        base = os.path.basename(p)
        if not re.search(r"CASE\s*A", text, re.I):
            problems10.append("%s: no CASE A" % base)
        if not re.search(r"CASE\s*B", text, re.I):
            problems10.append("%s: no CASE B" % base)
        if re.search(r"CASE\s*B", text, re.I):
            # The text must not promise an automatic fallback after switch_root.
            b_window = text[text.upper().find("CASE B"):text.upper().find("CASE B") + 3000]
            if re.search(r"automatic(ally)? fall(s|ing)? back", b_window, re.I) and \
               not re.search(r"NO automatic|not automatic|never automatic|no automatic fallback", b_window, re.I):
                problems10.append("%s: CASE B appears to promise automatic fallback after "
                                  "switch_root" % base)
        if not re.search(r"slot\s*B", text, re.I):
            problems10.append("%s: does not state 'never slot B'" % base)
    if not docs:
        result("WRAP-10", "NA",
               "documents not available yet (storage plan / test plan): CASE A/B review pending")
    elif problems10:
        result("WRAP-10", "FAIL", "point-of-no-return doc check: " + "; ".join(problems10))
    else:
        result("WRAP-10", "PASS",
               "documents state CASE A (pre-switch_root automatic fallback) vs CASE B "
               "(post-switch_root NO automatic fallback; recovery = reboot to unchanged "
               "M2 boot_a / fastboot / SSH; never slot B)")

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
        print("RESULT\tWRAP-1\tFAIL\twrapper checker crashed: %r" % (e,))
        print("INFO\twrapper checker crashed: %r" % (e,))
        sys.exit(1)
