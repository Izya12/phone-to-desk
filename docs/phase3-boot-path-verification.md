# Phase 3 — bounded boot-path and recovery verification (pre-installation)

Date: 2026-11-20. Scope: the five mandatory checks requested before the
destructive installation. Method: inspection of the **actual built artifacts**
(not package sources), an offline simulation of the initramfs mount/resize path
on a copy of the image, and host-side Windows/fastboot checks. **Nothing was
rebuilt, no image was modified, no flash/erase/format/slot change/boot test was
performed.** Image hashes are unchanged (see §6).

Legend: **OBSERVED** (measured in this pass), **UPSTREAM** (pinned repo/AOSP/
LineageOS documentation), **INFERRED**, **UNTESTED**.

---

## 1. Early rootfs mounting — PASS

Sources of truth used:

* embedded kernel configuration extracted **from the built kernel itself**
  (`CONFIG_IKCONFIG`: 252 775-byte config found inside `Image` of
  `boot.img` sha256 `220cb07f…`; saved as
  `artifacts/pmos/2026-11-20-upstream/reports/kernel-config-embedded.txt`);
* the **final compressed initramfs** from the same `boot.img`
  (sha256 `6559c500…`, zstd cpio, 334 entries);
* the final `boot.img` cmdline and the combined image itself.

| # | Requirement | Evidence | Status |
|---|---|---|---|
| 1.1 | `CONFIG_BLK_DEV_LOOP` availability | built config: **`CONFIG_BLK_DEV_LOOP=y`** and `CONFIG_BLK_DEV_LOOP_MIN_COUNT=8` | **PASS** |
| 1.2 | If loop is a module: `loop.ko` present and loaded before `mount_subpartitions()` | loop is **built-in**, so the module case does not apply. Consistency check: the initramfs ships only 3 modules (`evdev`, `uinput`, `xfs`) and no `loop.ko`, which matches the built-in config | **PASS (N/A satisfied)** |
| 1.3 | Initramfs contains the postmarketOS loop-loading fix | final initramfs `init_functions.sh` lines 377–378: `# Subpartition init uses losetup, so make sure the loop module is loaded.` / `modprobe loop 2>/dev/null || true` inside `mount_subpartitions()`, before any `losetup`; `kmod` present (`/sbin/modprobe -> ../bin/kmod`) so the call is valid (and harmlessly returns non-zero for a built-in) | **PASS** |
| 1.4 | GPT partition scanning available at the boot stage | built config: **`CONFIG_EFI_PARTITION=y`**, `CONFIG_MSDOS_PARTITION=y`, `CONFIG_BLK_DEV=y`; `losetup -P` triggers the kernel partition scan. Offline simulation: `losetup --show -Pf --sector-size 4096` on the real image created exactly `p1` (503 316 480 B) and `p2` (845 152 256 B) | **PASS** |
| 1.5 | UFS storage available at the boot stage | built config: **`CONFIG_SCSI_UFS_QCOM=y`**, `CONFIG_SCSI_UFSHCD=y`, `CONFIG_SCSI_UFSHCD_PLATFORM=y`, `CONFIG_SCSI=y` (all built-in; nothing to load from the initramfs) | **PASS** |
| 1.6 | ext4 available at the boot stage | built config: **`CONFIG_EXT4_FS=y`**, `CONFIG_EXT4_USE_FOR_EXT2=y` (the `pmOS_boot` partition is ext2), `CONFIG_EXT2_FS` not set — the ext4 driver serves both | **PASS** |
| 1.7 | `losetup --sector-size 4096` supported and used | final initramfs `losetup` = **util-linux 2.42.4** (musl, aarch64) whose help lists `-b, --sector-size`, `-P, --partscan`, `--direct-io[=on|off]` and `--show`; initramfs `mount_subpartitions()` builds exactly `--show -Pf --direct-io=on --sector-size $deviceinfo_rootfs_image_sector_size`; the initramfs deviceinfo carries `deviceinfo_rootfs_image_sector_size="4096"` | **PASS** |
| 1.8 | Root UUID discovery consistent with the actual combined image | initramfs deviceinfo = 4096; image GPT and both ext superblocks parsed directly (host tool): `pmOS_root` UUID `1068bfc7-40ba-43ec-89d3-d3be21571a70`, `pmOS_boot` UUID `2c7390a1-0a2c-45ac-a723-457f7fd3dd65` = the `pmos_root_uuid`/`pmos_boot_uuid` in the boot cmdline; 31/31 image checks PASS | **PASS** |

