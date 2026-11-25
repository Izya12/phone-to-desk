# Debian 13 arm64 — desktop stack and AnyDesk compatibility (Phase E)

Status: written 2026-11-22 ~18:15 local (13:15Z) by the `desktop-anydesk` agent.
Owner course-correction applied: no heavy Docker/emulated-arm64 work (the host
build pipeline is owned by another agent), **no** `dpkg --force-depends`, **no**
dummy/equivs packages, **no** vendor-binary patches, **no** core-library
changes.  Everything below is derived from offline host-side forensics plus the
already-collected live-device evidence.  Nothing was written to the phone.

Evidence labels: **OBSERVED** (directly read/measured in this session),
**UPSTREAM** (vendor/Debian published data), **INFERRED** (follows from
observed facts, not directly executed), **UNTESTED** (no execution on real
Debian arm64 yet), **FAILED** (attempted and did not work).

Evidence files (all under `artifacts/debian-migration/desktop/`):

| File | What it contains |
|---|---|
| `01-deb-forensics-offline.txt` (+ `deb-control/`, `deb-payload/`) | full offline `.deb` forensics: ar members, control, maintainer scripts, payload, systemd unit, polkit policy, ELF NEEDED/version-needs/symbol proof |
| `02-debian13-arm64-index-analysis.txt` | real Debian 13 arm64 archive analysis: exact versions/sizes, `Provides` bridge, SONAME→package mapping via `Contents-arm64`, dependency closures, kernel-pitfall proof |
| `04-device-x-evidence.txt` | read-only live device evidence (Xorg log, extensions, screen layout, input, DRM, network) |
| `05-prior-rootfs-inspect.txt` | inspection of the previous session's 103 MB `debian-rootfs.tar` |
| `anydesk-repo-Packages.txt` / `.gz` | official AnyDesk APT repository arm64 package index (host fetch) |

Tools (all under `tools/debian-migration/desktop/`):
`10-offline-deb-forensics.py`, `11-debian13-index-analysis.py`,
`04-device-x-evidence.ps1` + `.remote.sh` (read-only SSH),
`05-inspect-prior-rootfs.sh` (lightweight container, only when the build host is idle).
No credentials, licence keys, IDs or passwords are stored anywhere.

---

## 1. Verdict summary

| Question | Verdict | Label |
|---|---|---|
| Is `anydesk_8.1.1-1_arm64.deb` the official current build? | Yes. Size 17 040 846 B, SHA-256 `f4da03e3…abd5`; the vendor APT repo (`deb.anydesk.com`, suite `all`, component `main`) publishes exactly this size+SHA-256 for `anydesk 8.1.1 arm64`. | **OBSERVED** |
| Does the package declare Debian 13–valid dependencies? | **No — names are pre-t64/obsolete** (`libgcc1`, `libglib2.0-0`, `libgtk-3-0`). This is a **metadata-only** incompatibility. | **OBSERVED** |
| Is the declared dependency closure satisfiable on trixie arm64 anyway? | **Yes** — all 17 clauses are satisfied by real trixie packages, three of them through Debian's own `Provides:` bridge: `libgcc1`→`libgcc-s1` (1:14.2.0-19), `libglib2.0-0`→`libglib2.0-0t64` (2.84.4-3~deb13u5), `libgtk-3-0`→`libgtk-3-0t64` (3.24.49-3). | **OBSERVED** (metadata) / **INFERRED** (install outcome; end-to-end apt run pending) |
| Is there a real ABI incompatibility? | **No.** The runtime SONAMEs are unchanged (`libgcc_s.so.1`, `libglib-2.0.so.0`, `libgtk-3.so.0`); symbol-version requirements top out at `GLIBC_2.35`/`GLIBCXX_3.4`/`CXXABI_1.3.9`, all satisfied by trixie's glibc 2.41 and libstdc++ 14.2. **No core library replacement, no patching.** | **OBSERVED** |
| Runtime SONAME closure on trixie arm64 | **PASS — 34/34 NEEDED libraries are shipped by named trixie/arm64 packages** (table §4.3), all already present after a normal XFCE desktop install (AnyDesk adds **0** additional archive packages on top of Stage 3). | **OBSERVED** (archive metadata) / **INFERRED** (runtime `ldd`) |
| X11 compatibility with this device's cmd-mode DSI panel + DP dock | **Structurally compatible.** AnyDesk captures over X11 (`XDamage` + `xcb_shm_get_image` + `XGetImage`, input via `XTest`), and the proven device Xorg 21.1.26/modesetting initialises every extension involved (DAMAGE, XFIXES, MIT-SHM, XTEST, RANDR, RENDER, XKEYBOARD, Composite). Two connectors form **one logical X screen** (3640×2340 when the dock is attached), which is the easy case for a remote-desktop tool. No hardware GL is required for capture; the server only offers software GLX (swrast). Actual capture quality/framerate is **UNTESTED**. | **OBSERVED** + **INFERRED** |
| Incoming AnyDesk sessions plausible? | **Plausible but not proven.** The root service is packaged and the ID/relay model needs only outbound internet (no inbound port forwarding). Open risks: service enablement in the built image, X-authority access for the accept prompt, AnyDesk server handshake from this network, and no unattended-access policy yet. | **INFERRED / UNTESTED** |
| Is installing the AnyDesk deb or the XFCE desktop able to pull a kernel / bootloader? | **No.** Transitive `Depends` closure of every proposed set contains **no** `linux-image-*`, `linux-headers-*`, `flash-kernel`, `grub*`, `u-boot*`, `initramfs-tools` or `abootimg`. Those packages exist in trixie and must be explicitly excluded/pinned, but nothing in the desktop or AnyDesk transaction requests them. | **OBSERVED** (archive metadata) |
| musl + gcompat route? | **Definitively fails.** | **OBSERVED** (previous session + live device) |
| Base image at risk from AnyDesk? | **No.** AnyDesk is **Stage 4**, not a boot/desktop gate blocker; its install adds one root systemd unit and a 46.6 MiB payload, touches no core library, no kernel, no boot component, and its postinst is inert inside a chroot. A failure is recoverable by removing the package/unit. | **INFERRED** from observed package content |

---

## 2. Staging model (owner decision, binding for this document)

| Stage | Content | What it must prove before the next stage |
|---|---|---|
| **Stage 1 — minimal boot** | systemd + SSH on the same M2 kernel/modules/firmware, no desktop, no Xorg, **no AnyDesk** | cold boot, network, SSH, no boot-loop, battery/thermal sanity. This is the Gate-1/Gate-2 image. |
| **Stage 2 — console/tools** | diagnostics, filesystem tools, module/firmware verification, recovery channels | SSH survives; no X dependency at all |
| **Stage 3 — display + desktop** | Xorg + modesetting + libinput + XFCE session + the proven autologin launch pattern + displays (DSI always; DP when docked) + audio **only where the hardware is actually supported** | local usable desktop on the internal panel; dock/DP picture + input; no kernel/boot change |
| **Stage 4 — application layer** | desktop apps, browsers, media, VNC fallback, **AnyDesk** | app-level validation only; nothing in Stage 4 may be a prerequisite for Stage 1/2/3 success |

**AnyDesk is explicitly not a Gate-1/Gate-2 boot blocker.** It must be installed
only on a system that has already passed Stage 1 (and preferentially Stage 3),
so that **a failed AnyDesk install can never compromise the base system or the
first boot**.

---

## 3. Package forensics — AnyDesk 8.1.1 arm64 `.deb`

### 3.1 Artifact identity (OBSERVED, offline)

```
file      : artifacts/anydesk/anydesk_8.1.1-1_arm64.deb
size      : 17 040 846 B
sha256    : f4da03e30e7f439b7358fcea0e2c27288709fdc0b6d57849f21db0cc11f3abd5
ar members: debian-binary      4 B       ("2.0\n")
            control.tar.gz     1 583 B   gzip
            data.tar.gz        17 038 572 B  gzip
            _gpgorigin         438 B     debsig-1.0 origin signature (present, NOT validated)
```
The same SHA-256 is published by the vendor APT repository for
`anydesk_8.1.1_arm64.deb` (**UPSTREAM**), so this artifact is the official
current arm64 build. The vendor repo publishes **no other arm64 version** —
8.1.1 is the newest build and it still carries the pre-t64 dependency names.

