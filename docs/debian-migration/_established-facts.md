# Phase 5 — Established facts (shared ground truth)

Status: written 2026-11-22 ~17:40 local by the lead after reading
`AGENTS.md`, `docs/SESSION_HANDOFF.md` (all 797 lines), `ONEPLUS7-LINUX-PLAN.md`,
`docs/m2-preflight-review.md` evidence, and running a **read-only** device
inventory (`artifacts/debian-migration/device-inventory-20261122.txt`).

Treat this file as authoritative for the migration work. Do not re-derive it.
Label every finding **OBSERVED / UPSTREAM / INFERRED / UNTESTED / FAILED**.
No document may claim hardware behaviour that was not physically observed.

---

## 1. Device and current boot state (OBSERVED, read-only, 2026-11-22 ~12:29Z)

| Item | Value |
|---|---|
| Device | OnePlus 7 GM1901 `guacamoleb`, serial `37d5a1f7`, SM8150 |
| Active slot | `a` (`androidboot.slot_suffix=_a`) — slot B is protected, never touch |
| boot_a image | **M2** `build/m2-dp2p/boot-m2-dp2p.img`, SHA-256 `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`, 27 590 656 B (flashed once, GATE A PASS) |
| Running kernel | `7.0.0-sm8150-panel #5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026 aarch64` (M2 matched kernel) |
| Modules | 825 `.ko.zst` at `/lib/modules/7.0.0-sm8150-panel` (17.9 MB, depmod regenerated with kmod 34.3); 61 modules currently loaded |
| Userland | Nura edge (`ID=nura`, `ID_LIKE=alpine`), musl, OpenRC, 629 apk packages |
| init | `/sbin/init -> /bin/busybox` (OpenRC via BusyBox init + `/etc/inittab`) |
| Desktop | Xorg 21.1.26 modesetting + XFCE 4.20 running on tty1 (autologin via agetty), DSI-1 1080x2340, DP-1 2560x1080 when dock attached |
| Network | `wlan0` 10.187.1.109/24 UP (SSH works), `usb0` 172.16.42.1/16 (only when the dock is NOT attached) |
| Bluetooth | `hci0` UART, QCA `crbtfw21.tlv`+`crnv21.bin`, BT keyboard+mouse paired and working |
| Battery gate | owner policy **≥ 60 %** plus stable voltage and safe temperature before any hardware operation |

## 2. Storage chain (OBSERVED) — this is the decisive Phase B fact

```
/dev/sda            UFS LUN, whole-device Android GPT, 251 532 410 880 B (234.3 GiB)
└─ sda19            userdata, 243 561 607 168 B — holds the pmOS GPT image
   └─ loop0         losetup -a:  /dev/loop0: []: (/dev/sda19)
      ├─ loop0p1    503 316 480 B   ext2   mounted /boot  (449.6 M size, 70.5 M used, 355.1 M free)
      └─ loop0p2  243 049 881 600 B ext4   mounted /      (220.0 G size, 1.6 G used, **207.0 G free**)
```

* `loop0` is backed by the **block device** `/dev/sda19`, not by a file.
* The pmOS installation lives in a **GPT nested inside sda19**; the outer GPT
  (sda1..sda19) is the Android partition table.
* Root ext4 has **207 GB free** and 26.7 M free inodes → a second, independent
  rootfs image can be staged as a **sparse file on the existing ext4 without
  repartitioning anything**.
* `zram0` (11.8 GB, swap) exists; `sdb`, `sdc`, `sdd`, `sde`, `sdf` are Android
  dynamic partitions / other LUNs — do not touch.

## 3. Boot / switch_root chain (OBSERVED from cmdline + prior initramfs audit)

* Kernel cmdline (boot_a header + bootloader): `quiet splash … pmos_boot_uuid=2c7390a1-0a2c-45ac-a723-457f7fd3dd65 pmos_root_uuid=1068bfc7-40ba-43ec-89d3-d3be21571a70 pmos_rootfsopts=defaults root=PARTUUID=764f4c5b-… skip_initramfs ro init=/init`.
* The boot image carries a **postmarketOS mkinitfs** ramdisk, zstd-newc,
  SHA-256 `6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe`,
  10 464 295 B — byte-identical in Stage A, DP-2p and M2 images.
