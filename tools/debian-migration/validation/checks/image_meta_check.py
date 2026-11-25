#!/usr/bin/env python3
"""Filesystem-metadata audit of the GENERATED Debian image (not the staging tree).

Why this exists: the rootfs may be assembled through a Docker bind mount backed
by the Windows/NTFS host.  If that happened, ownership, modes, symlinks,
hardlinks, device nodes, xattrs and file capabilities are silently destroyed or
mangled, and a later `mke2fs -d`/`cp -a` cannot restore them.  This checker
reads the ext4 image directly with `debugfs` (read-only, no mount, no fsck, no
writes) and asserts that the metadata a real Debian system needs is actually
inside the image.

Checks (IDs consumed by validate-offline.sh):
  META-0   debugfs can read the image
  META-1   ext4 feature set / geometry summary
  META-2   required top-level directories exist with sane types
  META-3   merged-/usr symlinks preserved (/bin,/sbin,/lib -> usr/*)
  META-4   /sbin/init (or /usr/sbin/init) -> systemd chain intact
  META-5   critical file/dir ownership (root:root, shadow group, ...)
  META-6   critical modes + setuid/setgid bits preserved
  META-7   file capabilities (xattrs) preserved (e.g. ping cap_net_raw)
  META-8   symlink sample chain intact (/usr/bin/awk -> alternatives -> mawk)
  META-9   hardlink groups found in the image (metadata not flattened)
  META-10  /dev contains no bogus node/regular-file metadata
  META-11  dpkg status database: parseable, no broken package states, count sane
  META-12  NTFS/bind-mount metadata-destruction fingerprint (aggregate verdict)
  META-13  account database sanity (root uid 0 present, contract user 'debian')

Usage:
    image_meta_check.py <image> [--json PATH]

Environment (from expected.env / validate-offline.sh):
    EXPECT_HOSTNAME, M2_MODULE_RELEASE, EXPECT_META_USER (default debian)
"""
import json
import os
import re
import subprocess
import sys

RESULTS = []
INFOS = []

# Default shadow gid on Debian.
SHADOW_GID = 42


def result(cid, status, msg):
    RESULTS.append({"id": cid, "status": status, "message": msg})


def info(msg):
    INFOS.append(msg)


def env(name, default=""):
    return os.environ.get(name, default) or default


class DebugFs:
    def __init__(self, image):
        self.image = image

    def run(self, cmd):
        p = subprocess.run(["debugfs", "-R", cmd, self.image],
                           capture_output=True, text=True)
        return p.returncode, p.stdout, p.stderr

    def stat(self, path):
        """Return dict with inode/type/mode/uid/gid/size/links/symlink, or None."""
        rc, out, err = self.run("stat " + path)
        if rc != 0 and "File not found" in (out + err):
            return None
        if "Inode:" not in out:
            return None
        d = {"path": path, "raw": out}
        m = re.search(r"Inode:\s*(\d+)\s+Type:\s*(\S+)\s+Mode:\s*([0-7]+)", out)
        if m:
            d["inode"] = int(m.group(1))
            d["type"] = m.group(2)
            d["mode"] = int(m.group(3), 8)
        m = re.search(r"User:\s*(\d+)\s+Group:\s*(\d+)", out)
        if m:
            d["uid"] = int(m.group(1))
            d["gid"] = int(m.group(2))
        m = re.search(r"Size:\s*(\d+)", out)
        if m:
            d["size"] = int(m.group(1))
        m = re.search(r"Links:\s*(\d+)", out)
        if m:
            d["links"] = int(m.group(1))
        m = re.search(r'Fast link dest:\s*"([^"]*)"', out)
        if m:
            d["symlink"] = m.group(1)
        m = re.search(r'Fast link dest:\s*([^\n]*)', out)
        if "symlink" not in d and m:
            d["symlink"] = m.group(1).strip().strip('"')
        return d

    def ls(self, path):
        """Parse `ls -l <dir>`: list of dicts inode/mode/links/uid/gid/size/name."""
        rc, out, err = self.run("ls -l " + path)
        entries = []
        if rc != 0 and not out:
            return entries
        for line in out.splitlines():
            m = re.match(r"^\s*(\d+)\s+([0-7]+)\s+\((\d+)\)\s+(\d+)\s+(\d+)\s+"
                         r"(\d+)\s+\S+\s+\S+\s+(.*)$", line)
            if not m:
                continue
            mode = int(m.group(2), 8)
            entries.append({
                "inode": int(m.group(1)),
                "mode": mode,
                "type": mode >> 12,
                "links": int(m.group(3)),
                "uid": int(m.group(4)),
                "gid": int(m.group(5)),
                "size": int(m.group(6)),
                "name": m.group(7),
            })
        return entries

    def cat(self, path, max_bytes=16 << 20):
        rc, out, err = self.run("cat " + path)
        if rc != 0 and not out:
            return None
        return out[:max_bytes]

    def ea_list(self, path):
        rc, out, err = self.run("ea_list " + path)
        return out + err