### 3.2 Control metadata (OBSERVED)

| Field | Value |
|---|---|
| Package / Version / Architecture | `anydesk` / `8.1.1` / `arm64` |
| Installed-Size | 46 623 KiB |
| Section / Priority | `net` / `optional` |
| Maintainer | AnyDesk Software GmbH `<linux-support@anydesk.com>` |
| Depends | `libc6 (>= 2.7), libgcc1 (>= 1:4.1.1), libglib2.0-0 (>= 2.16.0), libgtk-3-0, libstdc++6 (>= 4.1.1), libx11-6, libxcb-shm0, libxcb1, libpango-1.0-0, libcairo2, libxrandr2 (>= 1.3), libx11-xcb1, libxtst6, libxfixes3, libxdamage1, libxkbfile1, libgl1` |
| Pre-Depends / Recommends / Suggests / Conflicts / Breaks / Replaces / Provides / Multi-Arch | **absent** |
| conffiles / triggers / debconf templates | **absent** |

Important detail: the package does **not** declare the libraries it
actually links (`libpolkit-gobject-1-0`, `libsystemd0`, `libevdev2`,
`libwayland-client0`, `libepoxy0`, `libxkbcommon0`, `libfontconfig1`,
`libxrender1` …). Those come in transitively through the GTK3 stack / desktop
set — one more reason AnyDesk must be installed **after** Stage 3.

### 3.3 Maintainer scripts — what they do (OBSERVED, verbatim in evidence file)

`preinst` / `prerm` / `postinst` all decide the init system with:

```sh
INITSYS=$(ls -al /proc/1/exe | awk ... basename)
```

* if PID 1 is `systemd`: `postinst` copies
  `/usr/share/anydesk/files/systemd/anydesk.service` →
  `/etc/systemd/system/anydesk.service`, runs `systemctl daemon-reload`,
  `deb-systemd-invoke enable anydesk`, `deb-systemd-invoke start anydesk`.
* if PID 1 is `init` (sysvinit/OpenRC-ish): symlinks `/etc/init.d/anydesk`,
  `update-rc.d defaults`, `invoke-rc.d start`.
* otherwise (chroot, build container, emulated rootfs, debootstrap second
  stage): **all service actions are skipped** — the install is inert.
* `prerm` disables/stops/removes the unit on remove/upgrade.
* `postrm purge` only does `rm -rf /etc/anydesk`.
* After configure it also calls `update-menus`, `update-desktop-database`,
  `xdg-desktop-menu forceupdate` **only if those commands exist**.

Safety assessment:

* **chroot/offline-safe** — no udev, no debconf, no ldconfig, no
  update-alternatives, no display-manager hook, no user creation, no network.
  Installing into an image (PID 1 ≠ systemd) cannot enable or start it.
* **no conffiles and no `/etc` payload**: `/etc/anydesk` is created by the
  binary at run time and removed by purge. Nothing under `/etc` is overwritten.
* **only privileged surface added**: one root-owned systemd unit (below). No
  setuid/setgid file anywhere in the payload.
* On a *running* Debian system (PID 1 = systemd) the postinst **enables and
  starts a root service immediately** — this is the point where installing it
  on a live device would expose it; keep AnyDesk in the image/Stage 4 and
  control the unit explicitly.

### 3.4 Payload (OBSERVED)

39 tar members = 14 files + 25 dirs, 47 638 886 apparent bytes:

```
/usr/bin/anydesk                          47 621 624 B  mode 755
/usr/bin/anydesk-global-settings                  54 B  (#!/bin/bash + "pkexec /usr/bin/anydesk --admin-settings")
/usr/share/anydesk/files/systemd/anydesk.service 276 B
/usr/share/anydesk/files/init/anydesk           1 674 B
/usr/share/applications/anydesk.desktop          239 B
/usr/share/polkit-1/actions/com.anydesk.anydesk.policy 730 B
/usr/share/icons/hicolor/{16,24,32,48,256,scalable}/apps/anydesk.*  (6 icons)
/usr/share/pixmaps/anydesk.png / anydesk.xpm
```
No setuid/setgid entries. No libraries bundled (the 47.6 MB is one static-ish
C++ binary with its own codecs).

### 3.5 The embedded systemd unit — what runs as root (OBSERVED)

```ini
[Unit]
Description=AnyDesk
Requires=network.target
After=systemd-user-sessions.service

[Service]
Type=simple
ExecStart=/usr/bin/anydesk --service
PIDFile=/var/run/anydesk.pid
KillMode=mixed
TimeoutStopSec=30
User=root
LimitNOFILE=100000

[Install]
WantedBy=multi-user.target
```

Notes for the Debian rootfs:

* **`User=root`** — the incoming-connection service is a full root daemon.
* `Requires=network.target` is weak (not `network-online.target`); the service
  retries internally, but on a slow Wi-Fi boot it may start before DNS works.
* `After=systemd-user-sessions.service` means it waits until user sessions are
  allowed, i.e. it expects a normal multi-user boot.
* There is **no hardening** (no `ProtectSystem`, `PrivateTmp`, `NoNewPrivileges`,
  capability bounding set). This is the vendor design; the only mitigation the
  owner has is the AnyDesk-side access-password policy.
* The provided SysV init script (fallback) starts the same `/usr/bin/anydesk
  --service` via `start-stop-daemon`, requiring `$dbus udev networking`.

### 3.6 Polkit / GUI helper (OBSERVED)

`/usr/share/polkit-1/actions/com.anydesk.anydesk.policy` defines action
`com.anydesk.anydesk` with `<allow_any>auth_admin</allow_any>`,
`<allow_inactive>auth_admin</allow_inactive>`, `<allow_active>auth_admin</allow_active>`,
annotations `org.freedesktop.policykit.exec.path=/usr/bin/anydesk` and
`exec.allow_gui=true`. The shipped `anydesk-global-settings` wrapper is a
one-liner: `pkexec /usr/bin/anydesk --admin-settings`.

=> **polkitd + pkexec are needed for "global settings"/admin features**, but
**not** for the root service or for a normal incoming session. On a headless
rootfs without polkit the GUI admin dialog simply cannot elevate.

### 3.7 Binary ELF facts (OBSERVED, pyelftools offline)

```
/usr/bin/anydesk : ELF64 LSB, ET_DYN (PIE), EM_AARCH64, ELFOSABI_LINUX
interp           : /lib/ld-linux-aarch64.so.1
hardening        : PT_GNU_RELRO=yes, GNU_STACK=rw (NX), DT_FLAGS=BIND_NOW,
                   DT_FLAGS_1=0x8000001 (PIE|NOW)
RPATH/RUNPATH    : none            SONAME: none
GNU build-id     : 4d86aeb0492533bf13d92b02e34104b706279bb5
.dynsym          : 1396 undefined / 7 defined
```
Required symbol versions (the hard ABI floor):

```
libc.so.6/ld-linux: GLIBC_2.17, 2.25, 2.33, 2.34
libm.so.6         : GLIBC_2.17, 2.27, 2.29, GLIBC_2.35
libstdc++.so.6    : GLIBCXX_3.4, CXXABI_1.3, 1.3.8, 1.3.9
libgcc_s.so.1     : GCC_3.0
libsystemd.so.0   : LIBSYSTEMD_209
libudev.so.1      : LIBUDEV_183
libevdev.so.2     : LIBEVDEV_1
libxkbcommon.so.0 : V_0.5.0   (optional lib, used for keymap parsing)
```