* It is **self-contained**: `init` jumps to `init_2nd.sh` before stage-1 module
  handling. It bundles only 3 modules for the OLD `7.0.0-sm8150` release
  (evdev, uinput, xfs); none is on the mandatory boot path.
* `mount_subpartitions()` does the `losetup -Pf` on the userdata partition and
  resolves subpartitions by `pmos_boot_uuid` / `pmos_root_uuid`, then
  `mount_root_partition()` mounts `$partition` and switch_roots.
* Everything needed before switch_root is **built into the M2 kernel**:
  `SCSI_UFSHCD=y, SCSI_UFS_QCOM=y, EFI_PARTITION=y, BLK_DEV_LOOP=y, EXT4_FS=y,
  RD_ZSTD=y, USB_GADGET=y, USB_CONFIGFS=y, USB_LIBCOMPOSITE=y, USB_F_NCM=y,
  USB_DWC3=y, USB_DWC3_QCOM=y, DRM_MSM=y, DRM_MSM_DSI=y, DRM_MSM_DP=y,
  PSTORE=y, PSTORE_RAM=y, MODULES=y, MODULE_COMPRESS_ZSTD=y`.
* `fastboot boot <image>` (temporary RAM boot, **no partition write**) is already
  proven on this unit (`boot-dp2p-btf.img`, 2026-11-22 11:07).

## 4. Kernel capabilities relevant to systemd/Debian (OBSERVED from `build/m2-dp2p/config-m2-dp2p.aarch64`)

Already `=y` unless noted:
`DEVTMPFS`, `DEVTMPFS_MOUNT`, `TMPFS`, `TMPFS_POSIX_ACL`, `TMPFS_XATTR`,
`CGROUPS`, `CGROUP_DEVICE/FREEZER/SCHED/PIDS/PERF/BPF/CPUACCT`, `MEMCG`,
`CPUSETS`, `NAMESPACES` (+NET/PID/USER/IPC/UTS), `SECCOMP`, `SECCOMP_FILTER`,
`INOTIFY_USER`, `FHANDLE`, `FANOTIFY`, `SIGNALFD`, `TIMERFD`, `EPOLL`,
`BLK_DEV_LOOP`, `BLK_DEV_BSG`, `EXT4_FS`, `VFAT_FS`, `SQUASHFS`, `PROC_FS`,
`SYSFS`, `UNIX`, `DEBUG_FS`, `CONFIGFS_FS`, `AUTOFS_FS`, `MSDOS_PARTITION`,
`EFI_PARTITION`, `NETFILTER`, `AUDIT`, `SYSVIPC`, `POSIX_MQUEUE`, `KEYS`,
`BPF_SYSCALL`, `BINFMT_ELF`, `MODULES`, `FW_LOADER`, `EFI`, `SMP`, `PREEMPT`,
`SWAP`, `PM`, `SUSPEND`, `CPU_FREQ`, `THERMAL`, `DRM`, `DRM_KMS_HELPER`,
`DRM_FBDEV_EMULATION`, `FB`, `FRAMEBUFFER_CONSOLE`, `HID`, `USB_GADGET`,
`USB_CONFIGFS`, `RFKILL`, `WIRELESS`, `WLAN`.
Loadable (`=m`): `OVERLAY_FS`, `NF_CONNTRACK`, `IPV6`, `BRIDGE`, `VETH`,
`MACVLAN`, `ZRAM`, `BINFMT_MISC`, `INPUT_EVDEV`, `BT`, `BT_HCIUART`,
`CFG80211`, `MAC80211`, `ATH10K`, `ATH10K_SNOC`.
**NOT set:** `FW_LOADER_USER_HELPER`, `SECURITY_APPARMOR`, `SECURITY_SELINUX`
(absent), `CFG80211_WEXT`, `HIBERNATION`, `MEMORY_HOTPLUG`, `MTD`, `MODULE_SIG`.
LSM order is `landlock,lockdown,yama,loadpin,safesetid,ipe,bpf`.

Live confirmation of the runtime side (OBSERVED on the running M2 boot):

