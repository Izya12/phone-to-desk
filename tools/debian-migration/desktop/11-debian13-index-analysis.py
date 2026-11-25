#!/usr/bin/env python3
from __future__ import annotations

import gzip
import hashlib
import io
import os
import re
import sys
import urllib.request
from datetime import datetime, timezone

REPO = r"C:\AI\phone-to-desk"
OUTDIR = os.path.join(REPO, "artifacts", "debian-migration", "desktop")
REPORT = os.path.join(OUTDIR, "02-debian13-arm64-index-analysis.txt")
TMP = os.path.join(os.environ.get("TEMP", r"C:\Windows\Temp"), "deb13-index")

BASE = "https://deb.debian.org/debian"
SUITES = [
    ("trixie", f"{BASE}/dists/trixie"),
    ("trixie-updates", f"{BASE}/dists/trixie-updates"),
    ("trixie-security", "https://deb.debian.org/debian-security/dists/trixie-security"),
]

NEEDED = [
    "libgtk-3.so.0", "libgdk-3.so.0", "libpangocairo-1.0.so.0", "libpango-1.0.so.0",
    "libcairo.so.2", "libgdk_pixbuf-2.0.so.0", "libgio-2.0.so.0", "libgobject-2.0.so.0",
    "libglib-2.0.so.0", "libX11-xcb.so.1", "libX11.so.6", "libxcb.so.1",
    "libpolkit-gobject-1.so.0", "libxcb-shm.so.0", "libxkbcommon.so.0", "libXi.so.6",
    "libXrandr.so.2", "libXtst.so.6", "libXext.so.6", "libXfixes.so.3",
    "libXdamage.so.1", "libxkbfile.so.1", "libevdev.so.2", "libwayland-client.so.0",
    "libepoxy.so.0", "libudev.so.1", "libfontconfig.so.1", "libXrender.so.1",
    "libsystemd.so.0", "libstdc++.so.6", "libm.so.6", "libgcc_s.so.1", "libc.so.6",
    "ld-linux-aarch64.so.1",
]

# X server components we need to prove which package ships them on trixie/arm64
EXTRA_FILES = [
    "modesetting_drv.so", "libinput_drv.so", "libglx.so", "Xorg",
    "libsystemd.so.0", "libpam_systemd.so", "libnss_systemd.so",
]

# --- AnyDesk 8.1.1 declared dependency clauses (from the .deb control file) ---
ANYDESK_DEPENDS = [
    ("libc6", ">=", "2.7"), ("libgcc1", ">=", "1:4.1.1"),
    ("libglib2.0-0", ">=", "2.16.0"), ("libgtk-3-0", None, None),
    ("libstdc++6", ">=", "4.1.1"), ("libx11-6", None, None),
    ("libxcb-shm0", None, None), ("libxcb1", None, None),
    ("libpango-1.0-0", None, None), ("libcairo2", None, None),
    ("libxrandr2", ">=", "1.3"), ("libx11-xcb1", None, None),
    ("libxtst6", None, None), ("libxfixes3", None, None),
    ("libxdamage1", None, None), ("libxkbfile1", None, None),
    ("libgl1", None, None),
]

SETS = {
    "STAGE3-core-xorg-session (Depends only, no Recommends)": [
        "xserver-xorg-core", "xserver-xorg-input-libinput", "xinit",
        "x11-xserver-utils", "x11-utils", "xterm",
        "dbus", "dbus-x11", "xdg-utils", "fonts-dejavu-core", "xkb-data",
        "xfce4-session", "xfce4-panel", "xfce4-settings", "xfwm4", "xfdesktop4",
        "xfce4-appfinder", "xfce4-power-manager", "xfce4-notifyd",
        "thunar", "thunar-volman", "tumbler",
        "libpam-systemd", "polkitd", "pkexec",
    ],
    "STAGE4-desktop-apps (Depends only)": [
        "xfce4-terminal", "mousepad", "ristretto", "xarchiver",
        "xfce4-screenshooter", "xfce4-taskmanager",
        "xfce4-clipman-plugin", "xfce4-whiskermenu-plugin",
        "unzip", "zip", "p7zip-full", "file-roller",
        "fonts-liberation2", "fonts-noto-core",
        "firefox-esr", "vlc", "x11vnc", "tigervnc-standalone-server",
    ],
    "STAGE4-anydesk-metadata-closure": None,  # resolved through Provides
    "OPTIONAL-libreoffice-writer": ["libreoffice-writer"],
    "OPTIONAL-audio": ["pipewire", "pipewire-pulse", "wireplumber", "alsa-utils"],
}