34 `NEEDED` entries: `libgtk-3.so.0, libgdk-3.so.0, libpangocairo-1.0.so.0,
libpango-1.0.so.0, libcairo.so.2, libgdk_pixbuf-2.0.so.0, libgio-2.0.so.0,
libgobject-2.0.so.0, libglib-2.0.so.0, libX11-xcb.so.1, libX11.so.6,
libxcb.so.1, libpolkit-gobject-1.so.0, libxcb-shm.so.0, libxkbcommon.so.0,
libXi.so.6, libXrandr.so.2, libXtst.so.6, libXext.so.6, libXfixes.so.3,
libXdamage.so.1, libxkbfile.so.1, libevdev.so.2, libwayland-client.so.0,
libepoxy.so.0, libudev.so.1, libfontconfig.so.1, libXrender.so.1,
libsystemd.so.0, libstdc++.so.6, libm.so.6, libgcc_s.so.1, libc.so.6,
ld-linux-aarch64.so.1`.

The `.deb` payload binary and the vendor tarball binary are **byte-identical**
(SHA-256 `994791f0…7a2f`, 47 621 624 B) — so the previous session's musl-side
`NEEDED` analysis applies to the `.deb` as well (**OBSERVED**).

### 3.8 Behaviour evidenced by symbols and strings (OBSERVED)

Undefined dynamic symbols prove the X11 surface actually used:

| Extension / API | Symbols found | Meaning |
|---|---|---|
| **DAMAGE** | `XDamageCreate`, `XDamageDestroy`, `XDamageSubtract` | change-driven screen capture |
| **MIT-SHM via xcb** | `xcb_shm_attach_checked`, `xcb_shm_detach`, `xcb_shm_get_image`, `xcb_shm_get_image_reply` | fast shared-memory frame grab |
| direct grab | `XGetImage` | fallback frame grab |
| **XFIXES** | `XFixesGetCursorImage`, `XFixesQueryExtension`, region ops | cursor capture / shape |
| **XTEST** | `XTestFakeButtonEvent`, `XTestFakeKeyEvent`, `XTestFakeMotionEvent`, `XTestQueryExtension` | remote mouse/keyboard injection |
| **RANDR** | 18 `XRR*` symbols incl. `XRRGetMonitors`, `XRRGetScreenResources` | screen geometry, hotplug |
| **RENDER** | `XRenderComposite`, `XRenderCreatePicture`, … | cursor/desktop composition |
| **XKEYBOARD** | 16 `Xkb*` symbols | keymap translation |
| Core X11 | `XOpenDisplay`, `XQueryExtension`, `XCloseDisplay` | |
| **epoxy/EGL** | 8 `epoxy_egl*` symbols (`epoxy_has_egl`, `epoxy_eglGetPlatformDisplay`, …) | optional EGL path, not required for capture |
| **libsystemd** | `sd_is_socket`, `sd_listen_fds` (+ `LIBSYSTEMD_209`) | socket activation / sd_notify family |
| **polkit** | 17 `polkit_*` symbols | admin settings / authorisation |
| wayland-client | `wl_display_connect`, `wl_display_disconnect` | Wayland probing, unused in an X11 session |

String evidence (counts): `XDamage` 150, `EGL` 62, `GLX` 21, `screensaver` 45,
`pam` 38, `autostart` 33, `polkit` 23, `logind` 8, `consolekit` 6, `uinput` 6,
`MIT-SHM` 1, `XGetImage` 1, `XAUTHORITY` 1.  Source-path strings reveal the
Desktop-integration modules: `rpi-logind/logind_{session,seat,manager,dbus}.c`,
`rpi-consolekit/consolekit_*.c`, `rpi-screensaver/screensaver_{gnome,mate,cinnamon,freedesktop}.c`.

Hard-coded paths of operational relevance: `/dev/uinput`, `/dev/net/tun`,
`/run/dbus/system_bus_socket`, `/etc/xdg/autostart/`,
`/usr/share/X11/xkb/rules/`, `/proc/device-tree/model`, `/etc/os-release`,
`/var/log/`, `/dev/shm`, `/dev/tty`.

CLI surface (long flags present): `--service`, `--tray`, `--admin-settings`,
`--set-password`, `--get-id`, `--get-alias`, `--register-licence`,
`--start-service`, `--stop-service`, `--restart-service`, `--install`,
`--uninstall`, `--proxy`, …