* `cgroup2 /sys/fs/cgroup cgroup2 rw,nosuid,nodev,noexec,relatime,nsdelegate`
  is **already mounted as the unified hierarchy**.
* `/sys/fs/cgroup/cgroup.controllers` = `cpuset cpu io memory hugetlb pids`
  (the controllers that matter for systemd are present; `cpu`/`memory`/`io`/
  `pids` are the systemd-critical ones).
* `/proc/cgroups` shows all legacy controllers with `hierarchy 0` = none of them
  is mounted in a v1 hierarchy (no controller is pinned to hierarchy > 0).
* seccomp: `/proc/sys/kernel/seccomp/actions_avail` =
  `kill_process kill_thread trap errno user_notif trace log allow`.
* All 11 namespaces present in `/proc/self/ns/` (user, pid, net, ipc, uts, mnt,
  cgroup, time).
* `/proc/pressure/*` (PSI) exists → `CONFIG_PSI=y`.
* `udevd`/`udevadm` present and the udev database is populated.
* DRM: `card0-DSI-1 connected`, `card0-Writeback-1 unknown`, driver `msm_dpu`,
  `drm 1.1.0 20060810`.
* Only `remoteproc0` shows `running` (that is the ADSP instance structure;
  verify which one before writing services).
* `/dev/qrtr*` and `/sys/bus/qrtr` do **not** exist (qrtr is used through
  AF_QIPCRTR sockets, not a /dev node).

## 5. Firmware / module / Qualcomm userspace inventory (OBSERVED)

* `/lib/firmware` = **87.4 MB** total; contains `ath10k/`, `qca/`,
  `qcom/sm8150/`, `regulatory.db`, `regulatory.db.p7s`. This entire tree must be
  reproduced in the Debian rootfs (Debian's `firmware-qcom-*` packages may not
  match the proven blobs — prefer copying the verified tree, then compare).
* Running Qualcomm userspace (OpenRC): `rmtfs` (`/usr/bin/rmtfs -s -P -r`),
  `tqftpserv` (`/usr/bin/tqftpserv --`), `qcom_pd_mapper` (kernel module, loaded
  from `/etc/modules-load.d`), `qrtr_smd`, `qcom_q6v5_pas`, `qcom_sysmon`,
  `ath10k_snoc`, `ath10k_core`, `snd_soc_hdmi_codec`, `typec_displayport`,
  `rpmsg_ctrl`, `qcom_wdt`.
* `/etc/modules-load.d` currently loads `af_packet`, `ipv6`, `uhid`,
  `qcom_pd_mapper`.
* OpenRC runlevels (must be re-expressed as systemd units):
  * sysinit: `devfs, udev, dmesg, udev-trigger, systemd-sysusers,
    udev-settle, systemd-tmpfiles-setup-dev-early, systemd-tmpfiles-setup-dev`
  * boot: `osclock, modules, swclock-offset-boot, sysctl, tmpfs, bootmisc,
    systemd-tmpfiles-setup, hostname, tqftpserv, logbookd(CRASHED),
    unudhcpd.usb0`
  * default: `cgroups, swapfile, postmarketos-zram-swap, rfkill, dbus, haveged,
    wpa_supplicant, udev-postmount, bluetooth, rmtfs, nftables,
    networkmanager, routewrangler, chronyd, sleep-inhibitor, sshd, local`
  * needed/wanted: `sysfs, fsck, root, localmount`
* `postmarketos-zram-swap` (zram0, 11.8 GB) and `unudhcpd.usb0` (USB NCM DHCP)
  are the two non-obvious ones that MUST be ported for the recovery path.
* Thermals: 28 thermal zones; CPU cluster zone reads 39–43 °C idle.
* **Power supply nodes (OBSERVED 2026-11-22 ~12:36Z, node names confirmed):**
  `/sys/class/power_supply/battery/` does **not** exist. The real nodes are
  * `qcom-battery` — type Battery, `capacity=60`, `voltage_now=4219227` (µV),
    `temp=240` (tenths °C = 24.0 °C), `status=Charging`
  * `pm8150b-charger` — type USB, `status=Charging`, `voltage_now=4485456`,
    `online=1`
  * `tcpm-source-psy-c440000.spmi:pmic@2:typec@1500` — type USB,
    `voltage_now=5000000`, `online=1`
  Any Debian power/battery integration (UPower, XFCE power manager, scripts)
  must use these exact node names.
