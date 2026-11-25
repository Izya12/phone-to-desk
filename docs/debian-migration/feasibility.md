# Phase A — Debian 13 arm64 migration feasibility for the OnePlus 7 GM1901

Status: offline feasibility audit, 2026-11-22. **No device modification was
performed.** Device facts were collected with bounded **read-only** queries over
the verified Wi-Fi SSH path; kernel facts come from the exact shipped M2
configuration and from the running kernel's sysfs/procfs.

Companion documents (read them for the detailed evidence):

| Document | Scope |
|---|---|
| [`kernel-systemd-audit.md`](kernel-systemd-audit.md) | full kernel ↔ systemd/Debian requirement matrix, config gaps, Debian-specific concerns |
| [`rootfs-storage-plan.md`](rootfs-storage-plan.md) | UFS/GPT/loop/initramfs chain, dual-rootfs design, custom initramfs, boot image |
| [`qualcomm-services.md`](qualcomm-services.md) | OpenRC → systemd service migration, rmtfs/qcom_pd_mapper/tqftpserv, gadget, charging |
| [`desktop-anydesk.md`](desktop-anydesk.md) | Xorg/XFCE, AnyDesk 8.1.1 arm64 dependency closure, desktop package set |
| [`reversible-test-plan.md`](reversible-test-plan.md) | offline validation harness, gates, the 12-item first physical test, rollback |
| [`_established-facts.md`](_established-facts.md) | shared ground truth with timestamps and evidence labels |

Evidence labels used throughout: **OBSERVED** (measured on this unit or in this
workspace), **UPSTREAM** (external source/reference), **INFERRED** (stated
basis), **UNTESTED**, **FAILED**.

---

## 1. Verdict

**Full native Debian 13 (trixie) arm64 as the primary root filesystem is
FEASIBLE on this device with the proven M2 kernel unchanged — subject to staged
validation; no Debian boot is claimed yet.**

> **Scope of this claim.** "Feasible" here means: every kernel capability that
> Debian 13 and systemd require was found present, and no architectural blocker
> was identified. It does **not** mean Debian has been booted, that systemd has
> been proven as PID 1 on the device, or that boot is complete. Those are
> hardware-verified facts that only the author's gate-approved test can
> establish. Until then the honest status is: **kernel-side FEASIBLE, runtime
> UNTESTED on hardware.**

* No kernel rebuild is required. No missing kernel capability was found that
  Debian 13 or systemd 257 needs.
* systemd can be PID 1: the cgroup v2 unified hierarchy is **already mounted and
  in exclusive use** on the running M2 boot, and every required namespace,
  seccomp/BPF facility, devtmpfs/tmpfs feature and boot filesystem is compiled
  in.
* The migration is a **userland replacement**, not a kernel/bring-up project.
  All hardware that works today (UFS HS-G3, internal AMOLED via DRM/DSI,
  external DP 2560×1080, Wi-Fi, Bluetooth HID, USB NCM SSH, charging) is driven
  by the M2 kernel and its 825 matched modules, which are preserved verbatim.
* **The staging operation is not free and not invisible.** The candidate
  architecture stores the Debian image as a file on the live postmarketOS root
  ext4 (207 GB free). Creating that file **is a modification of the working root
  filesystem** — it consumes space and changes its contents. It is
  *non-destructive* (existing files are not overwritten, no repartitioning, and
  it is removable), but it must not be described as leaving the system
  untouched, and it requires **separate GATE 1 owner authorization**. See
  [`rootfs-storage-plan.md`](rootfs-storage-plan.md) §storage safety model.
* Acceptance is **staged**, not one big first boot: STAGE 1 is a minimal Debian
  (systemd PID 1, rw root, initramfs handoff, USB NCM SSH, matched modules, basic
  networking/logging). Desktop and applications come only after the minimal
  system is proven. See §6.
* The one requirement that genuinely needs new work is **Qualcomm userspace
  service migration** (rmtfs, qcom_pd_mapper, tqftpserv, MPSS/WLFW, gadget DHCP,
  zram) from OpenRC to systemd, and the transplant of the verified firmware and
  module trees. Both are bounded, well-understood engineering tasks — not open
  research questions.
* AnyDesk 8.1.1 has a **metadata-only** incompatibility with trixie (its
  `Depends` uses pre-`t64` package names). The runtime SONAMEs are unchanged, so
  a supported resolution exists, but AnyDesk is a STAGE 4 item, is **not** a
  first-boot blocker, and must never compromise the base system. No
  `--force-depends`, dummy package or binary patching is acceptable as a
  default. Detail in `desktop-anydesk.md`.