Boot-order cross-check (final initramfs): `init` → `jump_init_2nd` (no separate
`initramfs-extra`; `deviceinfo_create_initfs_extra` is unset) → `init_2nd.sh`:
`setup_usb_network`, `mount_subpartitions`, `resize_root_partition`,
`resize_root_filesystem`, `mount_root_partition`, `switch_root`. The loop,
GPT, UFS and ext4 pieces needed by `mount_subpartitions()` are all built into
the kernel or present in the initramfs.

Residual UNVERIFIED (non-blocking): the **runtime** UFS logical block size of
this exact unit cannot be read from the unprivileged Android shell (SELinux
denies `/sys/block/*/queue/*`, OBSERVED). The 4096 value is UPSTREAM (author's
device tree packaging for the same board family) and consistent with every
artifact we build; the first boot's `dmesg` will confirm it. Failure signature if
it were wrong: initramfs prints `ERROR: failed to mount subpartitions!` and the
boot stops in the initramfs (diagnosable, not silent).

---

## 2. Fastboot transport — PASS

Installed client: **fastboot 37.0.0-14910828** (Android SDK platform-tools,
OBSERVED).

Evidence from the installed `fastboot.exe` binary (OBSERVED string extraction):

* `Sending sparse '%s' %zu/%zu (%u KB)` — the chunk counter is **dynamic**
  (`%zu/%zu`), i.e. the number of chunks is computed at run time, not fixed;
* `Failed to resparse data for partition`, `sparse limit`, `Could not compute
  length of sparse image for`, `… greater than the maximum download size …
  unable to resparse for transfer`, `Failed to compute resparse boundaries`,
  `Failed to resparse` — the AOSP client-side **resparse/split** implementation
  is compiled into this binary (strings from `/system/core/fastboot/fastboot.cpp`);
* `max-download-size` getvar handling is present.

Sizing math (OBSERVED): image **1 357 905 920 B** > `max-download-size`
**805 306 368 B** → the client must split into **at least 2** transfers; the
exact count `N` is negotiated/derived at run time and must be read from the
output (`Sending sparse 'userdata' i/N`). **The plan does not hardcode N.**

Policy on transport failure (updated in
[phase3-installation-plan.md](phase3-installation-plan.md) §4.3/§4.4):
**STOP and reassess the device state. No automatic retry of an incomplete
destructive write.**

---

## 3. Recovery and USB observation

### 3.1 Windows 11 NCM driver — PASS (driver present; enumeration UNTESTED)

OBSERVED on the installation host: **Windows 11 Pro 10.0.26300 (build 26300,
26H2)**.

* Inbox CDC-NCM drivers are present in the driver store:
  `C:\Windows\INF\usbncm.inf` and `usbncmum.inf`
  (`C:\Windows\System32\DriverStore\FileRepository\usbncm.inf_amd64_c804f78921ad6c06`,
  `usbncmum.inf_amd64_f51c2f8acb207a35`).
* Match rule in `usbncm.inf`:
  `USB\MS_COMP_WINNCM, USB\Class_02&SubClass_0d&Prot_00` — this is exactly the
  Linux `ncm.usb0` gadget identity (interface class 0x02, subclass 0x0D,
  protocol 0x00). Device description string: **"UsbNcm Host Device"**, Class
  `Net` (`{4d36e972-…}`), service `UsbNcm`.
* RNDIS fallback also available: `netrndis.inf` / `rndiscmp.inf`
  ("Remote NDIS Compatible Device") for the initramfs `rndis.usb0` fallback.

How to identify the resulting adapter (documented for Phase 5):

