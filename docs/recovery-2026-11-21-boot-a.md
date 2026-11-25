# Recovery — restored Stage A boot configuration on boot_a (2026-11-21)

Authorization: owner message "CRITICAL RECOVERY AUTHORIZATION", 2026-11-21
~22:02 local. Scope: verify Stage A image, verify device/slot/battery/artifacts,
audit mkinitfs/boot-deploy DT source, correct the DT source, restore **only**
`boot_a` from the verified image, read back and verify, prepare durable
prevention. No reboot, no slot B, no userdata/dtbo/vbmeta/modem/firmware
changes, no package installs, no kernel/USB-C/DP/Wi-Fi/BT config changes, one
boot-partition write only.

## 1. Preflight verification (all PASS)

| Check | Observed | Verdict |
|---|---|---|
| Device identity | `model=OnePlus 7`; `compatible=oneplus,guacamoleb oneplus,oneplus7 qcom,sm8150`; cmdline `androidboot.serialno=37d5a1f7 androidboot.project_codename=guacamoleb` | PASS |
| Active slot | running-kernel cmdline `androidboot.slot_suffix=_a`; no slot operation attempted (ABL query would need fastboot) | PASS (slot A) |
| Stage A image on device | `/home/pmos/ufs-production-stageA.img`, 27 570 176 B, SHA-256 `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` — exact expected | PASS |
| Embedded DTB in that image | offset 17 002 279, 99 165 B, SHA-256 `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` = installed Stage A DTB | PASS |
| Boot image before recovery | `boot_a` image region (27 566 080 B) `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9` — the unintended stock-DTB image | OBSERVED |
| Wi-Fi / SSH | `wlan0 10.187.1.109/24`, LAN ping OK, SSH sessions stable | PASS |
| Battery / thermal | 61 %, Discharging (phone powers the dock), 24.0 °C cell, max zone 42.4 °C | PASS |
| Recovery artifacts | Stage A `3b55051b…`, production BT/G3 `8efce55f…`, Android-era `470b3301…` all present and hash-verified | PASS |
| Disk space | `/` 1.6 GiB used / 207 GiB free; `/boot` 70.3/449.6 MiB | PASS |

## 2. mkinitfs / boot-deploy audit (OBSERVED)

| Item | Value |
|---|---|
| `postmarketos-mkinitfs` | 2.12.2-r0 (trigger executes after apk transactions touching initramfs inputs) |
| `boot-deploy` | 0.25.0-r0 |
| Deviceinfo | `/usr/share/deviceinfo/deviceinfo` → symlink to `device-oneplus-guacamoleb`, owned by `device-oneplus-guacamoleb-1-r1` |
| `deviceinfo_dtb` | `qcom/sm8150-oneplus-guacamoleb` |
| `deviceinfo_append_dtb` | `true` |
| `deviceinfo_flash_kernel_on_update` | `true` ("Flash boot.img to the boot partition when the kernel package is upgraded") |
| DTB source resolution | `find_dtb()`: `find /boot -path "/boot/dtbs*/qcom/sm8150-oneplus-guacamoleb.dtb"` → resolves to **`/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb`** |
| Boot partition selection | `boot_part_suffix=$(ab_get_slot)`; `boot_partition=$(findfs PARTLABEL="boot${boot_part_suffix}")`; logs and `dd`s the image |
| Source DTB file ownership | `linux-postmarketos-qcom-sm8150-7.0.0-r3` |
| Root cause of the incident | the mkinitfs trigger ran `boot-deploy`, which appended the **packaged stock DTB** from the path above and `dd`-flashed the result to the active slot `boot_a` |

## 3. Authorized actions

### 3.1 DT source correction (backup + replace)

| Step | Result |
|---|---|
| Backup of stock DTB | `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb.stock-20261121T1704Z`, 98 028 B, `8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a` (also copied to `artifacts/recovery-20261121/boot/dtb-stock-original-8bcbe47d.dtb`) |
| Uploaded DTB check | `/tmp/stageA.dtb`, 99 165 B, `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` |
| Installed to source path | `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb`, 99 165 B, `e23b31e0…`, `root:root 644` — exact verified Stage A DTB |

### 3.2 boot_a restore (single authorized write)

```sh
dd if=/home/pmos/ufs-production-stageA.img \
   of=/dev/disk/by-partlabel/boot_a bs=1M conv=fsync
sync
```