The remainder of this document states exactly what was checked, what the precise
gaps are, and what the conditions of success are.

---

## 2. What "full native Debian" requires from the kernel

systemd documents a minimum kernel feature set. Each item was checked twice:
the compiled-in value from `build/m2-dp2p/config-m2-dp2p.aarch64`, and the live
state on the running M2 boot.

| Requirement | Config (OBSERVED) | Live state (OBSERVED) | Verdict |
|---|---|---|---|
| cgroup v2, unified | `CONFIG_CGROUPS=y`, `CGROUP_*` controllers | `cgroup2 /sys/fs/cgroup … nsdelegate`; `cgroup.controllers = cpuset cpu io memory hugetlb pids` | **PASS** |
| no controller pinned to v1 | — | `/proc/cgroups`: every controller `hierarchy 0` | **PASS** |
| namespaces | `NAMESPACES=y` + NET/PID/USER/IPC/UTS/TIME | all 11 entries in `/proc/self/ns/` | **PASS** |
| seccomp / filter / BPF | `SECCOMP=y`, `SECCOMP_FILTER=y`, `BPF_SYSCALL=y`, `CGROUP_BPF=y` | `actions_avail` = full set; `Seccomp: 0` (no filter yet) | **PASS** |
| devtmpfs (+automount) | `DEVTMPFS=y`, `DEVTMPFS_MOUNT=y` | `/dev` mounted `devtmpfs` | **PASS** |
| tmpfs + ACL + xattr | `TMPFS=y`, `TMPFS_POSIX_ACL=y`, `TMPFS_XATTR=y` | `/run`, `/tmp`, `/dev/shm` on tmpfs | **PASS** |
| autofs | `AUTOFS_FS=y` | n/a until used | **PASS** (compiled in) |
| inotify / fanotify / fhandle | `INOTIFY_USER=y`, `FANOTIFY=y`, `FHANDLE=y` | used by udev today | **PASS** |
| eventfd/timerfd/signalfd/epoll | `SIGNALFD=y`, `TIMERFD=y`, `EPOLL=y` | — | **PASS** |
| loop + overlay | `BLK_DEV_LOOP=y`, `OVERLAY_FS=m` | `loop0` in use; overlay module present in the 825 tree | **PASS** (module) |
| boot filesystems | `EXT4_FS=y`, `VFAT_FS=y`, `EFI_PARTITION=y` | root + /boot are ext4/ext2 | **PASS** |
| PSI (systemd-oomd, memory pressure) | `CONFIG_PSI=y` | `/proc/pressure/cpu` readable | **PASS** |
| audit | `CONFIG_AUDIT=y` | present | **PASS** |
| netfilter/conntrack (firewalld/nftables) | `NETFILTER=y`, `NF_CONNTRACK=m` | `nftables` service runs today | **PASS** (module) |
| vt/console | `VT=y`, `VT_CONSOLE=y`, `TTY=y`, `UNIX98_PTYS=y` | tty1 session active | **PASS** |
| BSD `MSDOS_PARTITION` | **NOT SET** | not needed: the layout is GPT/`EFI_PARTITION` only | **PASS** (not required) |

Full matrix and Debian-package cross-checks: [`kernel-systemd-audit.md`](kernel-systemd-audit.md).

**Conclusion of the matrix: there is no missing kernel capability that blocks
systemd or a Debian userspace.** The M2 kernel is, if anything, over-provisioned
for this purpose (it carries BTRFS, F2FS, NFS, XFS, exFAT, dm-crypt).

---

## 3. Precise gaps and deviations (complete list)

These are the *only* differences found, each with its real impact. None is a
blocker; each is either a non-issue or a documented adaptation.