* **Battery was at 60 % at the 12:36Z read — exactly the owner's authorization
  floor.** Any future hardware operation needs a fresh reading ≥ 60 % with the
  charger connected; do not assume it is safe because it was 89 % earlier.
* **Input reality (OBSERVED, important for desktop feasibility):**
  `/proc/bus/input/devices` lists only three devices — `pm8941_pwrkey`
  (event0), `BT5.2 Mouse` (event1) and `BT5.2 Mouse Keyboard` (event2).
  **The internal touchscreen is NOT active under M2**: no i2c touch node is
  bound (only `0-0042 fsa4480` and the two non-touch i2c adapters appear), even
  though `nt36523_ts.ko.zst` / `edt-ft5x06.ko.zst` / `hid-multitouch` exist in
  the module tree. Consequence: the desktop's only local input is the Bluetooth
  keyboard/mouse (or USB HID through the dock). A Debian first boot with a dead
  or unpaired BT stack has **no local input at all** → SSH (Wi-Fi, or USB NCM)
  must be treated as the mandatory recovery channel, and BT bring-up is a
  first-boot critical path.
* USB gadget (OBSERVED): configfs gadget `g1` with function `ncm.usb0`, strings
  and `os_desc` present, UDC bound → reproduces the 172.16.42.1/16 USB SSH path.
* `/etc/deviceinfo` = `deviceinfo_flash_kernel_on_update="false"` +
  `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"` (boot-deploy flashing
  disabled; keep it that way).
* `pmos` uses **sudo-rs with interactive password**; a restricted passwordless
  helper `/usr/local/sbin/pstore-export-ro` exists for pstore reads only.

## 6. Build environment (OBSERVED on the Windows host)

* Docker 29.8.0, daemon running, `linux/x86_64`, **network to
  deb.debian.org = HTTP 200**, and **arm64 binfmt + qemu-aarch64 installed and
  executing** (`docker run --platform linux/arm64 debian:trixie-slim` returns
  `aarch64`, `/lib/ld-linux-aarch64.so.1` present).
* WSL `Debian` distro exists but its outbound apt network currently fails —
  do not depend on WSL; use Docker.
* Host has Python 3.12, Git, curl. `debootstrap`, `mmdebstrap`, `qemu-user`
  are NOT on the Windows host (they run inside containers).
* Existing host-side kernel tooling: `build/kernel-src` (Linux source tree),
  `tools/mk_android_bootimg_v2.py` (builds Android v2 boot images),
  `tools/kernel-matched/build-matched-kernel.sh`.

## 7. Prior-session AnyDesk finding (OBSERVED, musl side — reuse, do not redo)

`artifacts/m2-validation/anydesk-libs-inspect-20261122.txt`: the official
AnyDesk 8.1.1 arm64 `.deb` (`artifacts/anydesk/anydesk_8.1.1-1_arm64.deb`,
17 040 846 B) needs `libc.so.6`, `ld-linux-aarch64.so.1` and `libsystemd.so.0`
— all **MISSING** on Alpine/musl (only `gcompat` shims exist). This is the
concrete reason a glibc Debian rootfs is the correct target. A musl chroot is
not a solution.

## 8. Absolute safety boundaries for every agent

1. **No device writes.** Read-only SSH queries only. No sudo, no reboot, no
   fastboot, no flash, no partition or filesystem modification, no package
   install on the device.
2. Never touch slot B, `set_active`, A/B metadata, Android NV/persist/fsg/
   modemst partitions, or the userdata partition layout.
3. Never overwrite the existing postmarketOS rootfs or `boot_a`.
4. Never store credentials or SSH private keys in any document or log.
5. Do not install the prepared AnyDesk/desktop bundle into the live pmOS as a
   substitute for the migration.
6. Every hardware change needs a **separate** explicit owner authorization; this
   phase produces offline artifacts and documents only.

### 8.1 Enforceability of these boundaries (honest statement)

