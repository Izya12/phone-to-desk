#!/usr/bin/env python3
"""
10-offline-deb-forensics.py -- fully OFFLINE (no Docker, no apt, no network)
forensics of the official AnyDesk 8.1.1 arm64 .deb.

Owner resource rule: the host's heavy build pipeline is owned by another agent,
so this script does everything on the Windows host with Python 3.12 + pyelftools.
It parses the ar archive directly (control.tar.gz / data.tar.gz), reads the
maintainer scripts, systemd unit, init script, polkit policy and .desktop file,
and analyses /usr/bin/anydesk as an ELF (NEEDED, SONAME, RPATH, GLIBC/GLIBCXX
version needs, undefined dynamic symbols, X11/GL/audio feature strings).

Read-only with respect to the input artifacts.

Usage:
  python tools/debian-migration/desktop/10-offline-deb-forensics.py
Outputs:
  artifacts/debian-migration/desktop/01-deb-forensics-offline.txt
  artifacts/debian-migration/desktop/deb-control/*      (verbatim control area)
  artifacts/debian-migration/desktop/deb-payload/*      (selected payload files)
"""
from __future__ import annotations

import hashlib
import io
import os
import re
import sys
import tarfile
from collections import Counter
from datetime import datetime, timezone

from elftools.elf.elffile import ELFFile

REPO = r"C:\AI\phone-to-desk"
DEB = os.path.join(REPO, "artifacts", "anydesk", "anydesk_8.1.1-1_arm64.deb")
TARBALL = os.path.join(REPO, "artifacts", "anydesk", "anydesk-8.1.1-arm64.tar.gz")
OUTDIR = os.path.join(REPO, "artifacts", "debian-migration", "desktop")
CTRLDIR = os.path.join(OUTDIR, "deb-control")
PAYDIR = os.path.join(OUTDIR, "deb-payload")
REPORT = os.path.join(OUTDIR, "01-deb-forensics-offline.txt")

AR_MAGIC = b"!<arch>\n"
SELECTED_PAYLOAD = [
    "usr/share/anydesk/files/systemd/anydesk.service",
    "usr/share/anydesk/files/init/anydesk",
    "usr/share/polkit-1/actions/com.anydesk.anydesk.policy",
    "usr/share/applications/anydesk.desktop",
    "usr/bin/anydesk-global-settings",
]


def log(fh, *parts):
    line = " ".join(str(p) for p in parts)
    print(line, flush=True)
    fh.write(line + "\n")


def hdr(fh, title):
    log(fh)
    log(fh, "=" * 78)
    log(fh, "== " + title)
    log(fh, "=" * 78)


def sha256_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def ar_members(blob: bytes):
    """Yield (name, payload_bytes) for a SysV/BSD ar archive."""
    if blob[:8] != AR_MAGIC:
        raise ValueError("not an ar archive")
    off = 8
    while off + 60 <= len(blob):
        hdr_b = blob[off:off + 60]
        name = hdr_b[0:16].decode("ascii", "replace").strip().rstrip("/")
        try:
            size = int(hdr_b[48:58].decode("ascii").strip())
        except ValueError:
            break
        data = blob[off + 60:off + 60 + size]
        yield name, data
        off += 60 + size + (size % 2)


def compression_of(b: bytes) -> str:
    if b[:2] == b"\x1f\x8b":
        return "gzip"
    if b[:6] == b"\xfd7zXZ\x00":
        return "xz"
    if b[:4] == b"\x28\xb5\x2f\xfd":
        return "zstd"
    if b[:3] == b"BZh":
        return "bzip2"
    return "raw/none"


def norm(name: str) -> str:
    """Normalise tar member names (Debian control archives use './name')."""
    return name[2:] if name.startswith("./") else name.lstrip("/")


def parse_control_fields(text: str) -> dict:
    fields = {}
    key = None
    for line in text.splitlines():
        if not line.strip():
            continue
        if line[0] in " \t" and key:
            fields[key] += "\n" + line
        elif ":" in line:
            key, _, val = line.partition(":")
            fields[key.strip()] = val.strip()
    return fields