| # | Observation | Impact | Disposition |
|---|---|---|---|
| G1 | `SECURITY_APPARMOR` NOT SET, `SECURITY_SELINUX` absent; LSM list is `landlock,lockdown,yama,loadpin,safesetid,ipe,bpf` | Debian ships AppArmor profiles and enables `apparmor.service`; the LSM will simply be inert | **Cosmetic.** Optional: mask `apparmor.service` or accept a harmless failed unit. No functional loss for this desktop. Ubuntu-style AppArmor confinement of user apps is unavailable. |
| G2 | `MODULE_SIG` NOT SET | Debian does not require signed modules for out-of-tree modules it does not ship | **Non-issue.** Mandatory for the M2 tree to load at all; do **not** enable. |
| G3 | `FW_LOADER_USER_HELPER` NOT SET (`FW_LOADER=y`, `EXTRA_FIRMWARE=""`) | Debian's udev loads firmware directly from `/lib/firmware` — exactly the supported modern path | **Non-issue**, *provided* the verified firmware tree is transplanted. |
| G4 | `CONFIG_CFG80211_WEXT` NOT SET | Legacy Wireless Extensions unavailable; NetworkManager/wpa_supplicant use nl80211, which works today | **Non-issue.** |
| G5 | `CONFIG_DETECT_HUNG_TASK` NOT SET, `CONFIG_PANIC_TIMEOUT=0`, `PANIC_ON_OOPS` NOT SET | A panic or hang leaves the phone **hung with no automatic reboot** and no hung-task detector | **Operational risk, not compatibility.** Recovery is a long power-press. The test plan therefore mandates host-side heartbeat/dmesg capture and treats "USB disappearance ≠ boot". |
| G6 | `CONFIG_DM_VERITY` NOT SET, `CONFIG_MSDOS_FS` NOT SET, `CONFIG_HARDENED_USERCOPY` NOT SET, `ZSWAP` off | Irrelevant: Android AVB/dm-verity is not used; no FAT/MBR layout exists; zram swap is done in userspace today | **Non-issue.** |
| G7 | No Debian kernel, no `linux-image-*`, no `flash-kernel` | Debian expects to manage its own kernel on normal hardware; here the kernel is *externally* provisioned in `boot_a` | **By design.** Must be enforced in the rootfs (see §5). |
| G8 | Kernel release `7.0.0-sm8150-panel` is not a Debian ABI release | `apt` must never try to satisfy a kernel dependency automatically | **By design.** Rootfs pins/omits kernel packages. |
| G9 | `CONFIG_ARM64_VA_BITS=52`, 4 KB pages | Unusual for phones, but the kernel boots and runs today; userspace is unaffected | **Non-issue**, noted for completeness. |
| G10 | Root filesystem will be a **loop device backed by a file inside another loop-mounted ext4** | Nested loop depth 2 | **INFERRED workable** (standard Linux capability, `BLK_DEV_LOOP=y` built in). This is the single most novel element of the design and is explicitly exercised by the offline validation and the first test boot; see `rootfs-storage-plan.md`. |

**No kernel configuration change is required or recommended.** The mission said
not to rebuild the kernel unless necessary — it is not necessary.

---

## 4. Subsystem feasibility

| Subsystem | Verdict | Basis |
|---|---|---|
| PID 1 / systemd | **FEASIBLE** | cgroup v2 unified live, all namespaces/seccomp/tmpfs/devtmpfs present (§2) |
| apt/dpkg/glibc | **FEASIBLE** | ordinary arm64 userspace; nothing kernel-specific; glibc is the *reason* for the migration (AnyDesk) |
| Initramfs → switch_root | **FEASIBLE, custom initramfs needed** | current pmOS initramfs resolves a GPT PARTUUID on the userdata block device; the Debian image is a *file*, so a small purpose-built `/init` must mount the nested loop chain. Design in `rootfs-storage-plan.md` |
| Storage / no repartition | **FEASIBLE** | root ext4 has **207 GB free**; a 20 GB sparse image needs no layout change at all |
| Modules (M2 ABI) | **FEASIBLE** | 825 modules, vermagic `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`, kmod 34.z in trixie reads zstd modules; tree is copied verbatim |
| Firmware | **FEASIBLE** | 87.4 MB verified `/lib/firmware` (ath10k WCN3990, qca BT rampatch/NVM, qcom/sm8150, regulatory.db) is portable as-is; kernel loads from `/lib/firmware` directly |
| udev / device init | **FEASIBLE** | `systemd-udevd` is the same design as the udev running today; kernel uevents + devtmpfs verified |
| DRM/KMS + Xorg | **FEASIBLE** | `msm_dpu`, `card0-DSI-1` 1080×2340 and `card0-DP-1` 2560×1080 both proven under Xorg 21.1 modesetting on M2; Debian trixie ships the same Xorg line |
| Wi-Fi | **FEASIBLE** | `ath10k_snoc` + WCN3990 firmware proven; NetworkManager is the same component |
| Bluetooth | **FEASIBLE, critical path** | BlueZ + `hci_uart`/`btqca` proven; **but it is the only local input** (§4.1) |
| Audio | **CONDITIONAL** | kernel has `snd_soc_core`, `snd_soc_hdmi_codec` modules; no speaker/headset codec was validated in this phase → mark UNTESTED, do not promise sound |
| Charging / battery | **FEASIBLE** | real nodes are `qcom-battery` and `pm8150b-charger` (not `/sys/class/power_supply/battery`) — see facts §5 |
| Qualcomm services | **CONDITIONAL** | the real integration work: see `qualcomm-services.md` |
| USB NCM SSH recovery | **FEASIBLE, mandatory** | configfs gadget `g1` + `ncm.usb0` proven; must be re-created under systemd early enough |
| AnyDesk | **FEASIBLE (install) / UNTESTED (incoming)** | glibc + `libsystemd.so.0` available natively on trixie; incoming session needs network + owner decision |
| Desktop apps | **FEASIBLE** | all requested apps exist as official Debian arm64 packages (`desktop-anydesk.md`) |
| Independent boot (no PC) | **FEASIBLE in principle** | the kernel is in `boot_a`, root on internal UFS; a permanent deployment would still need an authorized `boot_a` write in a later phase (§5.3) |

