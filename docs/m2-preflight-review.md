# M2 DP-2p — pre-deployment safety review (2026-11-22)

Final offline + read-only review before requesting authorization to flash the M2
candidate. **No device write, flash, reboot, slot change or package install was
performed for this review.** The running system, `boot_a`, the M2 candidate and
all rollback images were read only.

Status labels: **OBSERVED** (this unit / this session), **SOURCE-VERIFIED**
(kernel tree or DTB/archive bytes), **INFERRED** (basis stated), **UNKNOWN**
(no evidence), **UNTESTED**.

Artifacts: `artifacts/m2-preflight/` (raw snapshots, audit reports, checksums).
Tools: `tools/m2/` (`audit_initramfs_m2.py`, `verify_m2_preflight.py`,
`module_elf_audit.py` + container runner, device read-only snapshot scripts).

---

## 1. Initramfs compatibility verdict — **COMPATIBLE (no boot-path dependency on
the old release)**

M2 keeps the Stage A initramfs while changing the kernel release from
`7.0.0-sm8150` to `7.0.0-sm8150-panel`.

| Check | Result | Evidence |
|---|---|---|
| Ramdisk in `boot-m2-dp2p.img` | `6559c500…9d7efe`, 10 464 295 B, zstd newc cpio | `initramfs-audit.txt` |
| Byte-identical to Stage A initramfs | **YES** (also to the DP-2p boot image's ramdisk) | OBSERVED, SHA-256 |
| Modules bundled in the initramfs | **3** only: `evdev`, `uinput`, `xfs`, all under `usr/lib/modules/7.0.0-sm8150/` | OBSERVED |
| `/lib/modules/7.0.0-sm8150-panel` inside the initramfs | absent (not needed, see below) | OBSERVED |
| Hardcoded `7.0.0-sm8150` string in any early-boot script/udev rule | **0 hits** | OBSERVED (scan of all text members) |
| Only `/lib/modules/...` reference | `init:52 load_modules /lib/modules/initramfs.load` — file absent and the stage-1 code is dead because `jump_init_2nd` runs at `init:45` in this self-contained initramfs | OBSERVED |
| Effective early-boot path | `init` → `init_2nd.sh`: `setup_udev` → `setup_usb_network` → splash → `mount_subpartitions` (losetup) → `wait_root_partition` (blkid) → `mount_root_partition` (mount ext4) → `switch_root` | SOURCE-VERIFIED |
| Module loads on that path | `modprobe libcomposite 2>/dev/null \|\| true`; `modprobe loop 2>/dev/null \|\| true`; `if ! modprobe "$type"; then info "assuming it's built-in"; fi`; udev modalias autoload (best effort) | SOURCE-VERIFIED |
| Failure semantics | every module load on the mandatory path is guarded; udev autoload failures are logged, never fatal | SOURCE-VERIFIED |

**Empirical proof (OBSERVED):** the exact same initramfs (same SHA-256) is
booting this phone right now (boot `82a129c6…`) with a kernel built from the
same config, and it mounts the loop-mounted UFS rootfs and switches root. M2
changes only the release string and the BTF workaround flag (§4), not the
initramfs-consumed driver set.

The initramfs udev data still describes the old release. On M2 the kernel will
look for `/lib/modules/7.0.0-sm8150-panel` inside the initramfs, find no
directory and treat modalias autoload as a no-op. This is non-fatal: today the
initramfs already emits non-fatal `udevd … error=No such file or directory`
lines for modules present in its alias table but absent from its 3-module tree
(observed at t≈0.79–0.98 s), and the boot completes.

Everything the initramfs needs before `switch_root` is compiled into the M2
kernel (config checks, all **=y**):

* initramfs decompression: `CONFIG_RD_ZSTD`
* UFS + storage discovery: `CONFIG_SCSI_UFSHCD`, `CONFIG_SCSI_UFS_QCOM`,
  `CONFIG_EFI_PARTITION`
* loop-mounted rootfs: `CONFIG_BLK_DEV_LOOP` (userdata GPT image is
  `losetup -Pf --direct-io=on`-mounted by the initramfs)
* ext4 root/boot: `CONFIG_EXT4_FS`
* early USB/recovery: `CONFIG_USB`, `USB_GADGET`, `USB_CONFIGFS`,
  `USB_LIBCOMPOSITE`, `USB_F_NCM`, `USB_DWC3`, `USB_DWC3_QCOM`
* early display/plymouth: `DRM`, `DRM_MSM`, `DRM_MSM_DSI`, `DRM_MSM_DP`,
  `DRM_FBDEV_EMULATION`
* crash capture: `PSTORE`, `PSTORE_RAM`

`CONFIG_INPUT_EVDEV=m` and `CONFIG_HID_GENERIC=m` are fine: they are not needed
before `switch_root` and are provided by the complete `-panel` rootfs tree after
it (§2).

**Verdict:** the reused Stage A initramfs cannot break rootfs discovery or the
USB/Wi-Fi SSH recovery path for M2. There is no mandatory early-boot module that
depends on `7.0.0-sm8150`.

---

## 2. Rootfs module tree — complete and matching

| Check | Result | Evidence |
|---|---|---|
| `/lib/modules/7.0.0-sm8150-panel` on the device | 825 `.ko.zst`, 17.9 MB | OBSERVED (read-only) |
| Old `/lib/modules/7.0.0-sm8150` | 826 modules, untouched (Stage A fallback) | OBSERVED |
| depmod metadata | `modules.dep` 91 146 B, `modules.dep.bin` 127 839 B, `.alias/.alias.bin`, `.builtin*`, `.softdep`, `.symbols*`, `.order`, `.weakdep`; mtime 04:44Z (regenerated on device with kmod 34.3) | OBSERVED |
| Module content vs M2 archive | **825/825 byte-identical** (SHA-256 manifest captured read-only from the device equals `build/m2-dp2p/m2-module-hashes.txt`) | OBSERVED |
| M1 archive == M2 archive | hash lists byte-identical (`B5A4AA02…`), 825 entries | OBSERVED |
| vermagic | all 825: `7.0.0-sm8150-panel SMP preempt mod_unload aarch64` | SOURCE-VERIFIED (ELF `.modinfo` of every module) + OBSERVED (`modinfo` on device) |
| `.BTF` in modules | all 825 have `.BTF` magic `0xeb9f`, version 1 | SOURCE-VERIFIED |
| depmod resolution | `modules.dep` 825 entries rooted at the `-panel` paths; key chains: `ath10k_snoc → ath10k_core,qcom_common`, `ath10k_core → mac80211,cfg80211,ath`, `hci_uart → bluetooth,btbcm,btqca`, `btqca → bluetooth` | SOURCE-VERIFIED |
| Key modules present | ath10k_snoc/core, btqca, hci_uart, hid-generic, usbhid, evdev, uinput, cdc-acm, typec_displayport, qcom-wdt | SOURCE-VERIFIED |
| Running system sanity | 57 modules loaded on the current boot, including evdev, uinput, ath10k_snoc, btqca, hci_uart | OBSERVED |

`CONFIG_MODULE_ALLOW_BTF_MISMATCH` is **not set** in M2, so the loader will
validate module BTF against the single-build kernel BTF. All modules were built
in the same kbuild invocation with the same pahole (1.30), and every module has
a `.BTF` section — the structural precondition for the earlier `BTF: -22`
failure is removed. This can only be *proven* at module-load time; it is the
residual risk in §7 and a mandatory M2 validation item.

---

## 3. Confirmed checksums (re-computed 2026-11-22 ~14:00 local)

| Artifact | SHA-256 | Size |
|---|---|---|
| **Production DP-2p boot image** (current `boot_a`) `build/matched/boot-dp2p-btf.img` | `45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2` | 27 586 560 B |
| **M2 boot image** `build/m2-dp2p/boot-m2-dp2p.img` (duplicate archived under `artifacts/kernel-matched/20261122-m2/`) | `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95` | 27 590 656 B |
| **M2 kernel** `Image-m2-dp2p.gz` | `1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb` | 17 017 577 B |
| M2 kernel uncompressed `Image-m2-dp2p` | `4a6a018a1edd84223796a721063163a48ad3ee417172bd910c0078ebbd8bb922` | 44 591 616 B |
| **DP-2p DTB** `dp2p-panel.dtb` | `8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749` | 100 618 B |
| **Module archive** (zstd) `modules-7.0.0-sm8150-panel.tar.zst` | `d5957374272967963320796877d862d52426a42ddde2c53036eef12c1f7fde7b` | 14 416 259 B |
| Module archive (plain tar) `modules-7.0.0-sm8150-panel.tar` | `068bce883b3cd1939e5263af36c66c18b9ce1fbe9c322d1dd4fa46e1c04f9385` | 16 814 080 B |
| M1 module archive installed on device `build/matched/modules-…tar.gz` | `fe6c571a1ea64de650ca92d848d0689bd2db916c123c38cccb091f45d48f3ede` | 14 410 512 B |
| **Rollback** Candidate B `artifacts/internal-display/panel/boot-panel-btf.img` | `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263` | 27 586 560 B |
| **Rollback** Stage A `artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img` | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` | 27 570 176 B |
| Android slot-B `boot_b` (host backup, re-verified) | `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d` | 100 663 296 B |
| Android slot-B `dtbo_b` (host backup, re-verified) | `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75` | 25 165 824 B |
| Android slot-B `vbmeta_b` (host backup, re-verified) | `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe` | 65 536 B |
| M2 kernel config | `498c7381d73fa90510f014625f5ba9fbc5afad4d7b8bfb73ab7d92f704a41fe3` | 252 641 B |
| DP-2p kernel config | `93dd1a968234ef506297911df279daba76846422e34e666ec3f28fc47eb42c30` | 252 624 B |
| M2 `System.map` | `2fde75cf6fda4ca78f8d85de04f17927cdad3109336ccfe6a9f2f87cd2626485` | 7 812 400 B |

Full machine report: `artifacts/m2-preflight/m2-preflight-verification.txt`
(109 checks, **ALL CHECKS PASS**).

---

## 4. M2 boot image == DP-2p boot image + matched kernel

| Check | Result |
|---|---|
| Legacy Android boot header v0, page 4096, no second stage | OBSERVED |
| Boot header cmdline | **byte-identical to DP-2p** (`pmos_boot_uuid=2c7390a1…`, `pmos_root_uuid=1068bfc7…`, `pmos_rootfsopts=defaults`, `quiet splash …`) |
| Ramdisk | byte-identical (`6559c500…`) |
| Appended DTB | **byte-identical to the validated DP-2p DTB** (`8d194490…`, 878 nodes) |
| Kernel payload | `Image-m2-dp2p.gz` = `1ab5a8e1…`; release **`7.0.0-sm8150-panel`**, banner `#5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026` |
| Size vs `boot_a` | 27 590 656 B ≤ 100 663 296 B (`0x6000000`) |
| Partition targets | `boot_a` only; no slot metadata, no `_b` partition, no repartition |

DTB preservation (asserted in `verify_m2_preflight.py`, all PASS):

* **UFS HS-G3**: `/soc@0/ufshc@1d84000` `limit-hs-gear = <3>` (live DT agrees:
  `00000003`; `ufshcd` host0 up).
* **Bluetooth GPIO46 fix**: `/soc@0/geniqup@cc0000/serial@c8c000` and its
  `bluetooth` (wcn3990, 4 rails) child are **identical to the validated
  `bt-fix1.dtb`**; `interrupts = <0x49 4>`, no GPIO46 wake IRQ;
  `qup-uart13-default-state` identical.
* **MPSS / WLFW / Wi-Fi**: `/soc@0/remoteproc@17300000`,
  `/soc@0/wifi@18800000`, wlan thermal zone.
* **Internal AMOLED DSI**: `/soc@0/display-subsystem@ae00000/dsi@ae94000/panel@0`;
  backlight `ae94000.dsi.0` present.
* **Type-C, FSA4480, DP Alt Mode**: `i2c@890000`, `typec-mux@42` (+ port /
  endpoint), `connector/altmodes/displayport`, `connector/ports/port@2`.
* **External DisplayPort**: `displayport-controller@ae90000` `status = okay`,
  `ports/port@1/endpoint` `data-lanes = <0 1>`.
* **Ramoops**: `/reserved-memory/ramoops@a9800000` (`compatible=ramoops`,
  `reg = 0xa9800000+0x400000`, `record-size=0x40000`, `console-size=0x40000`,
  `pmsg-size=0x200000`). On the live DP-2p boot the backend registers:
  `pstore: Registered ramoops as persistent store backend`,
  `ramoops: using 0x400000@0xa9800000` (OBSERVED).
* **Boot arguments / storage layout**: header cmdline identical; live layout
  unchanged: `/` = `/dev/loop0p2` (ext4, from `/dev/sda19`), `/boot` =
  `/dev/loop0p1` (ext2, 480 MB), fstab UUIDs match the cmdline UUIDs;
  `/etc/deviceinfo` `38f45d3c…` with `flash_kernel_on_update="false"` intact.

Kernel config delta vs the validated DP-2p config is **exactly 2 entries**
(`CONFIG_LOCALVERSION` `"-sm8150"` → `"-sm8150-panel"`;
`CONFIG_MODULE_ALLOW_BTF_MISMATCH` `y` → not set). Every other line is
identical, including all display, UFS, USB, HID and pstore settings. Therefore:

> **M2 changes no display kernel code and no display configuration. It cannot
> be credited with fixing the display-freeze incident.**

---

## 5. Display incident reassessment (2026-11-22 11:38–11:45 local)

Evidence inventory (all that exists):

1. Owner-observed inner-AMOLED freeze after the permanent DP-2p boot
   (`e7ccb31e…`, dock + HDMI + dual-head XFCE running).
2. Next boot `d7584d3c…` cmdline: `androidboot.startupmode=hard_reset`,
   `androidboot.mode=reboot`.
3. Post-incident capture `artifacts/displayport/20261122-incident/display-state-after-freeze-20261122.txt`
   (boot `d7584d3c…`, uptime 566.8 s): DSI connected/enabled, DPMS On, backlight
   1023/1023; DP connected 2560×1080; Xorg dual-head at t=437 s; XFCE running;
   one DPU error `dpu_encoder_helper_wait_for_irq … encoder is disabled id=33,
   callback=dpu_encoder_phys_cmd_ctl_start_irq, IRQ=[1, 9]` at t≈332 s.
4. No logs from the freeze itself: `logbookd` **crashed**, its DB's last write
   is `06:24:33Z` (before the freeze boot at `06:26Z`); there is no journald
   (`journalctl` absent, no `/var/log/journal`); `/var/log/dmesg` is per-boot and
   root-only; `/sys/fs/pstore` is root-only and **no root read was ever done**.
   The earlier handoff statement "pstore empty" was a permission-limited read as
   user `pmos` and is **not** valid evidence.
5. Prior DP-2p temporary session evidence (`ad90b71a…`): 43 ×
   `drm_crtc_wait_one_vblank` `vblank wait timed out on crtc 0` around console-DP
   enable (t≈96–119 s, workqueue `drm_fb_helper_damage_work`), none with an X
   master. Source trace (from the kernel tree): fbcon flush waits for DSI vblank;
   the timeout follows an aborted atomic commit racing a cmd-encoder disable —
   a commit/disable race class, not a DP link error.
6. Qualcomm clock warning (recovered from the logbookd DB, boot `4a92c6d4…`,
   10:13 local): `disp_cc_mdss_pclk0_clk_src: rcg didn't update its
   configuration` → `WARNING drivers/clk/qcom/clk-rcg2.c:136`, call chain
   `clk_pixel_set_rate ← dev_pm_opp_set_rate ← deferred_probe_work`. Non-fatal;
   the panel came up. Not present in the current boot.
7. SMMU: 10 `arm-smmu 15000000.iommu: Unhandled context fault` lines in one
   burst at t≈1.00 s (IoVA `0x9c958a00…0x9c982800`, SIDs `0x800`/`0xc20`,
   `PNU PLVL=1`, cb=9) — the display/compute-SMMU touching the bootloader
   framebuffer window during DRM hand-off. **Zero** further faults after t≈1.01 s
   in this boot. Identical shape on every recorded boot.
8. Reset-marker analysis: `androidboot.startupmode=hard_reset` is present on
   **ordinary** Stage A boots in this project (e.g. after `fastboot reboot`), and
   `androidboot.mode=reboot` appears on many reboot-triggered boots. Neither
   token proves a watchdog or panic.
9. Watchdog: `qcom_wdt` is loaded, `/dev/watchdog` and `/dev/watchdog0` exist,
   but the OpenRC `watchdog` service is **not started** and no process holds
   `/dev/watchdog*` → no *userspace* watchdog reset mechanism was armed.
10. Power: at the time of the incident the bus-powered USB-C adapter was
    draining the battery (72–73 % "Discharging" in the validated DP-2p boot).
    No under-voltage/PMIC fault log exists. Battery temperature 24 °C.
11. **Recurrence without a freeze (OBSERVED, 2026-11-22 09:20Z, boot
    `82a129c6…`):** the same `dpu_encoder_helper_wait_for_irq … encoder is
    disabled id=33 … ctl_start_irq` error appeared again at t≈2248.9 s, right
    after a Bluetooth HID reconnect and console activity. The system stayed
    fully alive (dmesg continued, Wi-Fi and USB SSH working, sessions logged,
    DSI still connected/enabled). This shows the error class alone is **not
    sufficient** to produce the freeze; the incident needs an additional
    factor that was not captured.

**Conclusions (labelled):**

* Freeze scope — **UNKNOWN**. There is no heartbeat, network, input or kernel-log
  record from the freeze window, so an internal-DSI-only image freeze cannot be
  distinguished from a complete system freeze. Both remain possible.
* Reset cause — **UNKNOWN**. The evidence excludes a userspace watchdog reset
  (not armed) and does not show a panic (no pstore capture exists). Hardware
  watchdog, PMIC/SoC reset, a long-press power-off by the owner, and a display
  subsystem-triggered reset are all still possible; none is proven.
* Display-subsystem involvement — **INFERRED, unproven**. The known fbcon/vblank
  commit-race class and the one cmd-encoder disable error make it a plausible
  contributor, and DP-2 increased the exposure by adding a second CRTC and
  HPD-driven commits, but there is no crash-time evidence linking it to the
  reset. The error recurs on a healthy boot without a freeze (§5.11), so it is
  not sufficient on its own.
* Power instability — **UNKNOWN**, plausible (bus-powered dock, high load), not
  demonstrated.
* **M2 does not fix this**: see §4 (identical display code/config/DTB).

---

## 6. Current device, battery and recovery state (OBSERVED, read-only)

Snapshot 2026-11-22 13:58–14:07 local (08:58–09:05Z), tools as in §1.

| Item | Value |
|---|---|
| Identity | OnePlus 7 / `guacamoleb`, model `OnePlus 7`, `compatible=oneplus,guacamoleboneplus,oneplus7qcom,sm8150`, serial `37d5a1f7`, `prjname=18857`, `hw_version=14`, hostname `gm1901` |
| Slot | **`a`** (`androidboot.slot_suffix=_a`); no slot switch ever performed |
| Boot | `82a129c6-ea22-424f-b406-dfd4eab70a99`, booted `08:42:51Z` via `startupmode=dc_charger`, kernel `7.0.0-sm8150 #2` (built 03:34:45Z) — the DP-2p image is in `boot_a` |
| Battery | **65 % → 68 %** during the audit; `qcom-battery` status "Discharging" (reporting quirk), 4.32–4.37 V, 30–266 mA, **24.0 °C**; charger `pm8150b-charger` `online=1`, "Charging", 4.93 V/97 mA; Type-C PD 5 V/3 A → the phone is net-charging |
| Thermal | CPU max 39.6 °C (cpu0/cluster0), battery 24.0 °C, load 0.06 — all nominal |
| Display | DSI-1 connected/enabled (console blanked: `dpms=Off`, `bl_power=4`, backlight 1023); DP-1 disconnected (dock not attached); `displayport-controller` DT status `okay` |
| UFS | `limit-hs-gear=3` live; `scsi host0: ufshcd`; **no** UFS errors in dmesg |
| Crash capture | ramoops registered, `printk console [ramoops-1] enabled`; `/sys/fs/pstore` root-only, `sudo` requires interactive auth → not readable by the audit user |
| Watchdog | `qcom_wdt` loaded, `/dev/watchdog[0]` present; OpenRC `watchdog` service **not started**; no holder |
| Logging | `logbookd` **crashed**; no journald; `/var/log/logbookd.db` last write `06:24:33Z`; `/var/log/dmesg` root-only |
| SMMU | 10 boot-handoff faults at t≈1.0 s only (§5.7); none later |
| Kernel faults | no DPU/DSI/vblank/clk warnings in the current boot's dmesg |
| Network / sessions | Wi-Fi `wlan0` 10.187.1.109 (NM connected), usb0 172.16.42.1; **only** SSH peer is the audit host 10.187.1.2; no other agent/session active |
| Boot-deploy protection | `/etc/deviceinfo` `38f45d3c…` (`flash_kernel_on_update="false"`, stage-a DTB) unchanged; `/boot` untouched |
| Fastboot path | known working from the 11:25Z authorized DP-2p flash (`Sending/Writing boot_a OKAY`, RC 0; getvars `serialno 37d5a1f7`, `product msmnile`, `current-slot a`, `partition-size:boot_a 0x6000000`, `max-download-size 805306368`). Not re-tested now (requires a reboot). |
| Android slot B | host backups re-verified today: `boot_b` `09f1d4fe…`, `dtbo_b` `9ddc90cf…`, `vbmeta_b` `b2b06153…` |

Battery gate for any future flash (**owner policy update 2026-11-22: minimum
60 %, was 80 %**): fresh measurement **≥ 60 % immediately before flashing**,
active charging connection preferred, stable voltage and safe battery
temperature (10–45 °C). Stop if capacity drops below 60 %, voltage becomes
unstable or temperature leaves the safe range. USB-PD/charging settings were
not touched.

---

## 7. Residual risks

1. **Display freeze is unexplained and not fixed by M2.** A freeze during or
   after the M2 test cannot be attributed to, or excluded from, M2. The M2 test
   must be monitored as a display-risk test, not only a module/BTF test.
2. **BTF validation is not proven offline.** All 825 modules have `.BTF` and a
   matching vermagic from one build, but the loader verdict (`failed to validate
   module […] BTF`) can only be observed at load time. If it occurs, the repair
   is the DP-2p rollback, not `ALLOW_BTF_MISMATCH` (that is what M2 removes).
3. **No crash-log capture path is active.** `logbookd` is crashed, pstore is
   root-only and was never read as root, `/var/log/dmesg` is per-boot. Without
   instrumentation, a repeat incident would again be unattributable.
4. **Module tree is write-protected by convention, not by tests.** The device
   tree is byte-identical to the M2 archive today; any future package operation
   that touches `/lib/modules` would invalidate that (boot-deploy flashing is
   already disabled by `/etc/deviceinfo`).
5. **Battery/power.** The last incident coincided with a bus-powered dock
   discharge; power instability remains unexcluded. A dock-powered validation
   should start from a charged battery or use a PD-pass-through arrangement.
6. **Slot-B/Android remains unverified** (shared userdata overwritten); rollback
   is slot-A re-flash only, never a slot switch.

### Bounded runtime monitoring proposal (after deployment, one session)

* Before flash (root/interactive, owner): save `dmesg`, `ls -la /sys/fs/pstore`
  and any `dmesg-ramoops-*`/`console-ramoops-*` files; note boot id.
* Arm capture from the host before the reboot: one SSH stream
  `ssh … 'dmesg -w'` to a local timestamped file, one heartbeat stream
  (`while :; do date -u; cat /proc/uptime; done`) and a `ping` to the phone.
* Keep a **second** independent path over USB (`usb0`, 172.16.42.1) so Wi-Fi loss
  does not hide evidence.
* Bound: 60 min observation. Stop on the first new UFS error, kernel oops,
  watchdog line, vblank-timeout storm, DPU cmd-encoder error storm, or display
  freeze; save logs and do **not** reboot automatically.
* If a freeze occurs: the SSH/heartbeat streams continuing ⇒ internal-DSI-only;
  all streams stopping ⇒ system-level. After any reset, read `/sys/fs/pstore`
  **as root** before anything else, then `dmesg`/`/var/log/dmesg`.

---

## 8. Proposed single controlled M2 test (requires separate authorization)

Preconditions — abort on any failure:

1. Owner physically present; direct PC↔phone USB data cable (no dock/AV adapter
   in the flashing path); no other agent operating the phone.
2. **Fresh battery reading ≥ 60 % immediately before flashing (owner policy
   2026-11-22), charging connection active, stable voltage, safe battery
   temperature** (10–45 °C); stop if capacity drops below 60 %, voltage becomes
   unstable or temperature is unsafe.
3. `fastboot devices` returns `37d5a1f7`; getvars answered
   (`current-slot: a`, `partition-size:boot_a 0x6000000`,
   `max-download-size 805306368`, `battery-voltage`); if getvars are stale,
   `fastboot reboot-bootloader` once and re-query.
4. Host image re-hashed immediately before the write:
   `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95`
   (`build/m2-dp2p/boot-m2-dp2p.img`, 27 590 656 B).
5. Rollback images present and hashed on the host: DP-2p `45055780…`,
   Candidate B `1fa6dabb…`, Stage A `3b55051b…`.

Procedure (one write, no retry):

1. Owner reboots to bootloader (`adb reboot bootloader` or power+volume).
2. Read-only preflight: `fastboot getvar serialno/product/current-slot/
   partition-size:boot_a/max-download-size/battery-voltage`.
3. `fastboot flash boot_a build/m2-dp2p/boot-m2-dp2p.img` — exactly one write.
   Stop on any non-OKAY output; do not retry.
4. `fastboot reboot` (separately authorized).
5. Validation in this one session (all required):
   1. rootfs mounted + **new boot ID**;
   2. `uname -r` = `7.0.0-sm8150-panel`;
   3. `/lib/modules/7.0.0-sm8150-panel` present and depmod data present;
   4. essential modules load: Wi-Fi (`ath10k_snoc`), Bluetooth (`btqca`,
      `hci_uart`), HID (`hid-generic`, `usbhid`), `evdev`, `uinput`,
      `typec_displayport`;
   5. **no `BTF:` / `failed to validate module` / `Unknown symbol` /
      `disagrees about version` in dmesg**;
   6. Wi-Fi SSH works;
   7. Bluetooth keyboard + mouse work;
   8. internal DSI display works;
   9. external DP at 2560×1080;
   10. extended XFCE desktop works;
   11. no new UFS errors, kernel oops, watchdog reset or sustained display
       freeze during the bounded observation;
   12. battery and thermal readings stable.
6. **If the test fails: rollback (below), then stop. No automatic second boot
   experiment.**

Rollback (each step needs its own authorization; no slot switch, no `_b`
partition, no repartition):

1. `fastboot flash boot_a build/matched/boot-dp2p-btf.img` — the protected,
   display-validated baseline `45055780…`; or Candidate B `1fa6dabb…`; Stage A
   `3b55051b…` as last resort.
2. `fastboot reboot`.
3. Verify: new boot ID, `uname -r` = `7.0.0-sm8150`, Wi-Fi SSH, BT HID, internal
   display, DP/XFCE if required; `/etc/deviceinfo` still `38f45d3c…`, slot `_a`.

---

## 9. Evidence index

* `artifacts/m2-preflight/m2-preflight-verification.txt` — 109 automated checks
  (checksums, boot header, DTB preservation, config, modules, device tree).
* `artifacts/m2-preflight/initramfs-audit.txt` — Stage A initramfs audit.
* `artifacts/m2-preflight/module-elf-audit.txt` — all 825 modules: vermagic + BTF.
* `artifacts/m2-preflight/device-readonly-snapshot-20261122.clean.txt` —
  identity, battery, thermal, modules manifest, depmod, dmesg signals, DRM,
  sessions.
* `artifacts/m2-preflight/device-incident-evidence-20261122.clean.txt` — full
  dmesg, pstore/watchdog state, power supplies, DRM, Xorg logs, input, BT.
* `artifacts/m2-preflight/device-identity-layout-20261122.txt` — model/slot,
  fstab/mount layout, depmod resolution (`modprobe -n -v`).
* `artifacts/m2-preflight/logbookd.db` + `logbookd-analysis*.txt` — the only
  surviving multi-boot log store (ends before the freeze; contains the
  clk-rcg2 call trace and the DP-2p temp-session log).
* `tools/m2/*` — reproducible audit scripts.

---

## 10. Final preparation for the controlled test (2026-11-22 14:20–14:32 local)

Status: **prepared; not authorized, not executed.** `docs/m2-deployment-runbook.md`
holds the GATE A–E checklist. No flash, reboot, service restart or persistent
configuration change was made.

Read-only preflight (`artifacts/m2-preflight/gate-a-preflight-20261122.txt`).
The initial run passed 15/15; after the battery-policy revision the tool gained
explicit voltage/temperature checks and the fresh run passed **17/17**. Battery policy was revised by the owner on 2026-11-22 from ≥ 80 %
to **≥ 60 %** (fresh reading immediately before flashing, active charging
preferred, stable voltage, safe temperature); the preflight tool and this row
reflect the revised policy:

| Condition | Observed |
|---|---|
| Wi-Fi SSH + USB SSH recovery paths | both work (`7.0.0-sm8150` answered over 10.187.1.109 and 172.16.42.1) |
| Direct USB to the PC, no dock | host `UsbNcm Host Device #2` @ 172.16.42.2, phone `usb0` @ 172.16.42.1; Type-C partner is not the AMA dock, no DP/hub devices; DP-1 disconnected |
| Battery | **86 %** at the revised preflight (rose 65→68→74→76→78→86 % over the session) — far above the ≥ 60 % policy; charger `online=1`, battery 24.0 °C, battery voltage 4.30–4.34 V stable |
| Serial / identity | `37d5a1f7`, OnePlus 7 `guacamoleb`, `prjname=18857`, hw 14, SM8150 |
| Slot | `_a` |
| Kernel / boot image in `boot_a` | `7.0.0-sm8150`, DP controller `okay` (DP-2p image still installed) |
| `boot_a` size | 196 608 sectors = **100 663 296 B** (= `0x6000000`) |
| UFS | `limit-hs-gear=3`, no UFS errors |
| Protected artifacts | **14/14 SHA-256 match** (`baseline-manifest-20261122.txt`) |
| Module trees | `/lib/modules/7.0.0-sm8150-panel` 825 modules byte-identical to the M2 archive (second independent snapshot); old tree 826 untouched |
| Boot policy | `/etc/deviceinfo` `38f45d3c…`; Stage A DTB `e23b31e0…` untouched |
| Competing operations | only the audit host's SSH peers; no X, no competing agent |

Crash-diagnostics preparation:

* `tools/m2/capture-dmesg.ps1` — host-side polled kernel-log capture with UTC
  timestamps, reboot detection and reconnect; self-tested (738-line initial
  dump + incremental lines).
* `tools/m2/capture-heartbeat.ps1` — 5 s heartbeat (boot_id, uptime, battery,
  thermal, wlan, DSI DPMS, DP status); self-tested.
* `tools/m2/root-pstore-capture.sh` — owner-run, read-only pstore/ramoops
  capture that never clears records. **Not yet executed**: `sudo` is
  interactive-only for `pmos`, so this remains a one-command owner step before
  GATE A.
* ramoops is registered in the running kernel and the reserved-memory region is
  intact; no records are cleared.

Remaining blocker for the flash request: only the owner's explicit GATE A
authorization (plus the owner-confirmed physical presence/root pstore step and
the fresh battery re-check immediately before the write under the revised
≥ 60 % policy). All automatable preconditions pass.