**Conclusion for capture/GPU:** AnyDesk 8.1.1 captures the X11 screen through
DAMAGE + XCB shared-memory image reads with an `XGetImage` fallback, and injects
input through XTEST. It links epoxy/EGL but has no direct GLX/EGL capture
symbols; GPU hardware acceleration is **not required** for the X11 capture
path (the device's server only offers software GLX anyway — see §5).
Wayland/portal strings exist but are irrelevant in the proven XFCE/X11 session.

### 3.9 Vendor README vs reality (OBSERVED)

The tarball README lists "mandatory libraries" including `libgtkglext` and
`libxinput`, and recommends the tarball for distributions without an official
package. The ELF does **not** reference either (`libgtkglext1` does not even
exist in trixie), so that list is stale; the `.deb` `Depends` list is the one
that matters (and it is satisfiable, §4).

---

## 4. Dependency compatibility on Debian 13 arm64 — metadata-only, not ABI

### 4.1 Method and provenance (OBSERVED, host-side, no containers)

Downloaded the official indexes with exact provenance recorded in the evidence
file: `dists/trixie`, `trixie-updates`, `trixie-security` × `binary-arm64` +
`binary-all` `Packages.gz` (68 195 merged stanzas) and
`dists/trixie/main/Contents-arm64.gz` (12 640 831 B,
SHA-256 `28158631…53f5`).  Analysis is pure Python; the host network was used
only for these official Debian metadata files.  No install was executed because
the owner paused heavy emulated-arm64 work; the end-to-end apt run is the single
pending confirmation (§12).

### 4.2 The three renamed names and their real providers (OBSERVED)

| `.deb` declares | exists in trixie as | provided by | provided version | verdict |
|---|---|---|---|---|
| `libgcc1 (>= 1:4.1.1)` | no package `libgcc1` | **`libgcc-s1`** via `Provides: libgcc1 (= 1:14.2.0-19)` | 1:14.2.0-19 | satisfied |
| `libglib2.0-0 (>= 2.16.0)` | no package `libglib2.0-0` | **`libglib2.0-0t64`** via `Provides: libglib2.0-0 (= 2.84.4-3~deb13u5)` | 2.84.4-3~deb13u5 | satisfied |
| `libgtk-3-0` | no package `libgtk-3-0` | **`libgtk-3-0t64`** via `Provides: libgtk-3-0 (= 3.24.49-3)` | 3.24.49-3 | satisfied |

All other 14 clauses (`libc6`, `libstdc++6`, `libx11-6`, `libxcb-shm0`,
`libxcb1`, `libpango-1.0-0`, `libcairo2`, `libxrandr2`, `libx11-xcb1`,
`libxtst6`, `libxfixes3`, `libxdamage1`, `libxkbfile1`, `libgl1`) are real
trixie packages and the version constraints are trivially satisfied.

**The incompatibility is exactly and only this:** the vendor's dependency
*names* predate Debian's 64-bit-time_t (`t64`) rename and the `libgcc1`→
`libgcc-s1` rename. Debian deliberately kept the old names as `Provides:` on
the new packages, and the SONAMEs are unchanged, so **the same binary runs
against the same ABI**. There is nothing to force, shim, patch or downgrade.

### 4.3 Runtime SONAME → trixie package (OBSERVED, count 34/34)

| NEEDED SONAME | trixie/arm64 package | version | Installed KiB |
|---|---|---|---|
| `libgtk-3.so.0`, `libgdk-3.so.0` | `libgtk-3-0t64` | 3.24.49-3 | 11 248 |
| `libglib-2.0.so.0`, `libgio-2.0.so.0`, `libgobject-2.0.so.0` | `libglib2.0-0t64` | 2.84.4-3~deb13u5 | 4 987 |
| `libpangocairo-1.0.so.0` | `libpangocairo-1.0-0` | 1.56.3-1 | 107 |
| `libpango-1.0.so.0` | `libpango-1.0-0` | 1.56.3-1 | 558 |
| `libcairo.so.2` | `libcairo2` | 1.18.4-1+b1 | 1 347 |
| `libgdk_pixbuf-2.0.so.0` | `libgdk-pixbuf-2.0-0` | 2.42.12+dfsg-4+deb13u1 | 1 046 |
| `libX11.so.6` | `libx11-6` | 2:1.8.12-1 | 1 689 |
| `libX11-xcb.so.1` | `libx11-xcb1` | 2:1.8.12-1 | 358 |
| `libxcb.so.1` | `libxcb1` | 1.17.0-2+b1 | 329 |
| `libxcb-shm.so.0` | `libxcb-shm0` | 1.17.0-2+b1 | 179 |
| `libXi.so.6` | `libxi6` | 2:1.8.2-1 | 135 |
| `libXrandr.so.2` | `libxrandr2` | 2:1.5.4-1+b3 | 105 |
| `libXtst.so.6` | `libxtst6` | 2:1.2.5-1 | 99 |
| `libXext.so.6` | `libxext6` | 2:1.3.4-1+b3 | 181 |
| `libXfixes.so.3` | `libxfixes3` | 1:6.0.0-2+b4 | 95 |
| `libXdamage.so.1` | `libxdamage1` | 1:1.1.6-1+b2 | 91 |
| `libXrender.so.1` | `libxrender1` | 1:0.9.12-1 | 92 |
| `libxkbfile.so.1` | `libxkbfile1` | 1:1.1.0-1+b4 | 223 |
| `libxkbcommon.so.0` | `libxkbcommon0` | 1.7.0-2 | 345 |
| `libevdev.so.2` | `libevdev2` | 1.13.4+dfsg-1 | 154 |
| `libwayland-client.so.0` | `libwayland-client0` | 1.23.1-3 | 86 |
| `libepoxy.so.0` | `libepoxy0` | 1.5.10-2 | 1 519 |
| `libudev.so.1` | `libudev1` | 257.13-1~deb13u1 | 405 |
| `libfontconfig.so.1` | `libfontconfig1` | 2.15.0-2.3 | 604 |
| `libpolkit-gobject-1.so.0` | `libpolkit-gobject-1-0` | 126-2 | 227 |
| `libsystemd.so.0` | `libsystemd0` | 257.13-1~deb13u1 | 1 276 |
| `libstdc++.so.6` | `libstdc++6` | 14.2.0-19 | 3 022 |
| `libgcc_s.so.1` | `libgcc-s1` | 14.2.0-19 | 148 |
| `libm.so.6`, `libc.so.6`, `ld-linux-aarch64.so.1` | `libc6` | 2.41-12+deb13u5 | 23 770 |

ABI floor vs trixie: required max `GLIBC_2.35` ≪ trixie `2.41`;
`GLIBCXX_3.4`/`CXXABI_1.3.9` ≪ libstdc++ 14.2; `LIBSYSTEMD_209`/`LIBUDEV_183`
≪ systemd 257. **No incompatible SONAME or version exists.**

### 4.4 Dependency-closure arithmetic (OBSERVED, Depends-only)

| Set | Packages | Installed | Download |
|---|---|---|---|
| Stage 3 (Xorg + XFCE + session) | 349 | 627.4 MiB | 138.7 MiB |
| Stage 3 + AnyDesk | 349 | 627.4 MiB | 138.7 MiB |
| Full (Stage 3 + Stage 4 apps + AnyDesk) | 561 | 1 317.9 MiB | 310.3 MiB |
| AnyDesk delta over Stage 3 | **0** | **0.0 MiB** | **0.0 MiB** |

i.e. **all 34 NEEDED SONAMEs are already satisfied by the Stage 3 desktop
closure**; AnyDesk itself only adds its 46.6 MiB payload. If AnyDesk were ever
wanted before the desktop, these libraries would have to be listed explicitly —
another argument for keeping it in Stage 4.

### 4.5 Supported resolution — ranked, owner-constraint compliant

1. **AnyDesk official APT repository (BEST).** Add
   `keys.anydesk.com/repos/DEB-GPG-KEY` to `/etc/apt/keyrings/` and
   `deb [signed-by=…] https://deb.anydesk.com all main` (vendor how-to
   **UPSTREAM**), then `apt-get install anydesk`. apt/dpkg resolve the three
   pre-t64 names through trixie's `Provides:` exactly as analysed. This is the
   vendor-supported Debian path and gives signed metadata. The package bytes
   are identical to our artifact (same SHA-256 — **OBSERVED**).
2. **Pinned local `.deb` installed with apt** (reproducible, offline-friendly):
   `apt-get install ./anydesk_8.1.1-1_arm64.deb` (apt, **not** `dpkg -i`), after
   Stage 3. Same resolution mechanics, no force flags, no shims.
3. **Vendor generic tarball `install.sh`** — the vendor documents this for
   "distribution not officially supported" (**UPSTREAM**). It bypasses dpkg
   metadata entirely, places the binary/unit/polkit file manually, and only
   supports systemd. Acceptable fallback if apt policy rejects the `.deb` for a
   reason not seen in the metadata analysis.
4. **Newer vendor build:** none exists today; 8.1.1 is the current arm64 build
   and the vendor repo contains only it. If AnyDesk later ships a trixie-aware
   build, prefer it and re-run the metadata check. (**OBSERVED** for today.)

**Explicitly rejected by owner decision (and unnecessary here):**
`dpkg --force-depends`, dummy/`equivs` packages, vendor-binary patching,
replacing/renaming core Debian libraries. None of them is needed for the
dependency problem because the problem is only a `Provides:`-bridge metadata
gap; using them would add risk without benefit.

### 4.6 Why the base image is never at risk (INFERRED from §3 + §4)

* AnyDesk is a **Stage 4 leaf**: it is not needed by, and is not a dependency
  of, any boot or desktop component.
* Its install transaction **only adds** packages; it declares no
  `Conflicts`/`Breaks`/`Replaces`/`Provides`, touches no core library, no
  kernel, no initramfs, no bootloader, no display manager.
* Its payload writes only `/usr/bin/anydesk*`, `/usr/share/anydesk`, its own
  unit + polkit action/desktop/icons; its postinst is inert when PID 1 is not
  systemd (informational second stage image build).
* On a live Debian system it creates **one root systemd unit**
  (`anydesk.service`). Failing to get an incoming session is a service-level
  failure, not a system-level one.
* Rollback: `apt-get remove anydesk` (prerm removes the unit) or, in the
  image, delete the unit + binary manually. No boot component is involved.
* Recommendation: bake AnyDesk into a **later image revision** or install it on
  the already-validated system; never put it in the Stage 1 Gate-1/Gate-2 image.

---

## 5. X11 / GPU / display compatibility for THIS device

### 5.1 Proven device session (OBSERVED, live, read-only)

From `04-device-x-evidence.txt` and the previous boot's Xorg log:

* Xorg **21.1.26**, driver `modesetting` on `msm_dpu`
  (`/dev/dri/card0`), `-nolisten tcp vt1`, running as **root** with
  `-auth /home/pmos/.serverauth.6291`.
* Display pipeline: internal panel is the **cmd-mode** Samsung
  `dsi_samsung_s6e3fc2x01_cmd_display`
  (kernel cmdline `msm_drm.dsi_display0=…cmd_display`), mode **1080×2340@60**;
  external **DP-1** when the USB-C dock/HDMI is attached, LG HDR WFHD
  (GSM 7749), **2560×1080@60** preferred.
* With the dock attached Xorg uses one **spanning desktop**:
  `Output DSI-1 using initial mode 1080x2340 +0+0`,
  `Output DP-1 using initial mode 2560x1080 +1080+0`
  ⇒ **one logical X screen 3640×2340** (this is the single-screen case, not two
  X screens/Xinerama). DPI `(96,96)`, screen physical size 963×619 mm.
  With the dock detached the screen is 1080×2340.
* `glamor` initialisation **fails** on this stack
  (`modeset(0): Refusing to try glamor on llvmpipe`), so there is **no
  hardware-accelerated X server GL**; GLX is `DRISWRAST` (swrast/llvmpipe),
  AIGLX not DRI2-capable. `Damage tracking initialized`, `ShadowFB: NO`.
* Server extensions initialised: Generic Event, SHAPE, **MIT-SHM**,
  XInputExtension, **XTEST**, BIG-REQUESTS, SYNC, XKEYBOARD, XC-MISC, SECURITY,
  **XFIXES**, **RENDER**, **RANDR**, **COMPOSITE**, **DAMAGE**,
  MIT-SCREEN-SAVER, DOUBLE-BUFFER, RECORD, DPMS, **Present**, **DRI3**,
  X-Resource, XVideo, XVideo-MotionCompensation, **GLX**,
  XFree86-VidModeExtension, XFree86-DGA, **DRI2** (Xorg log).
* Input: libinput 1.5.0 drives the Bluetooth keyboard/mouse; `/dev/uinput`
  exists (root-only 0600) and `/dev/dri/renderD128` (0666) exists.
* Session/seat: agetty autologin on tty1 → the proven launch chain → XFCE 4.20;
  `XDG_SESSION_TYPE=tty`, `DISPLAY=:0`, logind/elogind session active on
  seat0 (`CanGraphical=yes`). `xset q` shows DPMS enabled
  (standby 300 s, off 600 s) and a 10-minute screen saver.

### 5.1.1 The exact proven launch pattern (OBSERVED; `docs/desktop-autostart.md` + `gate-d-xfce`)

This is what actually started the working XFCE session and what the Debian
Stage 3 must replicate (adapting the getty part to systemd):

1. **Console autologin** — `/etc/inittab`:
   `tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux`
   (BusyBox getty has no `-a`; util-linux `agetty` was used). Backup of the
   original inittab exists on the device.
2. **`~/.profile` guard** — starts X only when `tty` is `/dev/tty1`, `DISPLAY`
   is empty and the disable marker `~/.xfce-autostart-disabled` is absent, so
   SSH/pty logins never start a graphical session and a failed start drops to a
   shell instead of respawn-looping.
3. **`~/.xinitrc`** — `exec /usr/sbin/xterm -geometry 100x28+0+0 -e /home/pmos/.xfce-session`.
   The xterm pty wrapper is deliberate: a bare `startxfce4` put XFCE processes
   into `T` (stopped/SIGTTIN) state on this image.
4. **`~/.xfce-session`** — `exec dbus-run-session -- xfce4-session </dev/null`.
5. **Xorg** — `/usr/libexec/Xorg :0 -nolisten tcp vt1 -auth /home/pmos/.serverauth.<pid>`,
   running as **root** in that proven setup (Xorg log + `/proc` argv).

Debian 13 mapping: use systemd `getty@tty1.service` with
`ExecStart=-/sbin/agetty -a <user> -J tty1 linux` (or a drop-in) instead of
inittab; keep the same `~/.profile`/`~/.xinitrc`/`~/.xfce-session` files and
`startx` from `xinit`; `xterm` comes from the `xterm` package. The open question
is only how Xorg gets DRM/input rights (root-rights wrapper vs logind session) —
see the pitfalls table in §9.1. `dbus-run-session` remains valid on Debian even
with a logind user session.
### 5.2 Why this is compatible with AnyDesk's capture path

AnyDesk needs: DAMAGE (tracking), MIT-SHM via xcb (fast image read), XGetImage
(fallback), XFIXES (cursor), RANDR (geometry/hotplug), RENDER, XTEST (input),
XKEYBOARD/XKB (mapping) — **all initialised by the proven device Xorg**
(**OBSERVED**). It does **not** need GLX/EGL for X11 capture
(no direct `glX*`/`egl*` symbols; epoxy/EGL only probed), and the device has no
hardware GL anyway, so the "software GL only" property is not a blocker for
capture. Even if AnyDesk probes EGL, trixie's Mesa will answer with a software
provider (install `libgl1-mesa-dri` if GL clients are wanted).

### 5.3 Two connectors, hotplug and scaling

* **Dock attached:** AnyDesk sees a single 3640×2340 screen; the phone panel is
  the left 1080×2340 slice. A remote client shows/scrolls the whole desktop (or
  the AnyDesk client scales it). The user on the phone sees only the DSI slice,
  so remote windows opened on the DP area are invisible locally — expected
  behaviour for an extended desktop; the operator must know the layout.
* **Dock detached:** the X screen becomes 1080×2340 (single output). A remind:
  `RANDR` will resize the root window on hotplug; AnyDesk re-reads geometry
  (it links RANDR and `XRRGetMonitors`), but **a live session across a
  dock-unplug is UNTESTED** — it is the most likely cosmetic failure mode
  (stale frame/coordinates for a few seconds).
* **DPI/scale:** Xorg reports 96×96 DPI and XFCE runs at scale 1. The internal
  panel is ~403 PPI physically, so text is physically small; this is a local
  usability issue, not a capture issue. AnyDesk's client-side scaling handles
  the remote view. A future improvement could set `xrandr --dpi`/XFCE scaling
  but that is a Stage 3 tuning item, not an AnyDesk requirement.
* **cmd-mode panel:** irrelevant to AnyDesk — capture happens at the X11
  pixmap level, not via KMS/framebuffer. The DRM layer stays untouched.
  (DPU logs showed 1 IRQ error and the known DP brightness/backlight path; the
  session has been stable, but this is the same display stack as the previously
  observed freeze risk — treat long AnyDesk sessions with the same caution,
  **INFERRED**.)

### 5.4 What actually runs as root / what needs a session (OBSERVED from package)

| Component | Runs as | Needs |
|---|---|---|
| `anydesk.service` (`/usr/bin/anydesk --service`) | **root** | systemd, system bus, outbound network, X display access to show the accept prompt |
| GUI client `anydesk` | logged-in desktop user | `DISPLAY=:0`, a session D-Bus, Xauthority, GTK3 |
| `anydesk-global-settings` | user via **pkexec** | **polkitd** + a polkit authentication agent in the session |
| screensaver/login-screen integration | service (root) | `systemd-logind` (or ConsoleKit) D-Bus: the binary contains `rpi-logind`/`rpi-consolekit`/`rpi-screensaver` code and `sd_is_socket`/`sd_listen_fds` |

Implication for the rootfs: Stage 3 must provide a normal systemd/logind
session bus and polkitd if admin features are desired; `dbus-user-session` and
`libpam-systemd` should be in the base. The **accept-connection dialog for an
incoming session is drawn by the root service into the user's X display** — that
requires the service to authenticate to `:0` (root reading the user's
`XAUTHORITY`/`.Xauthority`). This normally works on Debian when the X session
was started inside a logind session, but it is **UNTESTED on this device** and
is the single most likely "incoming connection connects but no prompt appears"
failure mode.

---

## 6. Incoming-session prerequisites (package install ≠ working session)

Installing the `.deb` guarantees exactly this: files on disk + a unit template.
It does **not** guarantee an incoming session. Each of the following is
independent and all must hold:

1. **Unit is enabled and running.** The postinst only enables/starts the unit
   when PID 1 is systemd. During image build (chroot) it does nothing, so the
   image must either `systemctl enable anydesk` in the final rootfs (offline:
   `systemctl --root=/target enable anydesk`) or the owner must enable it once
   on the running system. Verify: `systemctl status anydesk`,
   `ss -tulpn`/outbound connections.
2. **Outbound internet to AnyDesk infrastructure.** AnyDesk registers an ID by
   connecting out to AnyDesk rendezvous/relay servers (TCP 443/80, and
   optionally 6568 UDP); **no inbound port forwarding is required** for the
   normal relay path. That outbound reachability from the *Debian* system is
   **UNTESTED**. On the current pmOS boot the device resolved
   `boot.net.anydesk.com` (57.128.101.75) but an HTTPS `wget` probe failed
   (rc=1) — inconclusive (busybox TLS + pmOS network), but it does mean
   "internet works for SSH" ≠ "AnyDesk handshake works". Verify from Debian
   with `curl -sS -o /dev/null -w '%{http_code}' https://boot.net.anydesk.com/`
   and the AnyDesk GUI's connection state.
3. **AnyDesk ID / licence handshake.** The ID is assigned by AnyDesk servers on
   first connection (requires the internet step above and acceptance of the
   vendor terms). No ID is stored in this document or evidence.
   * `--get-id` exists in the binary; do not paste IDs into any repo file.
4. **Accept prompt vs unattended access.** Default: an incoming connection
   needs a human to press "Accept" on the phone. Unattended access requires a
   **password set through `--set-password`/admin settings** (polkit) and the
   policy decision that a root remote desktop may be reachable at all. This is
   an owner security decision; the vendor service runs as **root** and gives
   complete device control (files, shell, reboots within the session, all data).
   Recommended posture: enable only when needed, strong unique password, no
   "always allow", keep SSH as the primary recovery channel, and treat the
   AnyDesk device as a full-trust endpoint.
5. **X access for the prompt.** Root service → `:0` display needs the session
   Xauthority (see §5.4). If the prompt never appears while the connection
   shows "waiting for acceptance", this is the cause to investigate first.
6. **Screen lock / screensaver interaction.** The binary has
   logind/ConsoleKit/screensaver integration; AnyDesk is normally allowed
   through the lock screen for the *session* user, not for switching users.
   Behaviour with XFCE screen lock + DPMS is **UNTESTED**. Also note the device
   currently has DPMS enabled and a 10-minute screensaver — a sleeping panel does
   not stop capture, but the accept dialog may be invisible if the panel is
   off; wake before validating.
7. **Dynamic IP is not a problem** (ID-based relay), but the phone's Wi-Fi
   association/DHCP must be up before the service is useful; `Requires=
   network.target` is weak.

**Honest statement:** *a clean `apt install` of AnyDesk on trixie proves the
loader/dependency layer only. It does not prove that an incoming session can be
established, that the accept dialog appears, that capture/input work on the
cmd-mode DSI + DP desktop, or that the network path to AnyDesk's relay works.*

### 6.1 Minimal validation experiment (needs explicit owner authorization)

AnyDesk exposes the device to the internet; the following is a **Stage 4**
experiment that requires the owner's separate explicit approval and must not be
run before Stage 1–3 are validated. It deliberately avoids any partition write:

**Preconditions (all must hold):**
* Stage 3 desktop validated on the device (local XFCE, DSI + dock DP, input).
* Battery ≥ 60 %, stable voltage/temperature per the hardware policy; a clock
  of ≥ 1 h; rollback path = reboot into M2/pmOS unchanged (nothing on the
  device is modified by this experiment).
* A second computer on the same network with a working AnyDesk client.
* Owner present; no secrets typed into logs; AnyDesk ID held only in the GUI,
  never written to the repo.

**Falsifiable steps:**
1. Install AnyDesk by the ranked method from §4.5 (prefer vendor apt repo) on
   the running Stage 3 system. Success criterion: `dpkg -l anydesk` = `ii`,
   `systemctl is-enabled anydesk` = `enabled`, `systemctl status anydesk` =
   `active (running)`, no `E:`/dependency errors.
2. Launch the GUI as the desktop user on `:0`; confirm it reaches "Ready to
   connect" / obtains an ID from AnyDesk servers (internet criterion). Wake the
   panel first.
3. From the second PC connect **by ID** (not IP). Success criteria: the accept
   prompt appears on the phone; after accepting, the remote client shows the
   **3640×2340** desktop (dock attached) and the pointer/keyboard injected via
   XTEST move the local pointer (BT mouse cursor visibly moves).
4. Repeat with the dock **detached** (1080×2340). Success: remote view resizes
   sanely; input remains correct. Record any stale-frame/coordinate glitch.
5. Set an unattended password in the GUI (if the owner wants unattended
   access); disconnect and reconnect without a prompt; then remove/rotate the
   password. Treat the ID/password as secrets.
6. Burn-in: keep one session open ≥ 30 min, watch `dmesg` for DPU/DP errors,
   thermals and battery trend; then end the session and remove the package
   (`apt-get remove anydesk`) as the rollback demonstration.

**What this proves if all pass:** dependency and runtime closure, capture
backend on this exact X server/panel combination, input injection, network
handshake, accept/unattended policy, and thermal stability.
**Still not proven:** long-duration reliability (>1 h), behaviour across
dock hotplug during an active session, reboot persistence until enabled in the
image, and multi-user login-screen support.

---

## 7. musl vs glibc — definitive answer

* The current pmOS image is **musl**: `/lib/ld-musl-aarch64.so.1` present;
  `/lib/ld-linux-aarch64.so.1`, `/lib/libc.so.6`, `/usr/lib/libsystemd.so.0`
  **absent** (**OBSERVED** live, `04-device-x-evidence.txt`).
* AnyDesk 8.1.1 arm64 requires `/lib/ld-linux-aarch64.so.1` (ELF interpreter),
  glibc symbol versions up to `GLIBC_2.35`, and `libsystemd.so.0` with
  `LIBSYSTEMD_209` symbols (**OBSERVED** from the binary).
* The previous session's gcompat attempt (**OBSERVED**,
  `artifacts/m2-validation/anydesk-libs-inspect-20261122.txt` and the
  preflight evidence) failed precisely at
  `Error loading shared library libsystemd.so.0` /
  `Error relocating …: sd_is_socket / sd_listen_fds not found`; with a stub
  `libsystemd.so.0` the binary aborted in `GLib-GIO` on D-Bus address
  resolution. gcompat is not a complete glibc ABI and cannot supply
  `ld-linux`+libsystemd semantics.