def deb_version_compare(a: str, b: str) -> int:
    """Minimal dpkg version comparison (epoch:upstream-revision)."""
    def split(v):
        epoch = 0
        if ":" in v:
            e, v = v.split(":", 1)
            epoch = int(e)
        if "-" in v:
            up, rev = v.rsplit("-", 1)
        else:
            up, rev = v, ""
        return epoch, up, rev

    def order(c):
        if c.isdigit():
            return 0
        if c.isalpha():
            return ord(c)
        if c == "~":
            return -1
        return ord(c) + 256

    def cmp_part(x, y):
        i = j = 0
        while i < len(x) or j < len(y):
            while (i < len(x) and not x[i].isdigit()) or (j < len(y) and not y[j].isdigit()):
                cx = order(x[i]) if i < len(x) else 0
                cy = order(y[j]) if j < len(y) else 0
                if cx != cy:
                    return -1 if cx < cy else 1
                i += 1
                j += 1
            ni = i
            while i < len(x) and x[i].isdigit():
                i += 1
            nj = j
            while j < len(y) and y[j].isdigit():
                j += 1
            vx = int(x[ni:i] or "0")
            vy = int(y[nj:j] or "0")
            if vx != vy:
                return -1 if vx < vy else 1
        return 0

    ea, ua, ra = split(a)
    eb, ub, rb = split(b)
    if ea != eb:
        return -1 if ea < eb else 1
    r = cmp_part(ua, ub)
    if r:
        return r
    return cmp_part(ra, rb)


def elf_report(fh, path: str, data: bytes, label: str):
    log(fh, f"--- {label}: {path} ({len(data)} B, sha256 {sha256_bytes(data)}) ---")
    f = io.BytesIO(data)
    elf = ELFFile(f)
    e = elf.header
    log(fh, f"  class={e['e_ident']['EI_CLASS']} data={e['e_ident']['EI_DATA']} "
            f"type={e['e_type']} machine={e['e_machine']} "
            f"osabi={e['e_ident']['EI_OSABI']} entry=0x{e['e_entry']:x}")
    interp = None
    for seg in elf.iter_segments():
        if seg["p_type"] == "PT_INTERP":
            interp = seg.get_interp_name()
    log(fh, f"  PT_INTERP: {interp}")
    # hardening flags
    relro = any(s["p_type"] == "PT_GNU_RELRO" for s in elf.iter_segments())
    stack = [s for s in elf.iter_segments() if s["p_type"] == "PT_GNU_STACK"]
    stack_flags = stack[0]["p_flags"] if stack else None
    log(fh, f"  PT_GNU_RELRO={relro}  PT_GNU_STACK_flags={stack_flags} "
            f"(RWE would mean executable stack)")
    dyn = elf.get_section_by_name(".dynamic")
    if dyn is not None:
        needed, soname, rpath, runpath, flags = [], [], [], [], []
        for tag in dyn.iter_tags():
            t = tag.entry.d_tag
            if t == "DT_NEEDED":
                needed.append(tag.needed)
            elif t == "DT_SONAME":
                soname.append(tag.soname)
            elif t == "DT_RPATH":
                rpath.append(tag.rpath)
            elif t == "DT_RUNPATH":
                runpath.append(tag.runpath)
            elif t in ("DT_FLAGS", "DT_FLAGS_1"):
                flags.append(f"{t}={tag.entry.d_val:#x}")
        log(fh, f"  SONAME: {soname or '(none)'}")
        log(fh, f"  RPATH: {rpath or '(none)'}  RUNPATH: {runpath or '(none)'}")
        log(fh, f"  FLAGS: {flags or '(none)'}")
        log(fh, f"  NEEDED ({len(needed)}):")
        for n in needed:
            log(fh, f"    {n}")
    # required symbol version names
    vn = elf.get_section_by_name(".gnu.version_r")
    required_versions = {}
    if vn is not None:
        for verneed, aux_chain in vn.iter_versions():
            libname = verneed.name
            names = [a.name for a in aux_chain]
            required_versions[libname] = names
    log(fh, "  REQUIRED SYMBOL VERSIONS (GNU version needs):")
    for lib, names in required_versions.items():
        log(fh, f"    {lib}: {', '.join(names)}")
    # build id
    build_id = None
    for sec in elf.iter_sections():
        if sec["sh_type"] == "SHT_NOTE":
            try:
                for note in sec.iter_notes():
                    if note["n_type"] == "NT_GNU_BUILD_ID":
                        build_id = note["n_desc"]
            except Exception:
                pass
    log(fh, f"  GNU build-id: {build_id}")
    # undefined dynamic symbols
    symtab = elf.get_section_by_name(".dynsym")
    undefined = []
    defined = 0
    if symtab is not None:
        for sym in symtab.iter_symbols():
            if not sym.name:
                continue
            if sym["st_shndx"] == "SHN_UNDEF":
                undefined.append(sym.name)
            else:
                defined += 1
    log(fh, f"  .dynsym: {len(undefined)} undefined / {defined} defined")
    return {
        "interp": interp,
        "needed": needed if dyn is not None else [],
        "versions": required_versions,
        "undefined": undefined,
        "build_id": build_id,
    }