```powershell
Get-NetAdapter | Format-Table Name,InterfaceDescription,MacAddress,Status -AutoSize
# InterfaceDescription should read "UsbNcm Host Device" (NCM) or
# "Remote NDIS Compatible Device" (RNDIS fallback); a new "Ethernet N" appears.
Get-PnpDevice -PresentOnly -Class Net | Where-Object InstanceId -like '*VID_18D1*'
ipconfig /all          # expect the phone-side DHCP lease: host 172.16.42.2
arp -a | Select-String '172.16.42'
```

Expected addressing: phone **172.16.42.1** (initramfs `HOST_IP` default),
host **172.16.42.2** via DHCP (`unudhcpd` started from the initramfs).
If no adapter appears, NCM negotiation/driver binding failed → use the Linux
host alternative below before drawing conclusions about the phone.

### 3.2 Linux-host alternative for USB networking diagnostics — prepared

Primary alternative (recommended, no Windows driver dependency): any Linux PC or
a Linux live-USB session on this PC with the phone attached and nothing written
to the phone:

```sh
dmesg -w                 # cdc_ncm / cdc_ether / rndis_host binding, usb0
ip -br address           # usb0 should appear
sudo dhclient usb0 || sudo nmcli device connect usb0   # get 172.16.42.2
ping -c3 172.16.42.1
ssh -i id_ed25519 pmos@172.16.42.1
```

Secondary alternative (UNTESTED, not currently installed): WSL2 + `usbipd-win`
(`usbipd list`, `usbipd bind --busid …`, `usbipd attach --wsl --busid …`).
`usbipd` is **not** installed on this host (OBSERVED) and WSL2 USB/IP requires
admin rights and a WSL kernel with USB/IP support. Docker Desktop containers
cannot attach USB devices (OBSERVED earlier: this is why flashing is done with
the Windows client).

### 3.3 LineageOS recovery entry and formatting for this exact A/B device — PASS (documented; operations UNTESTED)

Source: the official LineageOS `guacamoleb` install guide (saved read-only in
`docs/evidence/2026-11-20-phase0/wiki-install.html`, UPSTREAM), plus the verified
24.0 kit.

Documented procedure (UPSTREAM):

1. bootloader entry: power off, hold **Volume Up + Volume Down + Power**;
2. recovery for this device is the file named **`boot.img`** (A/B
   recovery-as-boot) and is installed with `fastboot flash boot boot.img`;
3. after flashing, reboot and **select Recovery** in the boot menu;
4. formatting: **Factory Reset → Format data / factory reset** — "removes
   encryption and deletes all files stored in the internal storage";
5. optional reinstall: **Apply update → Apply from ADB**, then
   `adb -d sideload lineage-…-signed.zip`.

Appropriateness for this unit: the kit `boot.img` (sha256 `4e4bfc61…`) was
observed to carry the recovery ramdisk (`system/bin/recovery`,
`system/etc/recovery.fstab` — OBSERVED in Phase 0); the device is A/B and its
active slot is `b`, so an **unqualified** `fastboot flash boot` from the wiki
would target slot B; our restore plan therefore uses explicit `boot_b` names.

Tested vs untested (explicit):

| Operation | Status |
|---|---|
| fastboot entry via key combo | **UNTESTED** on this unit (both entries so far were `adb reboot bootloader`, OBSERVED); standard OnePlus ABL combo, UPSTREAM |
| `fastboot boot <image>` executes a supplied image | **OBSERVED** (Phase 2 Control A) — applies to boot images generally, not yet to this recovery image |
| RAM-booting recovery without writing (`fastboot boot boot_b.img` backup or kit `boot.img`) | **UNTESTED**; outside the wiki procedure but non-destructive, all components verified separately |
| `fastboot flash boot_b` + boot-menu Recovery | **UNTESTED**; documented wiki path |
| Format data / factory reset | **UNTESTED**; documented wiki procedure |
| `adb sideload` of the 24.0 ROM | **UNTESTED**; documented wiki procedure, kit hash-verified |

No recovery test was executed (not authorized by this request).

---

## 4. Storage size: will the 806 MiB root filesystem expand? — PASS (automatic)