This work ran in a harness with **danger-full-access file permissions and
approval prompts disabled**. In that environment a written rule is *not* an
enforceable security boundary: an agent with direct access to `fastboot`, `adb`
or `ssh` could simply execute a device write regardless of any document.

Controls that exist and what they are actually worth:

| Control | Real strength |
|---|---|
| `tools/debian-migration/gates/owner-gates.ps1` | **Defence-in-depth prompt**, not a boundary. Refuses non-interactive execution (exit 78) and requires a typed phrase containing the artifact hash, but a direct `fastboot`/`ssh` invocation bypasses it entirely. |
| Written rules in `AGENTS.md` / this file | Intent and audit trail only; not a technical control. |
| The actual control | **The operator.** The owner runs every destructive command personally, in their own terminal, after reviewing command, target, hashes, battery and rollback. The stronger alternative is an environment with enforced tool approval, or a host where the agent has no USB/fastboot/SSH capability. |

Never bypass an approval gate; if a gate is not approved, stop. Nothing in the
Debian migration documents authorizes a device write.

## 9. Canonical read-only device access (agents may use this)

```
ssh -i C:\AI\phone-to-desk\.sshwork\id_ed25519 \
    -o StrictHostKeyChecking=yes \
    -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport \
    -o BatchMode=yes -o ConnectTimeout=10 \
    pmos@10.187.1.109 '<command>'
```

`StrictHostKeyChecking=no` and `UserKnownHostsFile=NUL` are **banned**.
The device may be behind a USB-C dock at any moment, in which case only the
Wi-Fi address 10.187.1.109 works. If SSH fails, report it — do not retry-loop.

## 10. Target design already chosen by the lead (Phase B/C decision)

**Deployment mapping (must stay consistent across wrapper, gates and docs):**

| Host artifact | On-device path | Notes |
|---|---|---|
| `build/debian-rootfs/debian-root1.img` | `/var/lib/debian/debian-root.img` | **the filename differs**: the host build artifact is `debian-root1.img`, the on-device path is `debian-root.img`. The wrapper cmdline carries `debian.image=/var/lib/debian/debian-root.img`; the owner-gate script stages to exactly that path. Do not rename either side without updating the cmdline and re-freezing the boot image. |
| `build/debian-rootfs/boot-debian-test.img` | **not written to the device at all** | used only by `fastboot boot` (RAM-only, GATE 2). Never flashed to `boot_a` in this phase. |

SHA-256 (Gate-0 frozen set): image
`742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560`;
boot image `9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a`;
wrapper `/init.debian` `9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe`;
`rootfs.tar` `6ba1fa757e1cac7a87b962273531171b17db482027beb903711f3c760f6941f0`.

* Keep `boot_a` = M2 and the pmOS rootfs **untouched**.
* Stage Debian 13 arm64 as a **single ext4 image file** (sparse, ~20 GB) at
  `/var/lib/debian/debian-root.img` on the existing root ext4 (207 GB free).
* Boot it with a **custom minimal initramfs** inside a *new* boot image that is
  only ever used via `fastboot boot` (temporary RAM boot, no partition write):
  mount `/dev/sda19` → `loop0` → **`loop0p2` read-WRITE** → `losetup` the Debian
  image → mount rw → `switch_root`.
* **Nested-loop correction (OBSERVED by the lead, 2026-11-22):** a nested loop
  whose backing file lives on a **read-only** mounted filesystem is forced
  read-only by the kernel (`LO_FLAGS_READ_ONLY`), so the Debian root would be
  read-only and systemd could not boot. Verified in a privileged Linux 7.0
  container: outer mounted `ro` → inner mount warning "source write-protected,
  mounted read-only" → writes fail. **The outer `loop0p2` mount must therefore
  be read-write**, which is consistent with normal pmOS operation (pmOS mounts
  it rw itself), and requires a clean unmount/sync at shutdown.
* The Debian rootfs keeps the M2 module tree `/lib/modules/7.0.0-sm8150-panel`
  by copying the verified 825-module tree; no Debian kernel is ever installed.
* Rollback = do nothing (a reboot returns to M2 + pmOS); nothing on the device
  needs to be restored because nothing is modified.