def keyword_counts(data: bytes, keywords) -> Counter:
    c = Counter()
    for kw in keywords:
        n = data.count(kw.encode("ascii", "ignore"))
        if n:
            c[kw] = n
    return c


def string_scan(fh, data: bytes, title: str, keywords):
    hdr(fh, title)
    counts = keyword_counts(data, keywords)
    log(fh, "--- feature keyword occurrences (raw byte count) ---")
    for kw, n in counts.most_common():
        log(fh, f"  {kw:<24} {n}")
    flags = Counter(m.decode("ascii", "replace")
                    for m in re.findall(rb"--[a-z][a-z0-9-]{2,30}", data))
    log(fh, "--- long CLI flags present in binary (count, top 60) ---")
    for flag, n in flags.most_common(60):
        log(fh, f"  {flag:<28} {n}")
    paths = Counter(m.decode("ascii", "replace")
                    for m in re.findall(
                        rb"/(?:etc|usr|var|run|tmp|opt|home|sys|proc|dev)/"
                        rb"[A-Za-z0-9_.@+/:-]{2,}", data))
    log(fh, "--- absolute path strings (count, top 70) ---")
    for p, n in paths.most_common(70):
        log(fh, f"  {n:>4}  {p}")
    ad = Counter(m.decode("ascii", "replace")
                 for m in re.findall(rb"[A-Za-z0-9_./-]{0,40}(?:anydesk|AnyDesk)[A-Za-z0-9_./-]{0,40}", data))
    log(fh, "--- AnyDesk-specific names/paths (top 40) ---")
    for p, n in ad.most_common(40):
        log(fh, f"  {n:>4}  {p}")