* There is no musl build of AnyDesk, and the vendor only publishes
  glibc-linked arm64 packages (**UPSTREAM**).

**Verdict: the musl/Alpine+gcompat route cannot work; the glibc Debian 13
rootfs is the only correct target.** This is the same conclusion as
`_established-facts.md` §7, re-confirmed against the `.deb`'s actual ELF.

---

## 8. Desktop application package set on Debian 13 arm64

All versions/sizes below are from the real `trixie`/`trixie-security` arm64
indexes (**OBSERVED**, `02-debian13-arm64-index-analysis.txt`); sizes are
`Installed-Size` in KiB (installed-on-disk estimate, before shared-file
deduplication).

### 8.1 Stage 3 — X11 + XFCE session (explicit minimal list; do NOT use metapackages)

| Package | Version | Installed KiB | Why |
|---|---|---|---|
| `xserver-xorg-core` | 2:21.1.16-1.3+deb13u4 | 6 693 | Xorg server; **ships `modesetting_drv.so` and `libglx.so`** (no separate modesetting package in trixie) |
| `xserver-xorg-input-libinput` | 1.5.0-1 | 190 | input (BT HID proven with libinput on pmOS) |
| `xserver-xorg-legacy` | 2:21.1.16-1.3+deb13u4 | 2 553 | only needed if X must start with root rights from tty (see §10 pitfalls) |
| `xinit` | 1.4.2-1+b2 | 127 | `startx`/`xinit` (proven launch pattern) |
| `x11-xserver-utils` | 7.7+11 | 1 189 | `xset`, `xmodmap`, etc. |
| `x11-utils` | 7.7+7 | 1 334 | `xdpyinfo`/`xwininfo` (missing on pmOS — useful for diagnostics) |
| `xterm` | 398-1 | 2 637 | proven pty wrapper for the XFCE session |
| `dbus` | 1.16.2-2 | 169 | system bus |
| `dbus-x11` | 1.16.2-2 | 151 | `dbus-launch` |
| `dbus-user-session` | 1.16.2-2 | 84 | per-user session bus (systemd user session) |
| `libpam-systemd` | 257.13-1~deb13u1 | 741 | logind session/seat for the tty+X session |
| `polkitd` | 126-2 | 701 | authorisation (needed for AnyDesk admin/global settings later) |
| `pkexec` | 126-2 | 97 | polkit exec helper |
| `xdg-utils` | 1.2.1-2 | 348 | desktop integration |
| `fonts-dejavu-core` | 2.37-8 | 2 292 | **Cyrillic-capable** base font |
| `xkb-data` | 2.42-1 | 6 911 | keyboard layouts |
| `xfce4-session` | 4.20.2-2 | 2 144 | session manager |
| `xfce4-panel` | 4.20.4-1 | 8 202 | panel |
| `xfce4-settings` | 4.20.1-1 | 6 109 | settings daemon |
| `xfwm4` | 4.20.0-1 | 3 215 | window manager |
| `xfdesktop4` | 4.20.1-1 | 931 | desktop |
| `xfce4-appfinder` | 4.20.0-2 | 1 029 | application menu |
| `xfce4-power-manager` | 4.20.0-1 | 673 | power/DPMS |
| `xfce4-notifyd` | 0.9.7-2 | 1 428 | notifications |
| `thunar` | 4.20.2-1+deb13u1 | 1 342 | file manager (already proven on pmOS) |
| `thunar-volman` | 4.20.0-1 | 940 | removable media |
| `tumbler` | 4.20.0-1 | 702 | thumbnails |
| *(optional, not needed for AnyDesk capture)* `libgl1-mesa-dri` + `mesa-libgallium` | 25.0.7-2+deb13u1 | 307 + 34 238 | software GL/EGL for GL clients; drags in `libllvm19` — defer unless a GL app is actually needed (server glamor already fails to hw-accelerate) |