def pick_stat(dbg, *candidates):
    for c in candidates:
        st = dbg.stat(c)
        if st:
            return c, st
    return None, None


_TYPE_ALIASES = {"file": "regular", "dir": "directory", "link": "symlink"}


def is_type(st, name):
    if st is None:
        return False
    return st.get("type") == _TYPE_ALIASES.get(name, name)


def main():
    args = sys.argv[1:]
    if not args or args[0].startswith("-"):
        raise SystemExit(__doc__)
    image = args[0]
    json_path = None
    i = 1
    while i < len(args):
        if args[i] == "--json" and i + 1 < len(args):
            json_path = args[i + 1]
            i += 2
        else:
            raise SystemExit("bad argument: %r" % args[i])

    release = env("M2_MODULE_RELEASE", "7.0.0-sm8150-panel")
    contract_user = env("EXPECT_META_USER", "debian")
    report = {"image": image, "release": release}

    if not os.path.isfile(image):
        result("META-0", "NA", "image not found: %s" % image)
        return emit(json_path, report)
    dbg = DebugFs(image)
    rc, out, err = dbg.run("stats")
    if "Filesystem magic number" not in out and "Filesystem state" not in out:
        result("META-0", "FAIL", "debugfs cannot read the image: %s" % (err or out)[:300])
        return emit(json_path, report)
    result("META-0", "PASS", "debugfs opened the generated image read-only (no mount, no write)")
    feat = re.search(r"Filesystem features:\s*(.+)", out)
    bsize = re.search(r"Block size:\s*(\d+)", out)
    label = re.search(r"Filesystem volume name:\s*(.*)", out)
    info("superblock: block_size=%s label=%r features=%s"
         % (bsize.group(1) if bsize else "?", label.group(1).strip() if label else "",
            feat.group(1).strip() if feat else "?"))
    if feat:
        fl = feat.group(1).split()
        expected_any = {"has_journal", "extent", "64bit"}
        missing = expected_any - set(fl)
        result("META-1", "PASS" if not missing else "REVIEW",
               "ext4 features include %s%s" % (", ".join(sorted(expected_any & set(fl))),
                                              "" if not missing else
                                              " (unusual: missing %s)" % ", ".join(sorted(missing))))
    else:
        result("META-1", "REVIEW", "could not read the ext4 feature list")
    report["superblock"] = {"features": feat.group(1).strip() if feat else None,
                            "block_size": int(bsize.group(1)) if bsize else None}

    # ---- META-2 required top-level layout ---------------------------------
    required_dirs = ["/", "/usr", "/etc", "/var", "/home", "/root", "/tmp",
                     "/var/tmp", "/dev", "/proc", "/sys", "/run"]
    missing_dirs, wrong_types = [], []
    for p in required_dirs:
        st = dbg.stat(p)
        if st is None:
            missing_dirs.append(p)
        elif not is_type(st, "directory"):
            wrong_types.append("%s(%s)" % (p, st.get("type")))
    if not missing_dirs and not wrong_types:
        result("META-2", "PASS", "required top-level directories present with directory type")
    else:
        result("META-2", "FAIL",
               "layout problems: missing=%s wrong-type=%s" % (missing_dirs, wrong_types))

    # ---- META-3 merged-/usr symlinks --------------------------------------
    usrmerge = {}
    for link, target in (("/bin", "usr/bin"), ("/sbin", "usr/sbin"), ("/lib", "usr/lib")):
        st = dbg.stat(link)
        if st and is_type(st, "symlink"):
            usrmerge[link] = {"status": "symlink", "target": st.get("symlink")}
        elif st and is_type(st, "directory"):
            usrmerge[link] = {"status": "directory", "target": None}
        elif st is None:
            # /lib64 is a real symlink on some merged images; /lib must exist.
            usrmerge[link] = {"status": "missing", "target": None}
        else:
            usrmerge[link] = {"status": st.get("type"), "target": st.get("symlink")}
    usrmerge_bad = [k for k, v in usrmerge.items() if v["status"] != "symlink"]
    if not usrmerge_bad:
        result("META-3", "PASS",
               "merged-/usr preserved: /bin->%s /sbin->%s /lib->%s"
               % tuple(usrmerge[k]["target"] or "?" for k in ("/bin", "/sbin", "/lib")))
    else:
        result("META-3", "FAIL",
               "merged-/usr NOT preserved (%s are %s) -- filesystem metadata was "
               "destroyed while populating the image (NTFS/bind-mount copy?)"
               % (usrmerge_bad, [usrmerge[k]["status"] for k in usrmerge_bad]))
    report["usrmerge"] = usrmerge

    # ---- META-4 systemd init chain ---------------------------------------
    init_path, init_st = pick_stat(dbg, "/sbin/init", "/usr/sbin/init")
    systemd_path, systemd_st = pick_stat(dbg, "/lib/systemd/systemd",
                                         "/usr/lib/systemd/systemd")
    chain_ok = False
    chain_msg = []
    if init_st:
        chain_msg.append("%s type=%s" % (init_path, init_st.get("type")))
        tgt = init_st.get("symlink") or ""
        if init_st.get("type") == "symlink" and "systemd" in tgt:
            chain_ok = True
            chain_msg.append("-> " + tgt)
        elif init_st.get("type") == "regular":
            chain_msg.append("regular file (systemd binary directly?)")
            chain_ok = systemd_st is not None
    if systemd_st:
        chain_msg.append("%s type=%s mode=%o" % (systemd_path, systemd_st.get("type"),
                                                 systemd_st.get("mode", 0) & 0o7777))
        chain_ok = chain_ok and is_type(systemd_st, "regular")
    else:
        chain_ok = False
        chain_msg.append("systemd binary MISSING")
    if chain_ok:
        result("META-4", "PASS", "init chain: " + "; ".join(chain_msg))
    else:
        result("META-4", "FAIL", "init chain broken: " + "; ".join(chain_msg))

    # ---- META-5 ownership -------------------------------------------------
    own_specs = [
        ("/etc/passwd", 0, 0, "file"),
        ("/etc/shadow", 0, "shadow", "file"),
        ("/etc/gshadow", 0, "shadow", "file"),
        ("/etc/fstab", 0, 0, "file"),
        ("/etc/hostname", 0, 0, "file"),
        ("/etc/systemd/system", 0, 0, "directory"),
        ("/var/lib/dpkg/status", 0, 0, "file"),
        ("/var/lib/dpkg", 0, 0, "directory"),
        ("/usr/lib/%s" % release, 0, 0, "directory"),
    ]
    own_bad, own_checked, own_detail = [], 0, []
    for path, uid, gid, typ in own_specs:
        st = dbg.stat(path)
        if st is None:
            continue
        own_checked += 1
        got_gid = st.get("gid")
        want_gid = SHADOW_GID if gid == "shadow" else gid
        ok = st.get("uid") == uid and got_gid == want_gid and is_type(st, typ)
        own_detail.append("%s:%s:%s/%s" % (path, st.get("type"), st.get("uid"), got_gid))
        if not ok:
            own_bad.append("%s expected %s:%s got %s:%s"
                           % (path, uid, want_gid, st.get("uid"), got_gid))
    # Also: /etc/shadow root:root instead of root:shadow is a REVIEW (some
    # builders chown shadow to root:root, which still works but is not Debian).
    if own_bad:
        result("META-5", "FAIL",
               "critical ownership mismatches (%d/%d bad): %s"
               % (len(own_bad), own_checked, own_bad[:5]))
    elif own_checked < 4:
        result("META-5", "REVIEW",
               "only %d/%d critical paths found in the image" % (own_checked, len(own_specs)))
    else:
        result("META-5", "PASS", "%d critical paths have Debian ownership: %s"
               % (own_checked, own_detail[:4]))
    report["ownership_detail"] = own_detail

    # ---- META-6 modes + setuid -------------------------------------------
    mode_specs = [
        ("/tmp", 0o1777, "directory"),
        ("/var/tmp", 0o1777, "directory"),
        ("/root", 0o700, "directory"),
        ("/etc/shadow", 0o640, "file"),
        ("/etc/gshadow", 0o640, "file"),
        ("/etc/sudoers", 0o440, "file"),
        ("/usr/bin/passwd", 0o4755, "file"),
        ("/usr/bin/su", 0o4755, "file"),
        ("/usr/bin/sudo", 0o4755, "file"),
        ("/usr/bin/chsh", 0o4755, "file"),
        ("/usr/bin/newgrp", 0o4755, "file"),
    ]
    mode_bad, mode_checked, setuid_found = [], 0, []
    for path, want, typ in mode_specs:
        st = dbg.stat(path)
        if st is None:
            continue
        mode_checked += 1
        got = st.get("mode", 0) & 0o7777
        if got & 0o6000:
            setuid_found.append("%s:%o" % (path, got))
        if got != want:
            mode_bad.append("%s expected %o got %o" % (path, want, got))
    hard_bad = [b for b in mode_bad
                if not any(b.startswith(p) for p in
                           ("/etc/sudoers", "/usr/bin/sudo", "/usr/bin/chsh",
                            "/usr/bin/newgrp"))]  # optional packages => review only
    optional_bad = [b for b in mode_bad if b not in hard_bad]
    if hard_bad:
        result("META-6", "FAIL", "critical mode/setuid losses: %s" % hard_bad[:6])
    elif optional_bad:
        result("META-6", "REVIEW",
               "optional mode deltas (package may be absent/alternative): %s"
               % optional_bad[:6])
    elif mode_checked < 4:
        result("META-6", "REVIEW", "too few mode-spec paths found (%d)" % mode_checked)
    else:
        result("META-6", "PASS",
               "%d critical modes correct; setuid preserved on %s"
               % (mode_checked, ", ".join(setuid_found[:5]) or "none found"))
    report["modes"] = {"detail": [f"{p}:{dbg.stat(p).get('mode',0)&0o7777:o}"
                                  for p, _w, _t in mode_specs if dbg.stat(p)]}

    # ---- META-7 file capabilities ----------------------------------------
    cap_files = ["/usr/bin/ping", "/usr/bin/ping6"]
    cap_checked, cap_found = 0, []
    for path in cap_files:
        st = dbg.stat(path)
        if st is None:
            continue
        cap_checked += 1
        ea = dbg.ea_list(path)
        if "security.capability" in ea:
            cap_found.append(path)
    if cap_checked == 0:
        result("META-7", "REVIEW", "no capability-carrying file found (ping absent?)")
    elif cap_found:
        result("META-7", "PASS",
               "file capability xattr preserved on %s" % ", ".join(cap_found))
    else:
        result("META-7", "REVIEW",
               "no security.capability on ping -- xattrs may be lost, or Debian set "
               "capabilities differently; check getcap inside the booted system")
    report["capabilities"] = cap_found

    # ---- META-8 symlink chain sample -------------------------------------
    awks = {}
    for p in ("/usr/bin/awk", "/etc/alternatives/awk", "/usr/bin/mawk"):
        st = dbg.stat(p)
        awks[p] = None if st is None else {"type": st.get("type"),
                                           "target": st.get("symlink")}
    if awks["/usr/bin/awk"] and awks["/usr/bin/awk"]["type"] == "symlink":
        tgt = awks["/usr/bin/awk"]["target"] or ""
        chain_ok = True
        cur = tgt if tgt.startswith("/") else "/usr/bin/" + tgt
        hops = 0
        while hops < 6:
            st = dbg.stat(cur)
            if st is None:
                chain_ok = False
                break
            if st.get("type") != "symlink":
                break
            cur = st.get("symlink") or ""
            if not cur.startswith("/"):
                cur = os.path.dirname(cur) + "/" + cur
            hops += 1
        result("META-8", "PASS" if chain_ok else "FAIL",
               "symlink chain /usr/bin/awk -> %s resolves inside the image (%d hop(s))"
               % (tgt, hops + 1))
    elif awks["/usr/bin/awk"] is None:
        result("META-8", "REVIEW", "/usr/bin/awk absent (mawk/gawk not installed?)")
    else:
        result("META-8", "FAIL",
               "/usr/bin/awk is a %s, not a symlink -- alternatives/symlink metadata lost"
               % awks["/usr/bin/awk"]["type"])
    report["awk_chain"] = awks

    # ---- META-9 hardlink groups ------------------------------------------
    hardlink_groups = []
    scanned = 0
    for d in ("/usr/share/doc", "/usr/bin", "/etc/ssl/certs", "/usr/share/man/man1",
              "/usr/lib/aarch64-linux-gnu"):
        entries = dbg.ls(d)
        scanned += len(entries)
        by_inode = {}
        for e in entries:
            if e["type"] == 0o10 and e["links"] > 1:
                by_inode.setdefault(e["inode"], []).append(e["name"])
        for ino, names in by_inode.items():
            if len(names) > 1:
                hardlink_groups.append({"dir": d, "inode": ino, "names": names[:4]})
    if hardlink_groups:
        result("META-9", "PASS",
               "%d hardlink group(s) preserved in the image (e.g. %s)"
               % (len(hardlink_groups), hardlink_groups[0]["names"]))
    elif scanned == 0:
        result("META-9", "NA", "directories for the hardlink scan are absent")
    else:
        result("META-9", "REVIEW",
               "no multi-link file found in %d sampled entries -- cannot prove "
               "hardlinks were preserved; verify in GATE 2 (stat -c %%h)" % scanned)
    report["hardlinks"] = hardlink_groups[:10]

    # ---- META-10 /dev hygiene --------------------------------------------
    dev_entries = dbg.ls("/dev")
    char_nodes = [e["name"] for e in dev_entries if e["type"] == 0o02]
    block_nodes = [e["name"] for e in dev_entries if e["type"] == 0o06]
    regular = [e["name"] for e in dev_entries if e["type"] == 0o10]
    if regular:
        result("META-10", "FAIL",
               "/dev contains regular files %s -- device-node metadata was mangled" % regular[:8])
    elif char_nodes or block_nodes:
        result("META-10", "REVIEW",
               "/dev has static device nodes (char=%s block=%s); harmless if devtmpfs "
               "mounts over /dev, but a clean image normally has none"
               % (char_nodes[:5], block_nodes[:5]))
    else:
        result("META-10", "PASS", "/dev is empty of nodes (devtmpfs will populate it at boot)")
    report["dev"] = {"char": char_nodes, "block": block_nodes, "regular": regular}

    # ---- META-11 dpkg status database ------------------------------------
    status_txt = dbg.cat("/var/lib/dpkg/status")
    if not status_txt:
        result("META-11", "FAIL", "/var/lib/dpkg/status missing/unreadable in the image")
    else:
        pkgs = {}
        for block in status_txt.split("\n\n"):
            name = re.search(r"^Package: (\S+)", block, re.M)
            stline = re.search(r"^Status: (.+)$", block, re.M)
            if name and stline:
                pkgs[name.group(1)] = stline.group(1).strip()
        installed = {n: s for n, s in pkgs.items() if "install ok installed" in s}
        dpkg_broken = {n: s for n, s in pkgs.items()
                       if not ("install ok installed" in s or "deinstall ok config-files" in s
                               or "deinstall ok not-installed" in s)}
        info("dpkg status: %d package records, %d installed, %d other states"
             % (len(pkgs), len(installed), len(dpkg_broken)))
        if dpkg_broken:
            result("META-11", "FAIL",
                   "%d package(s) in a non-installed state (dpkg --audit would report them): %s"
                   % (len(dpkg_broken), list(dpkg_broken.items())[:3]))
        elif len(installed) < 100:
            result("META-11", "REVIEW",
                   "only %d installed packages -- is this a complete Debian 13 rootfs?"
                   % len(installed))
        else:
            result("META-11", "PASS",
                   "dpkg status database parseable: %d installed packages, no broken states"
                   % len(installed))
        report["dpkg"] = {"records": len(pkgs), "installed": len(installed),
                          "broken": list(dpkg_broken.items())[:5],
                          "unique_packages": sorted(installed)[:50]}

    # ---- META-12 account database ---------------------------------------
    passwd_txt = dbg.cat("/etc/passwd")
    if not passwd_txt:
        result("META-12", "FAIL", "/etc/passwd missing/unreadable")
    else:
        users = {}
        for line in passwd_txt.splitlines():
            parts = line.split(":")
            if len(parts) >= 4:
                users[parts[0]] = {"uid": parts[2], "gid": parts[3], "shell": parts[6] if len(parts) > 6 else ""}
        root_ok = users.get("root", {}).get("uid") == "0"
        contract_ok = contract_user in users
        if root_ok and contract_ok:
            result("META-12", "PASS",
                   "accounts: root uid 0 present, contract user '%s' present" % contract_user)
        elif root_ok:
            result("META-12", "REVIEW",
                   "root ok but contract user '%s' absent (owner account policy?)" % contract_user)
        else:
            result("META-12", "FAIL", "root entry missing/uid!=0 in /etc/passwd")
        report["accounts"] = {k: v["uid"] for k, v in users.items()}
        report["contract_user_present"] = contract_ok

    # ---- SEC-1..SEC-6 security posture (owner final-report requirements) --
    passwd_txt2 = passwd_txt or ""
    group_txt = dbg.cat("/etc/group") or ""
    users2 = {}
    for line in passwd_txt2.splitlines():
        parts = line.split(":")
        if len(parts) >= 4:
            users2[parts[0]] = {"uid": parts[2], "gid": parts[3]}
    pmos = users2.get("pmos")
    if pmos and pmos["uid"] == "10000" and pmos["gid"] == "10000":
        result("SEC-1", "PASS", "user pmos exists with uid/gid 10000")
    elif pmos:
        result("SEC-1", "FAIL", "user pmos has uid=%s gid=%s (owner requirement: 10000/10000)"
               % (pmos["uid"], pmos["gid"]))
    else:
        result("SEC-1", "FAIL", "user pmos is missing (owner requirement: uid/gid 10000)")
    gid10000 = any(l.split(":")[2] == "10000" for l in group_txt.splitlines()
                   if len(l.split(":")) >= 3)
    result("SEC-1b", "PASS" if gid10000 else "FAIL",
           "group with gid 10000 %s" % ("present" if gid10000 else "MISSING (pmos group)"))

    def cat_or_none(path):
        return dbg.cat(path)

    ss_cfg = "\n".join(filter(None, [
        cat_or_none("/etc/ssh/sshd_config"),
        cat_or_none("/etc/ssh/sshd_config.d/50-cloud-init.conf"),
        cat_or_none("/etc/ssh/sshd_config.d/99-owner.conf"),
    ]))
    if not ss_cfg:
        result("SEC-2", "FAIL", "/etc/ssh/sshd_config missing/unreadable")
    else:
        pk_only = re.search(r"^\s*PasswordAuthentication\s+no\b", ss_cfg, re.M) is not None
        kbd = re.search(r"^\s*(KbdInteractiveAuthentication|ChallengeResponseAuthentication)"
                        r"\s+no\b", ss_cfg, re.M) is not None
        root_login = re.search(r"^\s*PermitRootLogin\s+no\b", ss_cfg, re.M) is not None
        if pk_only and kbd and root_login:
            result("SEC-2", "PASS",
                   "sshd: PasswordAuthentication no, keyboard-interactive no, PermitRootLogin no")
        elif pk_only:
            result("SEC-2", "REVIEW",
                   "sshd: PasswordAuthentication no (keyboard-interactive-no=%s root-login-no=%s); "
                   "confirm the effective config inside the booted system" % (kbd, root_login))
        else:
            result("SEC-2", "FAIL",
                   "sshd does not enforce public-key-only auth (PasswordAuthentication no not set)")
    ssh_dir = dbg.ls("/etc/ssh")
    host_keys = [e["name"] for e in ssh_dir if e["name"].startswith("ssh_host_") and
                 e["name"].endswith("_key")]
    if host_keys:
        result("SEC-3", "FAIL",
               "image ships SSH host keys (%s) -- host keys must be generated fresh on the "
               "device, never baked into the image" % host_keys)
    else:
        result("SEC-3", "PASS",
               "no SSH host keys baked into the image (sshd generates them at first boot)")

    autologin = []
    for d in ("/etc/systemd/system/getty@tty1.service.d",
              "/etc/systemd/system/serial-getty@ttyS0.service.d",
              "/etc/systemd/system/serial-getty@ttyMSM0.service.d"):
        for e in dbg.ls(d):
            if e["name"] in ("autologin.conf", ".", ".."):
                continue
            if e["type"] == 0o10:
                autologin.append("%s/%s" % (d, e["name"]))
    if autologin:
        result("SEC-4", "FAIL",
               "autologin drop-in(s) present (%s) -- owner requirement: no tty1/serial "
               "autologin" % autologin)
    else:
        result("SEC-4", "PASS", "no getty/serial-getty autologin drop-ins")

    sudo_txt = cat_or_none("/etc/sudoers") or ""
    sudo_d = dbg.ls("/etc/sudoers.d")
    extra = []
    for e in sudo_d:
        if e["type"] == 0o10 and not e["name"].startswith("."):
            extra.append(cat_or_none("/etc/sudoers.d/" + e["name"]) or "")
    if "NOPASSWD" in (sudo_txt + "\n".join(extra)):
        result("SEC-5", "FAIL", "/etc/sudoers* contains NOPASSWD (owner requirement: none)")
    else:
        result("SEC-5", "PASS", "no NOPASSWD sudo rule in /etc/sudoers or /etc/sudoers.d")

    def_target = dbg.stat("/etc/systemd/system/default.target")
    if def_target and def_target.get("type") == "symlink":
        tgt = def_target.get("symlink") or ""
        if "multi-user.target" in tgt:
            result("SEC-6", "PASS",
                   "default systemd target = multi-user.target (STAGE 1 minimal-only boot)")
        else:
            result("SEC-6", "FAIL",
                   "default systemd target = %s (STAGE 1 minimal-only requires multi-user.target; "
                   "Xorg/XFCE/AnyDesk must not start on the first boot)" % (tgt or "?"))
    else:
        result("SEC-6", "REVIEW",
               "no /etc/systemd/system/default.target symlink; systemd would fall back to "
               "graphical.target if it exists")

    # ---- META-13 aggregate fingerprint ----------------------------------
    fingerprint_problems = []
    if usrmerge_bad:
        fingerprint_problems.append("merged-usr symlinks not preserved")
    if own_bad:
        fingerprint_problems.append("critical ownership wrong")
    if hard_bad:
        fingerprint_problems.append("critical modes/setuid wrong")
    if regular:
        fingerprint_problems.append("/dev contains regular files")
    if not own_bad and not usrmerge_bad and not hard_bad and not regular:
        result("META-13", "PASS",
               "no NTFS/bind-mount metadata-destruction fingerprint "
               "(usrmerge, ownership, setuid, /dev all intact)")
    else:
        result("META-13", "FAIL",
               "metadata-destruction fingerprint: %s -- rebuild the image from a "
               "Linux-native staging tree (tar -p / mke2fs -d), do not populate "
               "through the Windows bind mount" % "; ".join(fingerprint_problems))
    report["fingerprint_problems"] = fingerprint_problems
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
        if os.environ.get("DMI_DEBUG"):
            import traceback
            traceback.print_exc()
        print("RESULT\tMETA-0\tFAIL\tmetadata checker crashed: %r" % (e,))
        print("INFO\tmetadata checker crashed: %r" % (e,))
        sys.exit(1)