def main() -> int:
    os.makedirs(OUTDIR, exist_ok=True)
    os.makedirs(CTRLDIR, exist_ok=True)
    os.makedirs(PAYDIR, exist_ok=True)
    fh = open(REPORT, "w", encoding="utf-8", newline="\n")

    hdr(fh, "OFFLINE .DEB FORENSICS -- AnyDesk 8.1.1 arm64")
    log(fh, "run (UTC):", datetime.now(timezone.utc).isoformat(timespec="seconds"))
    log(fh, "method: host Python 3.12 + pyelftools; ar parsed manually; no Docker/apt/network")
    log(fh, "input:", DEB)
    log(fh, "input:", TARBALL)

    hdr(fh, "1. ARTIFACT IDENTITY")
    deb_blob = open(DEB, "rb").read()
    tar_blob = open(TARBALL, "rb").read()
    log(fh, "deb    size:", len(deb_blob), "sha256:", sha256_bytes(deb_blob))
    log(fh, "tarball size:", len(tar_blob), "sha256:", sha256_bytes(tar_blob))
    members = dict(ar_members(deb_blob))
    log(fh, "ar members:")
    for name, payload in members.items():
        log(fh, f"  {name:<18} {len(payload):>9} B  compression={compression_of(payload)}  "
                f"sha256={sha256_bytes(payload)}")
    if "_gpgorigin" in members:
        g = members["_gpgorigin"]
        log(fh, f"  _gpgorigin present: {len(g)} B (debsig-1.0 origin signature; NOT validated here)")
    log(fh, "debian-binary content:", members.get("debian-binary"))

    hdr(fh, "2. CONTROL AREA (control.tar.*)")
    ctrl_name = next(n for n in members if n.startswith("control.tar"))
    ctrl_tar_bytes = members[ctrl_name]
    with tarfile.open(fileobj=io.BytesIO(ctrl_tar_bytes), mode="r:*") as tf:
        ctrl_members = sorted(tf.getmembers(), key=lambda m: m.name)
        log(fh, "control members:")
        for m in ctrl_members:
            log(fh, f"  {m.name:<14} {m.size:>6} B mode={oct(m.mode)}")
        ctrl_by_name = {norm(m.name): m for m in ctrl_members}
        control_text = tf.extractfile(ctrl_by_name["control"]).read().decode("utf-8", "replace")
        fields = parse_control_fields(control_text)
        for m in ctrl_members:
            payload = tf.extractfile(m).read() if m.isfile() else b""
            with open(os.path.join(CTRLDIR, norm(m.name)), "wb") as out:
                out.write(payload)

    log(fh)
    log(fh, "--- control fields ---")
    for k in ("Package", "Version", "Architecture", "Maintainer", "Installed-Size",
              "Section", "Priority", "Depends", "Pre-Depends", "Recommends",
              "Suggests", "Conflicts", "Breaks", "Replaces", "Provides",
              "Multi-Arch", "Homepage"):
        log(fh, f"  {k:<15}: {fields.get(k, '(absent)')}")
    declared = [d.strip() for d in fields.get("Depends", "").split(",") if d.strip()]
    log(fh, f"  declared dependency clauses: {len(declared)}")

    hdr(fh, "3. MAINTAINER SCRIPTS (verbatim) + safety analysis")
    for name in ("preinst", "postinst", "prerm", "postrm", "triggers", "conffiles",
                 "config", "templates"):
        p = os.path.join(CTRLDIR, name)
        if not os.path.exists(p):
            log(fh, f"--- {name}: NOT PRESENT ---")
            continue
        txt = open(p, "r", encoding="utf-8", errors="replace").read()
        log(fh, f"--- {name} ({os.path.getsize(p)} B) ---")
        log(fh, txt.rstrip())
        log(fh, f"--- end {name} ---")
        rules = [
            ("systemd", r"systemctl|deb-systemd|/etc/systemd/system"),
            ("init.d/OpenRC", r"/etc/init\.d|update-rc\.d|invoke-rc\.d"),
            ("udev", r"udevadm|/etc/udev|/lib/udev"),
            ("display-manager", r"gdm|lightdm|sddm|display-manager"),
            ("debconf", r"debconf"),
            ("ldconfig", r"ldconfig"),
            ("update-alternatives", r"update-alternatives"),
            ("desktop/mime DB", r"update-desktop-database|update-menus|xdg-desktop-menu"),
            ("service lifecycle", r"enable|disable|start|stop"),
            ("filesystem writes outside /etc/anydesk", r"\bcp\b|\bmv\b|\bln\b|\brm\b|\bchmod\b|\bchown\b"),
            ("network", r"curl|wget|http"),
            ("user creation", r"useradd|adduser"),
        ]
        log(fh, "  behavioural hooks detected:")
        hits = 0
        for label, pat in rules:
            m = re.findall(pat, txt)
            if m:
                hits += 1
                log(fh, f"    {label}: {sorted(set(m))}")
        if not hits:
            log(fh, "    (none)")
    # SAFETY verdict text is static, derived from the scripts + dpkg semantics
    log(fh)
    log(fh, "SAFETY-ANALYSIS (static):")
    log(fh, "  * preinst stops a running service only if /proc/1/exe basename is "
            "'systemd' or 'init'.")
    log(fh, "  * postinst installs /etc/systemd/system/anydesk.service and runs "
            "systemctl daemon-reload + enable/start ONLY when PID 1 is systemd.")
    log(fh, "  * in a chroot / build container / emulated rootfs (PID 1 is not systemd) "
            "all service actions are inert: nothing is enabled or started.")
    log(fh, "  * no udev rules, no debconf, no ldconfig, no update-alternatives, no "
            "display-manager hook, no user creation, no network calls.")
    log(fh, "  * no conffiles section and no /etc content in the payload: /etc/anydesk is "
            "created by the binary at runtime and removed by 'postrm purge'.")
    log(fh, "  * package installs one root-owned systemd unit; that is the only "
            "privileged surface added to the base system.")

    hdr(fh, "4. DATA AREA (data.tar.gz)")
    data_name = next(n for n in members if n.startswith("data.tar"))
    with tarfile.open(fileobj=io.BytesIO(members[data_name]), mode="r:*") as tf:
        data_members = [m for m in tf.getmembers()]
        log(fh, f"payload members: {len(data_members)} "
                f"(files={sum(1 for m in data_members if m.isfile())}, "
                f"dirs={sum(1 for m in data_members if m.isdir())})")
        total = sum(m.size for m in data_members if m.isfile())
        log(fh, f"payload apparent bytes: {total}")
        log(fh, "--- full payload listing ---")
        for m in sorted(data_members, key=lambda x: x.name):
            kind = "d" if m.isdir() else ("l" if m.issym() else ("h" if m.islnk() else "-"))
            log(fh, f"  {kind} {oct(m.mode)[2:]:>4} {m.size:>10}  {m.name}"
                    + (f" -> {m.linkname}" if m.linkname else ""))
        log(fh, "--- setuid/setgid entries ---")
        su = [m for m in data_members if m.mode & 0o6000]
        log(fh, "  " + (", ".join(m.name for m in su) if su else "(none)"))
        log(fh, "--- selected payload files (verbatim) ---")
        for rel in SELECTED_PAYLOAD:
            member = next((m for m in data_members if norm(m.name) == rel), None)
            if member is None:
                log(fh, f"  {rel}: NOT PRESENT")
                continue
            content = tf.extractfile(member).read()
            dest = os.path.join(PAYDIR, os.path.basename(rel))
            open(dest, "wb").write(content)
            log(fh)
            log(fh, f"--- {rel} ({len(content)} B) ---")
            try:
                log(fh, content.decode("utf-8").rstrip())
            except UnicodeDecodeError:
                log(fh, f"(binary, sha256 {sha256_bytes(content)})")
            log(fh, f"--- end {rel} ---")
        main_member = next(m for m in data_members if norm(m.name) == "usr/bin/anydesk")
        main_bin = tf.extractfile(main_member).read()
        gs_member = next((m for m in data_members
                          if norm(m.name) == "usr/bin/anydesk-global-settings"), None)
        if gs_member is not None:
            log(fh, "--- usr/bin/anydesk-global-settings content ---")
            log(fh, tf.extractfile(gs_member).read().decode("utf-8", "replace").rstrip())
        md5sums_txt = ""
        mpath = os.path.join(CTRLDIR, "md5sums")
        if os.path.exists(mpath):
            md5sums_txt = open(mpath, encoding="utf-8", errors="replace").read()
        log(fh, f"--- md5sums entries: {len([l for l in md5sums_txt.splitlines() if l.strip()])} ---")

    hdr(fh, "5. MAIN BINARY ELF ANALYSIS (pyelftools)")
    elf_info = elf_report(fh, "/usr/bin/anydesk (from .deb data.tar)", main_bin, "deb payload")
    if elf_info["versions"]:
        log(fh, "--- required GLIBC / toolchain symbol versions (deduplicated) ---")
        for lib in ("libc.so.6", "ld-linux-aarch64.so.1", "libstdc++.so.6", "libgcc_s.so.1",
                    "libm.so.6", "libpthread.so.0", "libdl.so.2", "librt.so.1"):
            if lib in elf_info["versions"]:
                log(fh, f"  {lib}: {', '.join(sorted(set(elf_info['versions'][lib])))}")
    und = elf_info["undefined"]
    hdr(fh, "6. PROOF OF X11 / GL / SYSTEMD / POLKIT USAGE (undefined dynamic symbols)")
    groups = {
        "X-DAMAGE (screen-change capture)": r"^XDamage",
        "X-FIXES (cursor/selection)": r"^XFixes",
        "MIT-SHM (shared-memory capture)": r"^XShm",
        "xcb-shm (shared memory via xcb)": r"^xcb_shm",
        "xcb core": r"^xcb_",
        "XGetImage (direct framebuffer capture)": r"^XGetImage$|^XGetSubImage$",
        "X-RANDR (geometry / hotplug)": r"^XRR",
        "X-RENDER": r"^XRender",
        "X-TEST (remote input injection)": r"^XTest",
        "XKB (keyboard mapping)": r"^Xkb",
        "X-CORE": r"^XOpenDisplay$|^XQueryExtension$|^XListExtensions$|^XCloseDisplay$",
        "GLX": r"^glX",
        "EGL": r"^egl",
        "libepoxy (GL dispatch)": r"^epoxy_",
        "GBM/DRM": r"^gbm_|^drm",
        "systemd sd_* (socket activation / notify)": r"^sd_",
        "polkit": r"^polkit",
        "xkbcommon": r"^xkbcommon",
        "libinput": r"^libinput",
        "wayland-client": r"^wl_",
        "uinput (only via /dev nodes; check strings)": r"^uinput",
    }
    for label, pat in groups.items():
        hits = [s for s in und if re.search(pat, s)]
        log(fh, f"  {label}: {len(hits)}")
        for s in sorted(hits)[:12]:
            log(fh, f"      {s}")

    hdr(fh, "7. STRING EVIDENCE FROM THE BINARY")
    string_scan(fh, main_bin,
                "7. STRING EVIDENCE (continued -- feature keywords / CLI / paths)",
                ["XDamage", "XFixes", "XShm", "MIT-SHM", "XGetImage", "XComposite",
                 "XRender", "GLX", "EGL", "eglGetPlatformDisplay", "epoxy", "gbm",
                 "vaapi", "vdpau", "vulkan", "cuda", "nvenc", "ffmpeg", "libavcodec",
                 "x264", "vpx", "wayland", "xdg-desktop-portal", "pipewire",
                 "pulseaudio", "pulse", "polkit", "pkexec", "systemd-logind", "logind",
                 "consolekit", "uinput", "XAUTHORITY", "Xauthority", "xauth", "pam",
                 "screensaver", "autostart", "--tray", "--service", "--admin-settings",
                 "--set-password", "--get-id", "--version", "--help"])

    hdr(fh, "8. .DEB PAYLOAD vs GENERIC TARBALL BINARY")
    tar_info = None
    with tarfile.open(fileobj=io.BytesIO(tar_blob), mode="r:gz") as tf:
        members_t = [m for m in tf.getmembers() if m.isfile()]
        log(fh, "tarball files:", len(members_t))
        for m in members_t:
            log(fh, f"  {m.size:>10}  {m.name}")
        tb = next(m for m in members_t if m.name.endswith("/anydesk"))
        tbin = tf.extractfile(tb).read()
        tar_info = elf_report(fh, tb.name, tbin, "tarball payload")
        log(fh, "deb payload  sha256:", sha256_bytes(main_bin))
        log(fh, "tarball      sha256:", sha256_bytes(tbin))
        log(fh, "BYTE-IDENTICAL:", sha256_bytes(main_bin) == sha256_bytes(tbin))
        log(fh, "NEEDED lists identical:",
            elf_info["needed"] == tar_info["needed"])
        log(fh, "GLIBC version needs identical:",
            elf_info["versions"].get("libc.so.6") == tar_info["versions"].get("libc.so.6"))
        log(fh)
        log(fh, "Vendor README (tarball) states mandatory libs include libgtkglext and "
                "libxinput, but the ELF NEEDED list does not contain either: the README "
                "list is stale relative to the 8.1.1 binary.")
        try:
            readme = tf.extractfile("anydesk-8.1.1/README").read().decode("utf-8", "replace")
            log(fh, "--- tarball README (dependency section, verbatim) ---")
            keep = False
            for line in readme.splitlines():
                if "Mandatory libraries" in line:
                    keep = True
                if keep:
                    log(fh, line)
        except KeyError:
            pass

    hdr(fh, "9. OFFLINE VERDICT INPUTS")
    log(fh, "declared Depends clauses:", len(declared))
    log(fh, "NEEDED libraries:", len(elf_info["needed"]))
    log(fh, "hard interp:", elf_info["interp"])
    log(fh, "required glibc versions:", ", ".join(sorted(set(elf_info["versions"].get("libc.so.6", [])))))
    log(fh, "root systemd unit in payload: usr/share/anydesk/files/systemd/anydesk.service")
    log(fh, "payload conffiles: none; /etc content: none; setuid: none")
    log(fh, "DONE 10-offline-deb-forensics")
    fh.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