Stage 3 closure: **349 packages, 627.4 MiB installed, 138.7 MiB download**
(Depends-only). Audio is Stage 3 **only where the hardware is actually
supported** — the internal speaker path and the HDMI-audio path must be
validated on hardware; do not add PipeWire/PulseAudio as a gate.

### 8.2 Stage 4 — desktop applications

| Package | Version | Installed KiB | Note |
|---|---|---|---|
| `xfce4-terminal` | 1.1.4-1 | 2 244 | pulls `libvte-2.91-0` (808 KiB) |
| `mousepad` | 0.6.3-1 | 2 050 | text editor |
| `ristretto` | 0.13.3-1 | 1 251 | image viewer |
| `xarchiver` | 1:0.5.4.25-2 | 1 746 | archive GUI |
| `thunar-archive-plugin` | 0.5.3-1 | 440 | integrate archives in Thunar |
| `xfce4-screenshooter` | 1.11.1-1 | 1 021 | screenshots |
| `xfce4-taskmanager` | 1.5.8-1 | 719 | process manager |
| `xfce4-clipman-plugin` | 2:1.6.6-1+b1 | 164 | clipboard |
| `xfce4-whiskermenu-plugin` | 2.9.2-1 | 1 059 | menu |
| `unzip` | 6.0-29+deb13u1 | 495 | archive tools |
| `zip` | 3.0-15+deb13u1 | 803 | archive tools |
| `7zip` | 25.01+dfsg-1~deb13u2 | 6 938 | **use `7zip`**; `p7zip-full` is only a 12 KiB transitional package in trixie |
| `file-roller` | 44.5-1 | 5 090 | optional GUI archives |
| `fonts-liberation2` | 1:2.1.5-3 | 15 | metric-compatible fonts (Cyrillic) |
| `fonts-noto-core` | 20201225-2 | 42 551 | broad Unicode incl. Cyrillic (optional; big) |
| `firefox-esr` | 153.5.1esr-1~deb13u1 | **281 509** | browser option A |
| `chromium` | 156.0.8078.79-1~deb13u1 | **301 680** | browser option B — pick ONE |
| `vlc` | 3.0.24-0+deb13u1 | 204 | metapackage; pulls its own dependency set |
| `mpv` | 0.40.0-3+deb13u1 | 3 470 | lighter media player |
| `x11vnc` | 0.9.17-1 | 1 963 | VNC fallback channel |
| `tigervnc-standalone-server` | 1.15.0+dfsg-2.1~deb13u1 | 3 050 | VNC fallback (alternative) |
| *(optional)* `libreoffice-writer` | 4:25.2.3-2+deb13u9 | 31 378 | optional office; closure 601.3 MiB / 212 pkgs |
| *(optional audio)* `pipewire` + `pipewire-pulse` + `wireplumber` + `alsa-utils` | 1.4.2-1 / 1.4.2-1 / 0.5.8-2 / 1.2.14-1 | 136 + 62 + 730 + 3 473 | only after audio hardware validation |