Mechanism (OBSERVED in the final initramfs; designed upstream by
postmarketOS for exactly this "disk image inside a partition" layout):

* the initramfs runs its second stage in the same image (`jump_init_2nd`);
  call order: `mount_subpartitions` → **`resize_root_partition`** →
  **`resize_root_filesystem`** → `mount_root_partition`;
* `resize_root_partition()` has an explicit subpartition case:
  `if [ -n "$SUBPARTITION_LOOP" ]` → `resize_dev="$SUBPARTITION_LOOP"`;
  then `has_unallocated_space` (`parted -s … print free`) and
  **`parted -f -s <loop> resizepart 2 100%`**; `parted` **3.8** + libparted are
  present in the final initramfs;
* `resize_root_filesystem()` then runs **`resize2fs`** on the (still unmounted)
  ext4 root partition; `resize2fs` is present in the final initramfs.

Offline proof with the exact commands (OBSERVED, on copies, artifacts
untouched):

| Simulation | Command | Result |
|---|---|---|
| real image flashed at offset 0 of a simulated 243 561 607 168 B `userdata`, `losetup --show -Pf --sector-size 4096` | kernel created `p1` = 503 316 480 B, `p2` = 845 152 256 B | PASS |
| same device | `parted -f -s $LOOP resizepart 2 100%` (exit 0) | `p2` grew **845 152 256 → 243 049 881 600 B** |
| 8 GiB simulation, end-to-end | `parted … resizepart 2 100%` then `resize2fs -f ${LOOP}p2` (exit 0) | ext4 grew from 806 MiB to **1 972 219 × 4 KiB blocks (≈7.5 GiB)** |

Notes/caveats:

* `partprobe` is not present in this initramfs; in the simulation the kernel
  partition size was already updated by `parted` (verified with `blockdev`), so
  the missing binary does not break the flow. It is a cosmetic warning at worst.
* At the real 227 GiB size the offline `resize2fs` will write more metadata;
  the **first boot can take noticeably longer** while this happens. Do not
  power off during it.
* If the auto-resize ever fails, the fallback is a manual offline grow
  (`parted resizepart` + `resize2fs`) from a Linux host; the root filesystem is
  then still fully usable at 806 MiB.

How to verify after first boot (Phase 5):

```sh
df -h /                       # expect ~226 GiB total, not 806 MiB
cat /proc/partitions
lsblk                         # if present
dmesg | grep -iE "subpartition|Resize root|Resize 'ext4'"
```

The initramfs redirects its output to the kernel ring buffer via
`logger`/`syslogd` (`setup_log()`), so `dmesg` should contain
`Resize root partition (…)` and `Resize 'ext4' root filesystem (…)` from the
first boot.

---

## 5. Stop-condition compliance

* Nothing was rebuilt; no kernel/DTB modification; no flash, erase, format,
  slot change or hardware boot test.
* Image hashes unchanged (§6).
* The only host work was reading the built artifacts, an offline simulation on
  **copies**, Windows driver inspection and fastboot binary inspection.

---

## 6. Image hashes re-verified at the end of this pass (OBSERVED)

| File | Bytes | SHA-256 |
|---|---|---|
| `artifacts/pmos/2026-11-20-upstream/oneplus-guacamoleb.img` | 1 357 905 920 | `e15704ed482d63317d1093314a937eb2fbfe0d32ded053da26b3f971c8bea8b0` |
| `artifacts/pmos/2026-11-20-upstream/boot.img` | 27 566 080 | `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9` |
| `…/vmlinuz` | 16 998 183 | `47ae11ef122b0da4c7dd7051ba30abac25460eea67fbbcab8744360cdec5311a` |
| `…/initramfs` | 10 464 295 | `6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe` |
| `…/sm8150-oneplus-guacamoleb.dtb` | 98 028 | `8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a` |

---

## 7. Verdict

All five mandatory checks: **PASS**. No blocking issue was found and no
rebuild is required. Readiness for the previously documented exact upstream
installation commands is confirmed, subject to the owner's explicit
authorization of the destructive stage.