### 4.1 The input-device finding that shapes the whole plan

**OBSERVED:** under M2 the only input devices are `pm8941_pwrkey` plus the two
Bluetooth HID endpoints. **The internal touchscreen is not bound** (no i2c touch
device; only `fsa4480` sits on i2c). Therefore:

* A Debian session whose Bluetooth stack fails has **no local input** — no
  touchscreen fallback, no USB keyboard unless the dock is attached.
* Wi-Fi SSH and USB NCM SSH are not "nice to have"; they are the **required
  recovery channels** for the first physical test and beyond.
* Bluetooth bring-up (`hci0` + QCA firmware + BlueZ) is a **first-boot critical
  path**, ranked with the display.

This does not threaten feasibility, but it changes the risk model and is why the
test plan puts USB SSH reachability *before* the desktop gates.

---

## 5. Conditions of success (all Debian-side)

These are the design constraints the migration artifacts enforce. None is a
kernel change.

1. **Preserve the M2 kernel and its ABI.** Never install a Debian kernel
   (`linux-image-*`), never install `flash-kernel`, never let a package own
   `/boot` in a way that could touch an Android boot image. The Debian image
   keeps `/lib/modules/7.0.0-sm8150-panel` (825 modules, copied verbatim) and
   no other modules tree.
2. **Transplant the verified firmware tree** (`/lib/firmware`, 87.4 MB) rather
   than trusting a Debian firmware package to carry the exact WCN3990 blobs that
   work on this board.
3. **Re-express the Qualcomm startup order in systemd.** The kernel needs
   `qcom_pd_mapper` loaded and `rmtfs` running early for modem/WLAN bring-up;
   `tqftpserv` for the firmware services; the USB gadget for recovery. Detail and
   unit files in `qualcomm-services.md`.
4. **Keep the proven desktop launch pattern.** The working pattern today is
   `agetty -a` autologin on tty1 → `.profile` → `startx` → `dbus-run-session --
   xfce4-session`, because a plain `startxfce4` from a non-tty context hits
   SIGTTIN. Debian can use the same mechanism or a display manager; the
   comparison and recommendation are in `qualcomm-services.md` /
   `desktop-anydesk.md`. The Xorg `modesetting` driver on `card0-DSI-1` must be
   configured (no PCI bus; autodetect alone is not enough everywhere).
5. **Honest staging, not "nothing changes".** Debian is prepared entirely
   offline as an ext4 image. Testing it requires two separate, separately
   authorized device operations: **GATE 1** placing the image file on the live
   root filesystem (a real modification: consumes space, must be removable
   without residue) and **GATE 2** one temporary `fastboot boot` of a
   purpose-built boot image (no partition write). `boot_a` is not written in
   this phase.
6. **Rollback must remain trivial.** No partition is written, no slot is
   switched, no existing file is overwritten and `boot_a` is unchanged, so a
   plain reboot returns to the working M2 + pmOS system once Debian selection is
   not requested; GATE 1's file is then removable to reclaim the space. The
   custom boot image also carries a controlled **fallback to the original pmOS
   boot path** if Debian mounting or startup fails. See
   `reversible-test-plan.md`.

### 5.1 What would falsify the verdict

* A systemd unit or Debian package that *requires* a kernel feature found
  absent in the full matrix (`kernel-systemd-audit.md`) — none was found.
* The nested-loop root failing to survive `switch_root` on this kernel
  (INFERRED workable, must be proven by the test boot).
* Qualcomm services that cannot be started early enough under systemd to bring
  up Wi-Fi/BT before the desktop (bounded engineering risk, not a capability
  gap).