Full system (Stage 3 + Stage 4 set + AnyDesk): **561 packages,
1 317.9 MiB installed, 310.3 MiB download** — plus the AnyDesk payload
(46.6 MiB). For comparison, the musl-side `apk` simulation of the earlier
desktop set was 1 665 MiB / 817 packages; the Debian set is smaller because it
is a curated Depends-only list rather than every Alpine `-lang` subpackage.

**Deferred / optional:** LibreOffice (601 MiB closure), a second browser,
`fonts-noto-color-emoji` (11 MiB), `fonts-noto-core` (42 MiB) if Cyrillic
coverage from DejaVu/Liberation is enough, `file-roller` (if `xarchiver` +
`7zip` suffice), `vlc` vs `mpv` (pick one), audio stack (pending hardware
support), and anything that drags in a display manager.

**Cyrillic note:** `fonts-dejavu-core` (2.3 MiB) already covers Cyrillic; add
`fonts-liberation2` (15 KiB) for metric compatibility. No `-lang` package is
required for a Russian UI, only fonts; XFCE translation files are separate
`*-lang`/`*-l10n` packages if localized UI is wanted later.

---

## 9. Installation order and exact command sequence

Assumes the Stage 1 image exists (systemd + SSH, built by the parallel rootfs
work), `APT::Install-Recommends=false`, and the M2 module tree
`/lib/modules/7.0.0-sm8150-panel` copied in — never a Debian kernel.

```sh
# ---------- Stage 3: display + desktop ----------
apt-get update
apt-get install -y --no-install-recommends \
  xserver-xorg-core xserver-xorg-input-libinput \
  xinit x11-xserver-utils x11-utils xterm \
  dbus dbus-x11 dbus-user-session libpam-systemd polkitd pkexec xdg-utils \
  fonts-dejavu-core xkb-data \
  xfce4-session xfce4-panel xfce4-settings xfwm4 xfdesktop4 \
  xfce4-appfinder xfce4-power-manager xfce4-notifyd \
  thunar thunar-volman tumbler
# add ONLY if the proven startx-as-root pattern needs the legacy wrapper:
#   apt-get install -y --no-install-recommends xserver-xorg-legacy
#   /etc/X11/Xwrapper.config: allowed_users=console / needs_root_rights=yes

# ---------- Stage 4 apps (choose either firefox-esr OR chromium) ----------
apt-get install -y --no-install-recommends \
  xfce4-terminal mousepad ristretto xarchiver thunar-archive-plugin \
  xfce4-screenshooter xfce4-taskmanager xfce4-clipman-plugin \
  xfce4-whiskermenu-plugin unzip zip 7zip \
  fonts-liberation2 firefox-esr x11vnc

# ---------- Stage 4: AnyDesk (ranked method 1 or 2 from §4.5) ----------
# method 1 (vendor repo; vendor how-to)
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://keys.anydesk.com/repos/DEB-GPG-KEY \
  -o /etc/apt/keyrings/keys.anydesk.com.asc
chmod a+r /etc/apt/keyrings/keys.anydesk.com.asc
echo "deb [signed-by=/etc/apt/keyrings/keys.anydesk.com.asc] https://deb.anydesk.com all main" \
  > /etc/apt/sources.list.d/anydesk-stable.list
apt-get update && apt-get install -y anydesk
# method 2 (pinned local deb, apt resolves trixie Provides)
#   apt-get install -y ./anydesk_8.1.1-1_arm64.deb
# enable in the finished image (postinst is inert in a chroot):
systemctl --root=/ enable anydesk   # or: systemctl enable anydesk on first boot
```