* 27 570 176 bytes copied, 208.2 MB/s, `conv=fsync`, `sync` completed.
* Partition size 100 663 296 B (image fits).
* **Read-back** `head -c 27570176 /dev/disk/by-partlabel/boot_a | sha256sum` =
  `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` — **exact match**.

## 4. State after recovery

| Item | Value |
|---|---|
| `boot_a` image region | `3b55051b…9586c` (27 570 176 B) — the validated Stage A image |
| DTB source for future boot-deploy | `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` = `e23b31e0…` (Stage A) |
| Running system | unchanged: same boot ID `1f230acd-…`, uptime continues; **no reboot** |
| Slot B / userdata / dtbo / vbmeta / modem / firmware | untouched |

## 5. Exact changes to `/boot`

| Path | Before | After |
|---|---|---|
| `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` | 98 028 B, `8bcbe47d…` (stock) | 99 165 B, `e23b31e0…` (verified Stage A DTB) |
| `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb.stock-20261121T1704Z` | — | new backup file, 98 028 B, `8bcbe47d…` |
| `/boot/boot.img`, `/boot/initramfs`, `/boot/sm8150-oneplus-guacamoleb.dtb`, `/boot/vmlinuz`, `/boot/linux.efi` | stock-DTB build from 16:51 | **unchanged** (boot-deploy was not run during recovery) |

Note: `/boot/boot.img` is currently the 16:51 stock-DTB image; it is not used by
the bootloader (ABL boots the `boot_a` partition) and was deliberately left
alone because only the `boot_a` restore was authorized.

## 6. Remaining automatic-update risk and prepared prevention

Risk chain (OBSERVED, from the audit above): any `apk` operation that runs the
mkinitfs trigger → `boot-deploy` → appends DTB from
`/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` → `dd` to
`boot${ab_get_slot}` (currently `boot_a`).

* With the corrected DTB source, a future trigger would build an image with the
  Stage A DTB (UFS `limit-hs-gear=3`, BT fix, Type-C additions preserved). The
  boot image hash would differ from `3b55051b…` because the initramfs/boot.img
  are rebuilt, so hash equality is not expected after such regeneration.
* **Kernel package upgrade** (`linux-postmarketos-qcom-sm8150`) reinstalls the
  stock DTB at the source path; `deviceinfo_flash_kernel_on_update="true"` can
  then flash a stock-DTB image. Reapply the correction after any kernel package
  change.
* If the active slot ever became B, the same flash would target `boot_b` — the
  slot-B preservation policy forbids that, and no slot switch is performed.

Verification commands (read-only):

```sh
# boot image identity (27 570 176 = Stage A image size)
sudo head -c 27570176 /dev/disk/by-partlabel/boot_a | sha256sum
# expected 3b55051b… if no intended boot regeneration happened

# DTB source identity
sha256sum /boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb   # expected e23b31e0…

# active slot
tr '\0' '\n' < /proc/cmdline | grep slot_suffix            # expected _a
```

Prepared (NOT applied) prevention options for owner review:

1. **Operational checklist** (recommended, zero risk): after every `apk
   add/upgrade/del` or kernel upgrade, run the two verification commands above;
   if the DTB source or `boot_a` changed unexpectedly, reapply the verified DTB
   and (with authorization) restore `boot_a`.
2. **apk commit hook (verify-only) design**: `/etc/apk/commit_hooks.d/` script
   that compares the DTB source and `boot_a` hashes against recorded values and
   prints a loud warning / exits non-zero. Not installed — requires separate
   approval and a controlled test (it is a new automatic mechanism).
3. **Local override package**: a small apk package providing the corrected DTB
   that supersedes the kernel package file (needs package build/signing
   infrastructure; not attempted).
4. **Rejected by the owner's rules**: disabling/overriding the mkinitfs trigger,
   immutable file attribute, or any automatic reflashing mechanism.

Any future controlled test of `mkinitfs`/`boot-deploy` that may write to a boot
partition requires separate approval.

## 7. Evidence

`artifacts/recovery-20261121/`: `preflight.txt`, `boot-deploy-audit.txt`,
`dtb-source-correction.txt`, `boot-a-restore.txt`,
`boot/dtb-stock-original-8bcbe47d.dtb` (+ `SHA256SUMS`).