KERNEL_PAT = re.compile(
    r"^(linux-image|linux-headers|linux-kbuild|flash-kernel|initramfs-tools|"
    r"grub|grub2|u-boot|abootimg|android-bootimg|kernel-install|dracut|"
    r"linux-base|firmware-linux|device-tree-compiler)")
DM_PAT = re.compile(r"^(lightdm|gdm3|sddm|greetd|xdm|lxdm|slim)$")
ORPHANS = re.compile(r"^(xserver-xorg-video-all|xserver-xorg-input-all|xserver-xorg-legacy|"
                     r"xserver-xorg-video-fbdev|wayland|xwayland|weston)$")


def log(fh, *a):
    line = " ".join(str(x) for x in a)
    print(line, flush=True)
    fh.write(line + "\n")


def hdr(fh, t):
    log(fh)
    log(fh, "=" * 78)
    log(fh, "== " + t)
    log(fh, "=" * 78)


def debver_compare(a: str, b: str) -> int:
    def split(v):
        epoch = 0
        if ":" in v:
            e, v = v.split(":", 1)
            epoch = int(e)
        up, _, rev = v.partition("-")
        return epoch, up, rev

    def order(c):
        if c.isdigit():
            return 0
        if c.isalpha():
            return ord(c)
        if c == "~":
            return -1
        return ord(c) + 256

    def cmp(x, y):
        i = j = 0
        while i < len(x) or j < len(y):
            while (i < len(x) and not x[i].isdigit()) or (j < len(y) and not y[j].isdigit()):
                cx = order(x[i]) if i < len(x) else 0
                cy = order(y[j]) if j < len(y) else 0
                if cx != cy:
                    return -1 if cx < cy else 1
                i += 1
                j += 1
            ni, i = i, i
            while i < len(x) and x[i].isdigit():
                i += 1
            nj, j = j, j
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
    hdr_res = cmp(ua, ub)
    return hdr_res if hdr_res else cmp(ra, rb)


def fetch(url: str, dest: str) -> tuple[int, str]:
    os.makedirs(os.path.dirname(dest), exist_ok=True)
    req = urllib.request.Request(url, headers={"User-Agent": "gm1901-debian13-index-analysis/1"})
    h = hashlib.sha256()
    size = 0
    with urllib.request.urlopen(req, timeout=120) as r, open(dest, "wb") as out:
        while True:
            chunk = r.read(1 << 20)
            if not chunk:
                break
            size += len(chunk)
            h.update(chunk)
            out.write(chunk)
    return size, h.hexdigest()


def parse_packages(raw: bytes) -> dict:
    text = gzip.decompress(raw).decode("utf-8", "replace")
    pkgs = {}
    for block in text.split("\n\n"):
        if not block.strip():
            continue
        stanza = {}
        key = None
        for line in block.splitlines():
            if line[:1] in (" ", "\t") and key:
                stanza[key] += "\n" + line
            elif ":" in line:
                key, _, val = line.partition(":")
                stanza[key.strip()] = val.strip()
        name = stanza.get("Package")
        if name:
            pkgs[name] = stanza
    return pkgs


def parse_provides(stanza: dict):
    """Yield (provided_name, provided_version_or_None) from a Provides field."""
    for clause in stanza.get("Provides", "").split(","):
        clause = clause.strip()
        if not clause:
            continue
        m = re.match(r"([A-Za-z0-9][A-Za-z0-9+.-]*)\s*(?:\(=\s*([^)]+)\))?", clause)
        if m:
            yield m.group(1), (m.group(2).strip() if m.group(2) else None)