* Any incoming-AnyDesk requirement that depends on hardware or kernel support
  that is absent (UNTESTED; needs owner decision to validate).

### 5.2 Explicit non-goals of this phase

No `fastboot` action, no reboot, no flash, no partition change, no package
installation on the device, no touching slot B, no change to the working
Wi-Fi/Bluetooth/display configuration. Producing the offline rootfs and the
candidate boot image is preparation, not deployment.

### 5.3 Independence and permanence (later phases)

Today the phone already boots Linux from internal UFS with no PC connected
(bootloader → `boot_a` → kernel → pmOS root). Replacing the *rootfs* does not
change that chain, so "independent native Linux boot without a connected PC" is
preserved by construction. A **permanent** Debian deployment would eventually
require an authorized `boot_a` write of a Debian-aware boot image (Phase 6 in
`ONEPLUS7-LINUX-PLAN.md`); this phase deliberately stops before any write.

---

## 6. Staged acceptance and approval gates (owner directive)

The migration is deliberately split so that a failure at each level is cheap and
diagnosable. No stage may depend on a later stage to boot.

| Stage | Content | Proven by |
|---|---|---|
| **STAGE 1 — minimal Debian** | native Debian arm64 rootfs, systemd as PID 1, **root filesystem read-write**, working initramfs→systemd handoff, USB NCM recovery + SSH, correct matched M2 modules loaded, basic networking and logging | GATE 2 + GATE 3 |
| **STAGE 2 — hardware integration** | Qualcomm firmware/services (rmtfs, qcom_pd_mapper, tqftpserv, MPSS/WLFW), Wi-Fi, Bluetooth, DSI/DRM internal display, DisplayPort/HDMI, charging and thermal monitoring | GATE 4 (in-Debian) |
| **STAGE 3 — desktop** | Xorg, XFCE, keyboard and mouse, internal + external display, audio where the hardware supports it | GATE 4 (continues) |
| **STAGE 4 — applications** | AnyDesk and the other requested Debian desktop applications | GATE 4 (continues) |

AnyDesk and the full XFCE environment are **not** prerequisites of the first
Debian boot and must not gate it.

Approval gates — each one is a separate, explicit owner authorization, and
nothing in this phase authorizes any of them:

| Gate | Operation | Device impact |
|---|---|---|
| **GATE 0** | offline artifacts validated (no device access) | none |
| **GATE 1** | place the prepared Debian image on the phone | **modifies the live rootfs** (new file, consumes space; reversible) |
| **GATE 2** | one temporary `fastboot boot` of the prepared image | no partition write; volatile |
| **GATE 3** | validate native systemd, storage and SSH recovery | none beyond the running test boot |
| **GATE 4** | validate hardware, desktop and applications | none beyond the running test boot |
| **GATE 5** | consider permanent deployment | separate authorization later; not prepared here |

Prohibited at every gate: writing `boot_a` (except in a future authorized
GATE 5), any A/B slot change, any `_b` partition, any partition-table change,
any Android NV/persist modification, and any installation on the live
postmarketOS system.

---

## 7. Summary answers

1. **Does M2 support Debian 13 and systemd requirements unchanged?**
   **Kernel-side yes.** cgroup v2 unified (live), full namespaces,
   seccomp+filter, devtmpfs, tmpfs(+ACL/XATTR), autofs, loop, ext4,
   overlay(module), PSI, audit, netfilter — all present. No kernel rebuild
   required. Runtime systemd-on-device remains UNTESTED until GATE 3.
2. **What kernel/config changes are needed?**
   **None.** Ten deviations were catalogued (§3); all are either non-issues or
   Debian-side adaptations. The only operational caveats are panic/hang
   behaviour (no auto-reboot, no hung-task detector) and the absence of
   AppArmor/SELinux confinement.
3. **Which non-destructive rootfs strategy is selected?**
   A standalone **sparse ext4 image file** on the existing root ext4 (207 GB
   free), mounted through a nested loop by a **wrapped initramfs** in a
   **temporary `fastboot boot` image** — no repartitioning, no `boot_a` write,
   controlled fallback to pmOS, removable for full rollback. Placing the file is
   itself a GATE 1 device modification. Detail: `rootfs-storage-plan.md`.
4. **What is the exact first owner-approved test?**
   **GATE 1** (store the validated STAGE 1 image on the phone — a real but
   reversible rootfs modification), then **GATE 2** one temporary
   `fastboot boot` with the owner physically present, a fresh battery reading
   ≥ 60 %, and rollback ready. Exact commands and pass/fail criteria:
   `reversible-test-plan.md`.