Ordering rules:

1. **Stage 1 first**, validated, before anything in this document.
2. Stage 3 base + Xorg before the XFCE session components (apt handles order,
   but keep the explicit package list — no `xfce4`/`xorg` metapackages).
3. Stage 4 apps and AnyDesk only after Stage 3 is proven.
4. Reboot only between stages, never during a package transaction; after any
   change to boot-related files re-check SHA-256 of `boot_a` (project rule).
5. Never `apt-get install linux-image-arm64 flash-kernel` and never install
   `initramfs-tools` "just in case" — the kernel is the M2 image + copied
   module tree.

### 9.1 Pitfall list (with proof)

| Pitfall | Status / evidence |
|---|---|
| `apt` pulling `linux-image-*`, `flash-kernel`, `grub`, `u-boot`, `initramfs-tools` | **PROVEN ABSENT** from the Depends closure of the three sets (349/464/187 pkgs checked). These packages *do* exist in trixie (`linux-image-arm64 6.12.117-1`, `flash-kernel 3.109`, `grub-efi-arm64 2.12-9+deb13u4`, `u-boot-qcom 2025.01-3+deb13u1`, `initramfs-tools 0.148.4`, `abootimg 0.6-2`) and must be **excluded/pinned** explicitly; nothing requests them. |
| `xfce4` metapackage pulls `xorg` via Recommends | **OBSERVED**: `xfce4` `Depends:` contains no X server or DM, but `Recommends: … xorg`. With `--no-install-recommends` it is not pulled; **do not install `xfce4`/`xfce4-goodies` metapackages**, use the explicit list. |
| `task-xfce-desktop` pulls `lightdm` | **OBSERVED**: `task-xfce-desktop Depends: tasksel, task-desktop, xfce4, lightdm`. Never use `tasksel`/tasks in the image. |
| `xserver-xorg` metapackage | **OBSERVED**: depends on `xserver-xorg-video-all | xorg-driver-video` and `xserver-xorg-input-all | xorg-driver-input`, recommends `xserver-xorg-legacy` and `libgl1-mesa-dri`. Avoid it; use `xserver-xorg-core` (shipped modesetting+glx) + `xserver-xorg-input-libinput`. |
| Non-root X start from tty (proven pattern compatibility) | **UNTESTED on Debian.** pmOS ran Xorg as root. On Debian, `startx` as user needs either the logind session to grant DRM/input access or `xserver-xorg-legacy` (`Xwrapper.config`: `allowed_users=console`, `needs_root_rights=yes`). Decide with a Stage 3 experiment; installing `xserver-xorg-legacy` is safe (2.5 MiB, no kernel). |
| `systemd-resolved` conflict | **OBSERVED**: not in any proposed closure; only 6 archive packages reference it (cloud images/freedom-maker/libnss-resolve). Do not install it; do not install `resolvconf`/`openresolv` together. |
| BT HID input | Proven on pmOS with libinput 1.5.0; trixie's `xserver-xorg-input-libinput 1.5.0-1` uses the same driver family. Keep the BT kernel modules (already in the M2 module tree) and `uhid`; verify after Stage 3. |
| No PCI bus / Xorg autodetect | Device has no PCI; Xorg autoconfigured modesetting correctly on pmOS with an empty `/etc/X11/xorg.conf.d`. Keep it empty; do not add a `device`/`screen` section unless debugging. |
| Font dir warnings | pmOS lacked `/usr/share/fonts/TTF`; Debian ships proper font dirs once `fonts-dejavu-core`/`fonts-liberation2` are installed. |
| Debian kernel/modules | Never install a Debian kernel: copy `/lib/modules/7.0.0-sm8150-panel` (+ firmware) from the verified pmOS tree. `apt` may warn that no kernel is installed — harmless. |
| AnyDesk postinst in chroot | **OBSERVED**: inert when PID 1 ≠ systemd; unit must be enabled explicitly (`systemctl --root=/target enable anydesk`). |
| `p7zip-full` | **OBSERVED**: 12 KiB transitional package in trixie; use `7zip` (6.9 MiB). |
| Audio | Hardware support unproven; do not make PipeWire/PulseAudio a Stage-3 gate. HDMI audio via the dock is a separate bring-up item. |

---

## 10. Recovery channels

* **SSH (primary, already proven):** keep `openssh-server` in the Stage 1
  image; it is the only recovery channel that survived everything so far.
  Keep the canonical read-only key/known_hosts flow from
  `_established-facts.md` §9.
* **VNC (secondary, optional):** both packages exist in trixie/arm64:
  `x11vnc` (0.9.17-1, 1 963 KiB) and `tigervnc-standalone-server`
  (1.15.0+dfsg-2.1~deb13u1, 3 050 KiB) — **OBSERVED** availability. Use
  `x11vnc` for an existing XFCE `:0` session (simplest for a single-user
  console), `tigervnc-standalone-server` if a separate virtual session is
  wanted. Security posture: bind to `127.0.0.1` and tunnel over SSH
  (`ssh -L 5900:127.0.0.1:5900`), require an RFB password file with 0600 perms,
  never expose 5900 on the LAN/phone hotspot. x11vnc sees the same 3640×2340
  spanning screen as AnyDesk.
* **AnyDesk is not a recovery channel** until its incoming-session validation
  passes; never make it the only way into the device.

---

## 11. Open items / explicitly UNTESTED

1. **End-to-end apt install on real trixie arm64** (the one pending
   confirmation): the metadata analysis proves satisfiability via `Provides:`,
   standard dpkg semantics make it deterministic, but per the owner resource
   rule no emulated-arm64 install was run. One short-lived container when the
   build pipeline is idle is enough: `apt-get install ./anydesk_8.1.1-1_arm64.deb`
   then `ldd /usr/bin/anydesk` (expect 34/34 resolved) — **do not** use
   `--force-depends`, no dummy packages.
2. AnyDesk incoming session on real hardware (needs owner authorization; §6.1).
3. X authorization of the root service to the user's display on Debian
   (§5.4) — highest-risk unknown for the accept prompt.
4. Capture quality/framerate of the 3640×2340 spanning desktop on this
   software-GL X server; hotplug behaviour during an active session.
5. Debian-side non-root X start mode (logind vs legacy wrapper) — Stage 3
   experiment.
6. Audio path (internal speaker / dock HDMI) on Debian.
7. AnyDesk relay reachability from the Debian system on this network
   (outbound 443/80); ID/licence handshake.
8. Vendor GPG signature of the repo/`_gpgorigin` was not cryptographically
   validated offline (only SHA-256 match against the HTTPS-fetched vendor
   index).

---

## 12. Reproduction commands

```powershell
# offline .deb forensics (no Docker, no network)
python tools\debian-migration\desktop\10-offline-deb-forensics.py
#   -> artifacts\debian-migration\desktop\01-deb-forensics-offline.txt

# Debian 13 arm64 archive analysis (network: official Debian metadata only)
python tools\debian-migration\desktop\11-debian13-index-analysis.py
#   -> artifacts\debian-migration\desktop\02-debian13-arm64-index-analysis.txt

# live device X evidence (read-only SSH)
pwsh -File tools\debian-migration\desktop\04-device-x-evidence.ps1
#   -> artifacts\debian-migration\desktop\04-device-x-evidence.txt

# previous session's rootfs tar (lightweight container; run only when host idle)
docker run --rm --platform linux/arm64 -v "C:\AI\phone-to-desk:/w:ro" `
  -v "C:\AI\phone-to-desk\artifacts\debian-migration\desktop:/out" `
  debian:trixie-slim bash /w/tools/debian-migration/desktop/05-inspect-prior-rootfs.sh
```