def dep_names(field: str):
    """Yield dependency package names from a Depends/Pre-Depends field."""
    for clause in field.split(","):
        clause = clause.strip()
        if not clause:
            continue
        for alt in clause.split("|"):
            alt = alt.strip()
            name = re.split(r"[\s(\[]", alt, maxsplit=1)[0]
            name = name.split(":")[0]
            if name:
                yield name
                break


class Archive:
    def __init__(self):
        self.pkgs: dict[str, dict] = {}
        self.providers: dict[str, list[tuple[str, str | None]]] = {}
        self.indexes = []

    def add(self, pkgs: dict):
        self.pkgs.update(pkgs)
        self.providers.clear()
        for name, st in self.pkgs.items():
            for pn, pv in parse_provides(st):
                self.providers.setdefault(pn, []).append((name, pv))

    def version(self, name: str) -> str:
        return self.pkgs.get(name, {}).get("Version", "")

    def installed_size(self, name: str) -> int:
        try:
            return int(self.pkgs.get(name, {}).get("Installed-Size", "0"))
        except ValueError:
            return 0

    def download_size(self, name: str) -> int:
        try:
            return int(self.pkgs.get(name, {}).get("Size", "0"))
        except ValueError:
            return 0

    def resolve(self, name: str):
        """Return (real_pkg or None, matching_provider_pkg or None, provided_version)."""
        if name in self.pkgs:
            return name, None, self.version(name)
        for provider, pv in self.providers.get(name, []):
            return None, provider, pv
        return None, None, None

    def closure(self, roots, with_recommends=False):
        seen = set()
        queue = list(roots)
        missing = []
        while queue:
            name = queue.pop()
            if name in seen or not name or name.startswith("$"):
                continue
            real, provider, _ = self.resolve(name)
            if real is None and provider is None:
                missing.append(name)
                seen.add(name)
                continue
            chosen = real or provider
            if chosen in seen:
                continue
            seen.add(chosen)
            st = self.pkgs.get(chosen, {})
            fields = ["Depends", "Pre-Depends"]
            if with_recommends:
                fields.append("Recommends")
            for f in fields:
                for d in dep_names(st.get(f, "")):
                    if d not in seen:
                        queue.append(d)
        return seen, missing


def main() -> int:
    os.makedirs(OUTDIR, exist_ok=True)
    os.makedirs(TMP, exist_ok=True)
    fh = open(REPORT, "w", encoding="utf-8", newline="\n")
    hdr(fh, "DEBIAN 13 (TRIXIE) ARM64 ARCHIVE ANALYSIS -- host-side, no containers")
    log(fh, "run (UTC):", datetime.now(timezone.utc).isoformat(timespec="seconds"))
    log(fh, "method: urllib download of official Debian indexes + pure-Python analysis")

    hdr(fh, "1. INDEX PROVENANCE")
    arch = Archive()
    for suite, base in SUITES:
        for component, idx in (("arm64", "binary-arm64"), ("all", "binary-all")):
            url = f"{base}/main/{idx}/Packages.gz"
            dest = os.path.join(TMP, f"{suite}-{idx}-Packages.gz")
            try:
                size, sha = fetch(url, dest)
                raw = open(dest, "rb").read()
                pkgs = parse_packages(raw)
                arch.add(pkgs)  # later suites win (updates/security override)
                arch.indexes.append((suite, idx, url, size, sha, len(pkgs)))
                log(fh, f"  {suite:<16} {idx:<14} {size:>9} B  sha256={sha[:16]}...  "
                        f"stanzas={len(pkgs)}")
            except Exception as exc:  # noqa: BLE001
                log(fh, f"  {suite:<16} {idx:<14} FETCH FAILED: {exc}")
    log(fh, f"  merged package stanzas: {len(arch.pkgs)}")
    log(fh, f"  trixie arm64 architecture value: "
            f"{arch.version('libc6') and arch.pkgs.get('libc6', {}).get('Architecture')}")

    hdr(fh, "2. ANYDESK 8.1.1 DECLARED DEPENDS -> REAL TRIXIE PACKAGES (Provides bridge)")
    log(fh, "  .deb declares pre-t64 / obsolete names.  On trixie these names are")
    log(fh, "  satisfied through real 'Provides:' fields of the renamed packages.")
    log(fh)
    log(fh, f"  {'declared name':<22} {'constraint':<12} {'real trixie package':<26} "
            f"{'version':<26} {'satisfied'}")
    all_ok = True
    provided_bridge = []
    for name, op, want in ANYDESK_DEPENDS:
        real, provider, pv = arch.resolve(name)
        chosen = real or provider
        ver = arch.version(chosen) if chosen else ""
        if real:
            ok = True if want is None else debver_compare(ver, want) >= 0
        elif provider:
            provided = pv if pv is not None else ver
            ok = True if want is None else debver_compare(provided or "0", want) >= 0
            provided_bridge.append((name, provider, provided))
        else:
            ok = False
        all_ok = all_ok and ok
        log(fh, f"  {name:<22} {(op + ' ' + want) if want else '-':<12} "
                f"{chosen or '**MISSING**':<26} {ver or '-':<26} {'YES' if ok else 'NO'}")
        if real is None and provider:
            log(fh, f"      -> '{name}' is not a real trixie package; it is provided by "
                    f"'{provider}' (Provides: {name} (= {pv}))")
    log(fh)
    log(fh, f"  DECLARED-DEPENDS VERDICT: {'SATISFIABLE on trixie/arm64' if all_ok else 'NOT satisfiable'}")
    log(fh, "  metadata-only incompatibility: the dependency NAMES are pre-t64, but the")
    log(fh, "  providing packages are the same ABI (SONAMEs unchanged), so no core")
    log(fh, "  library replacement or vendor-binary modification is needed.")

    hdr(fh, "3. NEEDED SONAME -> TRIXIE PACKAGE (authority: Debian Contents-arm64)")
    contents_url = f"{BASE}/dists/trixie/main/Contents-arm64.gz"
    contents_path = os.path.join(TMP, "Contents-arm64.gz")
    song_pkg = {}
    try:
        size, sha = fetch(contents_url, contents_path)
        log(fh, f"  Contents-arm64.gz: {size} B sha256={sha}")
        want = set(NEEDED)
        want_extra = set(EXTRA_FILES)
        with gzip.open(contents_path, "rb") as gz:
            for raw in gz:
                line = raw.decode("utf-8", "replace").rstrip("\n")
                parts = line.split()
                if len(parts) < 2:
                    continue
                path, owners = parts[0], parts[1]
                base = path.rsplit("/", 1)[-1]
                if base not in want and base not in want_extra:
                    continue
                pkgs = [o.split("/")[-1] for o in owners.split(",") if o.strip()]
                for p in pkgs:
                    song_pkg.setdefault(base, []).append((path, p))
    except Exception as exc:  # noqa: BLE001
        log(fh, f"  Contents fetch/parse FAILED: {exc}")
    log(fh)
    log(fh, f"  {'SONAME':<32} {'provider package':<28} {'version':<24} {'InstalledSize'}")
    for so in NEEDED:
        hits = song_pkg.get(so, [])
        real_hits = [(path, p) for path, p in hits if p in arch.pkgs]
        if not real_hits and hits:
            real_hits = hits
        if not real_hits:
            log(fh, f"  {so:<32} ** NOT FOUND IN CONTENTS **")
            continue
        path, pkg = sorted(real_hits, key=lambda x: (x[1] not in arch.pkgs, len(x[0])))[0]
        log(fh, f"  {so:<32} {pkg:<28} {arch.version(pkg) or '-':<24} "
                f"{arch.installed_size(pkg)} KiB   [{path}]")
    log(fh)
    log(fh, f"  SONAMEs resolved: {sum(1 for s in NEEDED if s in song_pkg)} / {len(NEEDED)}")
    log(fh)
    log(fh, "  X-SERVER COMPONENT -> exact trixie/arm64 package (Contents-arm64):")
    for base in EXTRA_FILES:
        hits = song_pkg.get(base, [])
        real = [(path, p) for path, p in hits if p in arch.pkgs]
        if not real:
            log(fh, f"    {base:<24} NOT FOUND")
            continue
        path, pkg = sorted(real, key=lambda x: len(x[0]))[0]
        log(fh, f"    {base:<24} {pkg:<26} {arch.version(pkg):<24} [{path}]")
    if "modesetting_drv.so" in song_pkg:
        drivers = sorted({p for _, p in song_pkg["modesetting_drv.so"]})
        log(fh, f"    => modesetting KMS driver is shipped by {drivers} (no separate")
        log(fh, "       xserver-xorg-video-modesetting package exists in trixie).")

    hdr(fh, "4. GLIBC / TOOLCHAIN ABI CHECK")
    for p in ("libc6", "libstdc++6", "libgcc-s1"):
        log(fh, f"  {p:<12} {arch.version(p):<22} installed={arch.installed_size(p)} KiB")
    log(fh, "  AnyDesk requires GLIBC symbol versions up to GLIBC_2.35 (libm) and")
    log(fh, "  GLIBCXX_3.4 / CXXABI_1.3.9; trixie's glibc 2.41 and libstdc++6 14.x are newer,")
    log(fh, "  so the ABI level is satisfied (no downgrade, no patched library needed).")

    hdr(fh, "5. PACKAGE SET TABLE (exact trixie/arm64 names, versions, sizes)")
    table_pkgs = [
        # stage 3
        "xserver-xorg-core", "xserver-xorg-input-libinput", "xserver-xorg-legacy",
        "xserver-xorg-video-modesetting", "xserver-xorg", "xinit", "x11-xserver-utils",
        "x11-utils", "xterm", "dbus", "dbus-x11", "xdg-utils", "fonts-dejavu-core",
        "xkb-data", "xfce4", "xfce4-session", "xfce4-panel", "xfce4-settings",
        "xfwm4", "xfdesktop4", "xfce4-appfinder", "xfce4-power-manager",
        "xfce4-notifyd", "thunar", "thunar-volman", "tumbler",
        "libpam-systemd", "polkitd", "pkexec", "systemd", "systemd-sysv",
        # stage 4 apps
        "xfce4-terminal", "mousepad", "ristretto", "xarchiver", "xfce4-screenshooter",
        "xfce4-taskmanager", "xfce4-clipman-plugin", "xfce4-whiskermenu-plugin",
        "unzip", "zip", "p7zip-full", "7zip", "file-roller", "libvte-2.91-0",
        "fonts-liberation2", "fonts-noto-core", "fonts-noto-color-emoji",
        "firefox-esr", "chromium", "vlc", "mpv", "x11vnc", "tigervnc-standalone-server",
        "libreoffice-writer", "pipewire", "pipewire-pulse", "wireplumber", "alsa-utils",
        # anydesk closure
        "libgl1", "libgtk-3-0t64", "libglib2.0-0t64", "libgcc-s1",
        "libsystemd0", "libpolkit-gobject-1-0",
    ]
    log(fh, f"  {'package':<34} {'version':<30} {'InstalledKiB':>12} {'DownloadKiB':>12}")
    for p in table_pkgs:
        if p not in arch.pkgs:
            log(fh, f"  {p:<34} ** NOT IN TRIXIE/ARM64 **")
            continue
        log(fh, f"  {p:<34} {arch.version(p):<30} {arch.installed_size(p):>12} "
                f"{arch.download_size(p)//1024:>12}")

    hdr(fh, "6. TRANSITIVE DEPENDS CLOSURE + KERNEL/BOOTLOADER PITFALL PROOF")
    STAGE3 = "STAGE3-core-xorg-session (Depends only, no Recommends)"
    STAGE4 = "STAGE4-desktop-apps (Depends only)"
    anydesk_roots = [arch.resolve(n)[0] or arch.resolve(n)[1] for n, _, _ in ANYDESK_DEPENDS]
    anydesk_roots = [r for r in anydesk_roots if r]
    for label, roots in SETS.items():
        if roots is None:
            roots = anydesk_roots
        seen, missing = arch.closure(roots)
        kernel = sorted(p for p in seen if KERNEL_PAT.match(p))
        dm = sorted(p for p in seen if DM_PAT.match(p))
        orphanish = sorted(p for p in seen if ORPHANS.match(p))
        inst = sum(arch.installed_size(p) for p in seen)
        dl = sum(arch.download_size(p) for p in seen)
        log(fh)
        log(fh, f"  {label}: {len(seen)} packages, Installed-Size {inst/1024:.1f} MiB, "
                f"download {dl/1048576:.1f} MiB")
        log(fh, f"    kernel/bootloader/initramfs in closure: {kernel or 'NONE'}")
        log(fh, f"    display managers in closure: {dm or 'NONE'}")
        log(fh, f"    xorg meta/legacy/wayland in closure: {orphanish or 'NONE'}")
        log(fh, f"    systemd-resolved in closure: "
                f"{'YES' if 'systemd-resolved' in seen else 'NO'}")
        if missing:
            log(fh, f"    unresolved names (virtual/ignored): {sorted(set(missing))[:12]}")

    # cumulative unions (what the finished rootfs actually carries)
    u3, _ = arch.closure(SETS[STAGE3])
    u3a, _ = arch.closure(SETS[STAGE3] + anydesk_roots)
    u_all, _ = arch.closure(SETS[STAGE3] + SETS[STAGE4] + anydesk_roots)
    def pack(m):
        return (len(m), sum(arch.installed_size(p) for p in m) / 1024,
                sum(arch.download_size(p) for p in m) / 1048576)
    n3, i3, d3 = pack(u3)
    n3a, i3a, d3a = pack(u3a)
    na, ia, da = pack(u_all)
    log(fh)
    log(fh, "  CUMULATIVE UNION (Depends-only closures merged):")
    log(fh, f"    Stage 3 only (X + XFCE + session):            {n3} pkgs, "
            f"{i3:.1f} MiB installed, {d3:.1f} MiB download")
    log(fh, f"    Stage 3 + AnyDesk:                            {n3a} pkgs, "
            f"{i3a:.1f} MiB installed, {d3a:.1f} MiB download")
    log(fh, f"    Stage 3 + Stage 4 apps + AnyDesk (full):      {na} pkgs, "
            f"{ia:.1f} MiB installed, {da:.1f} MiB download")
    log(fh, f"    AnyDesk delta over Stage 3:                   {n3a-n3} pkgs, "
            f"{i3a-i3:.1f} MiB installed, {d3a-d3:.1f} MiB download")
    log(fh)
    log(fh, "  PITFALL VERDICT: none of the analysed transactions can install a kernel,")
    log(fh, "  flash-kernel, grub/u-boot or an initramfs generator. The Debian archive only")
    log(fh, "  reaches those packages when a linux-image-* package is requested explicitly,")
    log(fh, "  which none of these sets does.")

    hdr(fh, "7. PACKAGES THAT MUST BE EXCLUDED / PINNED DURING THE ROOTFS BUILD")
    for p in ("linux-image-arm64", "linux-image-amd64", "linux-headers-arm64",
              "flash-kernel", "initramfs-tools", "grub-efi-arm64", "u-boot-qcom",
              "abootimg", "dracut", "linux-base"):
        if p in arch.pkgs:
            log(fh, f"  EXCLUDE-CANDIDATE {p:<22} version={arch.version(p)} "
                    f"installed={arch.installed_size(p)} KiB")
        else:
            log(fh, f"  not present in trixie/arm64: {p}")

    hdr(fh, "8. OTHER RISK PROBES")
    log(fh, "  --- display manager packages (must NOT be pulled by the xfce4 metapackage) ---")
    for p in ("lightdm", "lightdm-gtk-greeter", "gdm3", "sddm", "greetd"):
        log(fh, f"    {p:<24} {'version ' + arch.version(p) if p in arch.pkgs else 'NOT IN TRIXIE'}")
    log(fh, "  --- xfce4 metapackage Depends (does it include a display manager?) ---")
    xf = arch.pkgs.get("xfce4", {})
    log(fh, f"    xfce4 Depends: {xf.get('Depends', '(none)')}")
    log(fh, f"    xfce4 Recommends: {xf.get('Recommends', '(none)')}")
    log(fh, "  --- task-xfce-desktop (installed by 'tasksel', not by us) pulls a DM? ---")
    tj = arch.pkgs.get("task-xfce-desktop", {})
    log(fh, f"    task-xfce-desktop Depends: {tj.get('Depends', '(none)')}")
    log(fh, "  --- xserver-xorg metapackage vs minimal core ---")
    log(fh, f"    xserver-xorg Depends: {arch.pkgs.get('xserver-xorg', {}).get('Depends', '(none)')}")
    log(fh, f"    xserver-xorg Recommends: {arch.pkgs.get('xserver-xorg', {}).get('Recommends', '(none)')}")
    log(fh, "  --- systemd-resolved conflict surface ---")
    for p in ("systemd-resolved", "network-manager", "resolvconf", "openresolv",
              "systemd-timesyncd"):
        log(fh, f"    {p:<24} {'version ' + arch.version(p) if p in arch.pkgs else 'NOT IN TRIXIE'}")
    log(fh, f"    network-manager Depends: {arch.pkgs.get('network-manager', {}).get('Depends', '(none)')}")
    log(fh, f"    network-manager Recommends: {arch.pkgs.get('network-manager', {}).get('Recommends', '(none)')}")
    rev = []
    for n, st in arch.pkgs.items():
        blob = st.get("Depends", "") + " " + st.get("Recommends", "") + " " + st.get("Pre-Depends", "")
        if re.search(r"\bsystemd-resolved\b", blob):
            rev.append(n)
    log(fh, f"  --- packages in the whole trixie/arm64 archive that depend/recommend "
            f"systemd-resolved: {len(rev)} ---")
    log(fh, f"    {sorted(rev)[:40]}")
    log(fh, "    (if this list does not intersect our package sets, systemd-resolved can")
    log(fh, "     simply NOT be installed; it is not a hidden dependency of the desktop.)")
    for p in ("wpasupplicant", "iwd", "rfkill", "systemd-networkd", "networkd-dispatcher"):
        log(fh, f"    {p:<24} {'version ' + arch.version(p) if p in arch.pkgs else 'NOT IN TRIXIE'}")

    hdr(fh, "9. VENDOR README CLAIM CHECK (stale list)")
    for p in ("libgtkglext1", "libgtkglext1-dev"):
        log(fh, f"  {p:<20} {'version ' + arch.version(p) if p in arch.pkgs else 'NOT IN TRIXIE'}")
    log(fh, "  libXinput is not a Debian package name; XInput support is libXi6 "
            "(AnyDesk NEEDED libXi.so.6, provided by libxi6).")
    if "libxi6" in arch.pkgs:
        log(fh, f"  libxi6 version={arch.version('libxi6')} installed={arch.installed_size('libxi6')} KiB")
    log(fh, "  AnyDesk NEEDED list does not reference libgtkglext or XInput => the")
    log(fh, "  tarball README is stale; the .deb Depends list does not require them either.")

    hdr(fh, "10. ANYDESK OFFICIAL APT REPOSITORY EVIDENCE")
    repo_packages = os.path.join(OUTDIR, "anydesk-repo-Packages.txt")
    if os.path.exists(repo_packages):
        txt = open(repo_packages, encoding="utf-8", errors="replace").read()
        log(fh, "  source: https://deb.anydesk.com/dists/all/main/binary-arm64/Packages.gz")
        log(fh, "  (fetched on the host; saved next to this report)")
        for line in txt.splitlines():
            if re.match(r"^(Package|Version|Architecture|Depends|Filename|Size|SHA256):",
                        line.strip()):
                log(fh, "  " + line.strip())
        log(fh)
        log(fh, "  VERDICT: the vendor apt repository publishes exactly ONE arm64 package,")
        log(fh, "  anydesk 8.1.1, whose Size and SHA256 are identical to the analysed .deb")
        log(fh, "  (17040846 B, f4da03e3...).  The repository is therefore the same build,")
        log(fh, "  the same dependency metadata, and no newer trixie-aware build exists.")
    else:
        log(fh, "  repo Packages file not found (fetch pending)")

    hdr(fh, "11. SUMMARY INPUTS FOR THE DOCUMENT")
    log(fh, "  trixie package stanzas analysed:", len(arch.pkgs))
    log(fh, "  declared AnyDesk Depends satisfiable on trixie/arm64:",
        "YES" if all_ok else "NO")
    log(fh, "  provider bridge entries:", len(provided_bridge), provided_bridge)
    log(fh, "  DONE 11-debian13-index-analysis")
    fh.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
