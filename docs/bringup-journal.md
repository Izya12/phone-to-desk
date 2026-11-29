# Bring-up journal

20 November 2026. OBSERVED under LineageOS on GM1901: the owner saw HDMI output and Android reported 2560 × 1080 at 60 Hz. Historic slot b. UPSTREAM: GM1903 headless boot. UNTESTED: native DP, input and charging under load.

**Status at the last update below (see the final entry):** Gate 0 passed; Phase 1
artifacts built; Phase 2 hardware attempts 1–8 (v0, v2hdr, v3, v4, v5, v5 repeat,
stock sanity, repacked-stock discriminator) produced **no evidence of mainline
kernel execution**. The hardware loop is **stopped**. The earlier "v5 passed the
ABL" / "ABL gate solved" / "AVB not enforced" claims are **withdrawn** — see
[phase2-root-cause-analysis.md](phase2-root-cause-analysis.md),
[phase2-experiment-matrix.md](phase2-experiment-matrix.md) and
[phase2-next-decision.md](phase2-next-decision.md). Leading diagnosis: the intact
stock DTBO blocks the mainline DTB (the ABL overlay needs 237 labels that the
mainline tree does not have), consistent with the upstream requirement to erase
`dtbo`. No partition was written at any point.

Offline source review: patch 0004 explicitly requires erased DTBO for the author's ABL selection. No matching stock GM1901 overlay is present in the project. Next obtain the exact installed-build boot and DTBO artifacts, verify provenance, and compare selection and fixups offline. The first hardware decision depends on that comparison and a recovery kit.

For each run record date, board, OS, phase, single changed variable, inputs and digests, exact commands, redacted log location, observations, pass/fail criterion and next step. Keep logs from interrupted attempts.

## 2026-11-20 — Phase 0 offline hardening (no writes, no reboot)

- Board/OS: GM1901 `guacamoleb`, LineageOS 22.2-20250504-NIGHTLY (BP1A.250405.007), slot `_b`, bootloader unlocked (`orange`), serial `37d5a1f7`.
- Phase: 0. Changed variable: none — every command was a bounded read-only query or a host-side download. No partition writes, no reboot, no unlock.
- Commands: `adb devices -l`; `adb shell getprop`, `dumpsys battery`, `ls -l /dev/block/by-name`, `readlink -f /dev/block/by-name/*`, `cat /sys/devices/soc0/*`; host `Invoke-WebRequest` against `download.lineageos.org/api/v2/devices/guacamoleb/builds` and `mirrorbits.lineageos.org`; `sha256sum`/`Get-FileHash` on downloads; `tools/inspect_android_images.py`, `tools/enumerate_dtb.py`, `tools/vendor/avbtool.py info_image`. Raw evidence: `docs/evidence/2026-11-20-phase0/`.
- Inputs/digests (all re-hashed locally, all match publisher API): `boot.img` sha256 `4e4bfc6117cf3121e0d7b5cd15dfd43f4d286529df6687e573167fd9b2767cca`; `dtbo.img` `22d4c42a08cb56c5a48bece8548f7654636d71a485111dd0d64e00e809c1ada9`; `vbmeta.img` `0f814b617f73ce112e1a61451be02c5ed7d47cfcea85a9453ba13c58bd84c7a3`; signed ROM zip `f746438e9d6b68c86ba19b9dbe2445ecc0fc47faafc3b3a7a490b48a2971a782` (1 206 107 809 B). Kit build `lineage-24.0-20261115-nightly-guacamoleb-signed`.
- Observations (OBSERVED): battery 18 %, USB 500 mA, 32.3 °C, boot reason `shutdown,battery`; `soc_id` 339 / revision 2.2 / platform MTP / SDM855; `ro.boot.prjname` 18857, `ro.boot.hw_version` 14, `ro.boot.rf_version` 1; `/proc/device-tree` and `/proc/cmdline` are SELinux-denied to `shell`; `adb root` refused because the LineageOS *Rooted debugging* toggle is off. The 24.0 `boot.img` is boot header v2 and carries **20 concatenated DTBs** (5 project dtsi numbers 18821/18857/18865/19801/19863 × SM8150/SM8150P × SoC v1/v2, all `qcom,board-id <8 0>`, selection by `oplus,dtsi_no` + `oplus,pcb_range`); the expected match for this unit is dtsi 18857, `msm-id <339 0x20000>`, PCB 14. The 24.0 `dtbo.img` holds 10 overlay fragments; the expected one is entry 1 (dtsi 18857, pcb 12–55). The 24.0 `vbmeta.img` has AVB flags 3 (verity + verification disabled), SHA256_RSA4096, and hash descriptors for boot/dtbo plus hashtrees for system/vendor. The published `boot.img` ramdisk decompresses (legacy LZ4, 603 cpio entries) and contains `system/bin/recovery`, `system/etc/recovery.fstab` and the recovery init files, confirming the official statement that the recovery image for this A/B device is the build's `boot.img`. Its `fstab.qcom` shows `system`/`vendor` as slot-select static partitions (no `super`; 122 by-name entries) and `/data` on `userdata` (ext4/f2fs, file-based encryption). The official install guide names the recovery file `boot.img` and flashes it with `fastboot flash boot boot.img` (A/B recovery-as-boot), with `dtbo.img` and `vbmeta.img` flashed as "additional partitions".
- Blocking observation (OBSERVED upstream): the installed 22.2-20250504 build is no longer published — the device API lists only 23.2/24.0 and `20250504` artifact URLs return 404. Gate 0 therefore relies on the documented compatible replacement 24.0 kit (firmware requirement Android 12, satisfied by the installed Android 12 vendor fingerprint `SKQ1.211113.001`) unless the exact installed images are captured from the device itself.
- Outcome: Gate 0 offline requirements satisfied; hardware rehearsal not started. Phase 0 remains open pending owner charge/backup/bootloader rehearsal and the two decisions in `docs/phase0-status.md` (recovery-kit substitution; Phase 1 build host).
- Next step: owner charges the phone and confirms acceptance of the 24.0 kit; optionally enable *Rooted debugging* for a read-only `dd` of `boot_b`/`dtbo_b`/`vbmeta_b`; then the owner-run bootloader rehearsal. Phase 1 source checkout can start in parallel on a Linux host.

## 2026-11-20 — Phase 0 exact artifact capture (read-only root dd)

- Board/OS: GM1901 `guacamoleb`, LineageOS 22.2-20250504-NIGHTLY, slot `_b`, serial `37d5a1f7`.
- Phase: 0. Changed variable: `adbd` privilege only — `setprop service.adb.root 1` (the switch behind LineageOS *Rooted debugging*; `ro.debuggable=1` already set), then `adb unroot`. No partition writes, no reboot, no unlock/erase. Device verified back to `uid=2000(shell)`, `service.adb.root=0`.
- Commands: `od -An -tx1 /proc/device-tree/{model,compatible,qcom,msm-id,qcom,board-id,qcom,msm-name,oplus,dtsi_no,oplus,pcb_range,qcom,pmic-name}`; `cat /proc/cmdline`; `cat /sys/class/block/<dev>/size`; `adb -s 37d5a1f7 exec-out "dd if=/dev/block/<dev> bs=1M"` for `boot_{a,b}`, `dtbo_{a,b}`, `vbmeta_{a,b}`; `adb unroot`. Parsed with `tools/inspect_android_images.py`, `tools/enumerate_dtb.py`, AOSP `avbtool info_image`.
- Inputs/digests (SHA-256, byte-exact dumps, sizes equal partition sizes): `boot_b` `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d`; `dtbo_b` `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75`; `vbmeta_b` `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe`; `boot_a` `d90e1de43a0b3d201a0fa0c12ee1016827acb3fa963cd0ae2582c6f7851d5b70`; `dtbo_a` `4e03b331fb34ce3d65cf63d976cc0f630eee8d2c97568cdc2288a696b6dd8d43`; `vbmeta_a` `90973d2b1492acc367e3989f77472690286b3ec5e98e6d0a91d788bf56a5135e`. Sizes: boot 100 663 296 B, dtbo 25 165 824 B, vbmeta 65 536 B.
- Observations (OBSERVED): slot b is the installed 22.2-20250504 build (boot ramdisk `ro.bootimage.build.date` 2025-05-04 02:03:48 UTC; `vbmeta_b` fingerprint `OnePlus/lineage_guacamoleb/guacamoleb:15/BP1A.250405.007/6837089661:userdebug/release-keys`); slot a holds the previous 22.2-20250427 nightly (2025-04-27 05:04:26 UTC, fingerprint `…/29db2f8f96…`). Both vbmeta images: AVB flags 3, SHA256_RSA4096, LineageOS key sha1 `2597c218…`, hash descriptors for boot/dtbo and hashtrees for system/vendor (system image 3 583 123 456 B, vendor 1 056 714 752 B, dtbo image 3 213 651 B). `/proc/cmdline` exposes the bootloader's own selection: `androidboot.dtb_idx=4`, `androidboot.dtbo_idx=1`, `prjname=18857`, `hw_version=14`, `platform_id=339`, `platform_name=SM8150`, `project_codename=guacamoleb`, `slot_suffix=_b`, `verifiedbootstate=orange`, `secboot=enabled`, `enable_dm_verity=1`, `lk_version=V1.0`. Live merged device tree: `model` "Qualcomm Technologies, Inc. SM8150 MTP 18857", `qcom,msm-id <339 0x20000>`, `qcom,board-id <8 0>`, `oplus,dtsi_no <18857>`, `oplus,pcb_range <12 55>`, `qcom,pmic-name` PM8150. The DTBO payload (first 3 213 651 B) is byte-identical between slot A, slot B and the published 24.0 `dtbo.img`; only 10 bytes at offset 3 215 940..949 differ (a small `3.0`/`4.0` version marker).
- Outcome: Gate 0's original-image and overlay-selection requirements are fully evidenced; the offline prediction (base DTB index 4 + DTBO entry 1) is confirmed by the bootloader's own `dtb_idx`/`dtbo_idx` values. Phase 0 remains open only for owner charge, backup and bootloader rehearsal.
- Next step: owner charges to ≥90 %, backs up `userdata`, and runs the bootloader rehearsal; then Phase 2's `fastboot boot` experiment can be prepared against the exact stock pair. Phase 1 build host decision still pending.

## 2026-11-20 — Phase 0 bootloader rehearsal; GATE 0 PASSED

- Board/OS: GM1901 `guacamoleb`, LineageOS 22.2-20250504-NIGHTLY, slot `_b`, serial `37d5a1f7`. Owner permission for the rehearsal: granted ("4 — Даю разрешение на выполнение"). Owner also decided: continue at the current charge level; personal-data backup not needed (phone not in use); on restore install the current LineageOS build (24.0) — exact build number not important.
- Phase: 0. Changed variable: device mode only (Android → ABL fastboot → Android). No unlock, flash, erase or partition write.
- Prerequisite fixed on the host: the phone enumerated in fastboot as `USB\VID_18D1&PID_D00D` without a driver (`Code 28`); the DriverStore copy was a Meta/Oculus `android_winusb.inf` (VID 2833 only) and Google USB Driver r13 does not declare `PID_D00D`. The owner installed the "Android Bootloader Interface" driver (provider Google, Inc., service WinUSB); `fastboot devices` then showed `37d5a1f7`.
- Commands: `adb -s 37d5a1f7 reboot bootloader`; `fastboot devices`; `fastboot getvar current-slot|slot-count|has-slot:boot|has-slot:dtbo|has-slot:vbmeta|product|variant|unlocked|secure|serialno|is-userspace|battery-voltage|battery-soc-ok|max-download-size|version-baseband|version-bootloader`; `fastboot oem device-info`; `fastboot getvar all`; `fastboot getvar partition-size:{boot,dtbo,vbmeta,system,vendor,userdata,metadata,misc}`; `fastboot reboot`. Raw: `docs/evidence/2026-11-20-phase0/bootloader-rehearsal/`.
- Observations (OBSERVED): `current-slot: b`, `slot-count: 2`, `has-slot:boot: yes`, `unlocked: yes`, `secure: yes`, `serialno: 37d5a1f7` (same as ADB), `product: msmnile`, `variant: SDM UFS`, `battery-voltage: 4125`, `battery-soc-ok: yes`, `max-download-size: 805306368`. Unsupported on this ABL: `has-slot:dtbo`/`has-slot:vbmeta` ("GetVar Variable Not found"), `is-userspace`, `version-bootloader` ("unknown command"), `getvar all`, and most `partition-size:*` — only `partition-size:dtbo = 0x1800000` (24 MiB) and `partition-size:system = 0xD9000000` (3 640 655 872 B) answered, both matching the on-device sizes. `oem device-info`: Verity mode true, Device unlocked true, critical unlocked false, Charger screen enabled true. Return: `fastboot reboot` OK, ADB after 16 s, `sys.boot_completed=1` after 50 s, `ro.boot.bootreason=bootloader`, slot `_b`, build unchanged, battery 40 %, 34.4 °C.
- Outcome: **Gate 0 passed.** Owner decisions recorded: charging continues from 40 %; `userdata` backup waived by the owner; restore target = current official LineageOS build (24.0 kit, already verified); bootloader rehearsal complete with a confirmed return to the running system. Open host limitation: the Google WinUSB "Android Bootloader Interface" driver must remain installed for future `fastboot boot` experiments.
- Next step: Phase 1 — choose/install the Linux build host (decision D2), pin pmbootstrap and pmaports revisions, apply the two port patches and build. Phase 2 (`fastboot boot` diagnostic image) follows the successful build.

## 2026-11-20 — Phase 1 build environment and first kernel build (in progress)

- Board/OS: GM1901 `guacamoleb` target; build host is a Docker Desktop Debian 13 privileged container on the Windows PC (8 CPUs, ~3.9 GiB RAM, loop devices, aarch64 binfmt/QEMU). The owner-provided LXC (10.187.1.225, Debian 13, 1 vCPU, 1 GB RAM) was evaluated and rejected for the build: no `/dev/loop*` (unprivileged LXC, `mknod` denied) and too little RAM; it was not modified.
- Phase: 1. Changed variable: none on the device (no USB, no device contact). Build-only work.
- Upstream discovery (OBSERVED): postmarketOS has been renamed **Nura**. Live repos are `https://gitlab.nura.eco/nura/pmbootstrap` and `.../pmaports`; the kernel fork is `gitlab.postmarketos.org/soc/qualcomm-sm8150/linux` (redirects to nura). `gitlab.com/postmarketOS/*` is frozen (its master still shows the 6.4 kernel) and is not used. Both GitLab hosts run Anubis for browser requests, but `git clone` and `/-/archive/` downloads work. `mirror.postmarketos.org` is dead (redirect then connection drop); working mirrors: Alpine `https://mirror.yandex.ru/mirrors/alpine/`, pmaports binaries `https://ftp.halifax.rwth-aachen.de/postmarketos/`.
- Inputs/digests: pmbootstrap tag `3.12.1` commit `7d23010a125ca7386fec4e390d14128b6c24d266`; pmaports `main` commit `31061f0c56c87c3b4061b836b1f83b2523b524da` (pmaports.cfg version 7, `pmbootstrap_min_version=3.11.0`, channel `edge`); port `ca85c2a0…`; kernel package `linux-postmarketos-qcom-sm8150` pkgver 7.0.0 pkgrel 3, source tag `v7.0.0-sm8150` (commit `8e126dbc…`); kernel config sha512 `3c2f9f6b…`.
- Commands (inside container): `git clone` pmbootstrap at 3.12.1; pmaports shallow fetch by commit; `device/testing/device-oneplus-guacamoleb` copied from the port; kernel source list extended with patches 0004/0006; `pmbootstrap checksum linux-postmarketos-qcom-sm8150` (exit 0, sha512 of the two patches recorded); `pmbootstrap build --force linux-postmarketos-qcom-sm8150` with `-j 3`.
- Observations: native chroot created (298 MB initially, 3.3 GB with toolchain); kernel tarball `linux-v7.0.0-sm8150.tar.gz` downloaded and checksummed; `make ARCH=arm64 LLVM=1` compiling with clang at ~5 jobs, load ~7.8 on 8 CPUs, memory ~1.4 GiB of 3.9 GiB used. Work folder version file `8` written manually because the work dir was created without `init`; pmaports remote rewritten to the canonical URL and a local `main` branch created so pmbootstrap accepts the clone.
- Outcome: build in progress. Environment details and remaining Gate 1 steps in `docs/phase1-build.md`.
- Next step: finish kernel build, build the device package, run `pmbootstrap install` + `export`, extract and hash the images, verify `qcom/sm8150-oneplus-guacamoleb` DTB and rootfs contents.

## 2026-11-20 — Phase 1 build completed (kernel, device, install, export)

- Board/OS: GM1901 `guacamoleb` target; no device contact (build host only).
- Phase: 1. Changed variable: none on hardware.
- Inputs/digests: pmbootstrap 3.12.1 (`7d23010a…`), pmaports main `31061f0c…`, kernel package `linux-postmarketos-qcom-sm8150` 7.0.0-r3 (source tag `v7.0.0-sm8150`, commit `8e126dbc…`), patches 0004/0006 with sha512 `13866bb6…` / `bf0a3c23…` added to the kernel APKBUILD and checksummed.
- Commands: `pmbootstrap checksum linux-postmarketos-qcom-sm8150`; `pmbootstrap build --force linux-postmarketos-qcom-sm8150` (cold 24.5 min, `-j 3`); `pmbootstrap build device-oneplus-guacamoleb`; `pmbootstrap install --split --password pmos --sector-size 4096`; `pmbootstrap bootimg_analyze …/boot/boot.img`; `pmbootstrap kconfig check linux-postmarketos-qcom-sm8150`; `pmbootstrap export`; second `build --force` for reproducibility. Full report: `docs/phase1-gate1-report.md`.
- Observations (OBSERVED): kernel build succeeded; `sm8150-oneplus-guacamoleb.dtb` (98 028 B) built; kernel apk sha256 `3e45023d…`; device apk `3b829829…`. Exported `boot.img` (27 566 080 B, sha256 `148b90de…`) is an Android header-v0 image with kernel 17 096 278 B, ramdisk 10 464 295 B, page 4096, and an appended DTB at offset 17 002 346 (`totalsize` 98 028) whose properties are `model "OnePlus 7"`, `compatible "oneplus,guacamoleb"`, `qcom,msm-id <339 0x20000>`, `qcom,board-id <0 0>` — exactly the ABL keys required by the upstream port and consistent with this unit's observed `soc_id 339`. `bootimg_analyze` reproduces the deviceinfo packaging parameters; `kconfig check` passed. Rootfs image (`322ebe41…`, 783 MiB used) has 826 modules for `7.0.0-sm8150`, sshd in the default runlevel, `authorized_keys` for `pmos`, hostname `gm1901`, and generic WCN3990 firmware (`.zst`). Initramfs (zstd, 334 cpio entries) is the standard boot initramfs, not a diagnostic one.
- Reproducibility: second clean build (ccache-warm, 2 min) — all 826 module payloads, the DTB and `kernel.release` are byte-identical; `vmlinuz` differs in 72 bytes only (embedded `UTS_VERSION` build timestamp). Documented; the tested Phase 2 image must be pinned by hash `148b90de…`.
- Known limitation: `pmbootstrap initfs extract/ls` fails on this host with chroot exit 126 (nested binfmt quirk under Docker Desktop); initramfs inventory was produced manually with `zstd -d` + `cpio -it`.
- Outcome: Gate 1 build artifacts and reports are produced; the only open Gate 1 item is Wi-Fi firmware provenance (OxygenOS 11 `modem`, OxygenOS 12 `wlanmdsp.mbn`, OnePlus `bdwlan.bin`), which is not present locally and is not required for a first USB-networking diagnostic boot.
- Next step: Phase 2 — build a RAM-only diagnostic boot image (own initramfs with USB networking, SSH/serial console and a read-only event collector), then the owner-run `fastboot boot` experiment.

## 2026-11-20 — Phase 2 diagnostic RAM image built and VM-tested

- Board/OS: GM1901 `guacamoleb` target; no hardware boot yet (build/VM only). ADB was authorized briefly (build 22.2-20250504, battery 100 %) then returned to `unauthorized`, so the phone step is pending owner authorization.
- Phase: 2. Changed variable: a purpose-built boot image instead of the Phase 1 rootfs image; no partition touched.
- Inputs/digests: image `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram.img`, 18 636 800 B, sha256 `6e242a24…`; kernel `Image.gz` `367414e3…` + appended guacamoleb DTB `8bcbe47d…` (`msm-id <339 0x20000>`, `board-id <0 0>`); initramfs sha256 `240f247e…`; header v0/page 4096; cmdline `console=tty0 loglevel=7 rdinit=/init panic=10 diag=1`.
- Build: `tools/diag/build-initramfs.sh` assembles Alpine aarch64 `busybox-static` 1.38.0 + `dropbear` 2026.94 (password logins disabled, key-only) with `tools/diag/init` and `tools/diag/collect.sh`; `tools/mk_android_bootimg.py` packs the `append_dtb` layout used by postmarketos-installkernel. Build-time safety audit (non-comment): no fsck/blkid/swapon/mkfs/partprobe/tune2fs/e2fsck, no block-device mount or read — PASS; `ash -n` syntax checks pass.
- init behaviour: mounts only proc/sys/devtmpfs/devpts/tmpfs/configfs; RNDIS gadget via configfs (`usb0` 172.16.42.1/24 for the PC) or eth0+DHCP in QEMU mode; starts dropbear and a bounded `/tmp/collect` logger (kmsg stream plus 5-second snapshots of mounts, block-device listing only, net, USB, power, thermal, DRM status/modes, UDC) with 4 MB rotation; stays alive as PID 1.
- VM test (OBSERVED, QEMU aarch64 virt): kernel booted, init completed, DHCP 10.0.2.15, pubkey SSH login as root, mount table contained no block device, collector logs grew while SSH was disconnected (uptime 29.8→45.1 s, snapshots 162→243 lines). Raw: `artifacts/pmos/2026-11-20-diag/qemu-serial.log`, `qemu-ssh-output.txt`. Design/limitations: `docs/phase2-diag-image.md`.
- Not testable in VM: sm8150 clock/regulator/display, DWC3 device controller, RNDIS gadget, ABL/DTBO behaviour. Hardware boot is UNTESTED.
- Outcome: image ready for `fastboot boot`; Wi-Fi firmware still absent (USB networking only).
- Next step: owner authorizes ADB USB debugging (currently `unauthorized`) and the temporary boot (`adb reboot bootloader` → `fastboot boot`), then capture fastboot/battery/digest/mount/log evidence and return-to-Android result (Gate 2).

## 2026-11-20 — Wi-Fi firmware dependency resolved (bundle + offline validation)

- Board/OS: GM1901 `guacamoleb`; phone only queried read-only over ADB (no root, no partition access, no writes). Vendor fingerprint `OnePlus/OnePlus7/OnePlus7:12/SKQ1.211113.001/P.202303230244:user/release-keys`, baseband `Q_V1_P14,Q_V1_P14`, slot `_b`; `/vendor/firmware_mnt` is `/dev/block/sde32` (modem_b) mounted ro vfat and is not readable by the shell user.
- Phase: 2 (Wi-Fi prerequisite). Changed variable: host-side firmware bundle only; the USB-only Phase 2 image and Phase 1 build are untouched.
- Sources (OBSERVED): official OOS 11.0.8.1 GM57AA full OTA `OnePlus7Oxygen_14.P.44_OTA_0440_all_2205261923_742274f6d32.zip` (2 583 668 604 B, MD5 `b70021de…` matches the published XDA index) and OOS 12 `GM1901_11.H.40_4400_202303231752` (3 533 989 081 B, sha256 `2fb69827…`; the device's vendor build date `P.202303230244` matches this build). Both extracted offline with the port's `payload_extract.py`; `modem` images mounted `-o loop,ro`; no Android install/downgrade.
- Key digests: OOS 11 `modem.mdt` `a7051126…` + 30 segments totalling 75 885 395 B (fit the 157 286 400 B `mpss_mem`); OOS 12 `wlanmdsp.mbn` `c3c22b29…` = `WLAN.HL.3.0.c8-00232` (the port's documented working version), `bdwlan.bin` `e90f6d6b…` (MD5 `e83fe8a2…`); `board-2.bin` generated with qca-swiss-army-knife `ath10k-bdencoder` as `bus=snoc,qmi-board-id=ff`, 26 396 B, sha256 `fd003f19…`, validated with `-i` (BoardMD5 equals bdwlan MD5); generic `firmware-5.bin` 60 B `fef6539e…` from Alpine `linux-firmware-ath10k 20261019-r0`.
- Integration (OBSERVED, host-side): bundle layout `lib/firmware/ath10k/WCN3990/hw1.0/{board-2.bin,firmware-5.bin}` + `lib/firmware/qcom/sm8150/oneplus7/{modem.mdt,segments,jsn,wlanmdsp.mbn}` (path matches the pinned DTS `&remoteproc_mpss firmware-name`). Kernel apk's `modules.dep` has no dependencies (826 empty lines), so a correct one was regenerated with kmod 34.2 `depmod`; the Wi-Fi image ships 13 modules (ath10k_snoc chain 8 modules, qcom_q6v5_pas 6, qcom_wcnss_pil 5). A separate Wi-Fi variant of the diagnostic image was built: `oneplus7-gm1901-test-ram-wifi.img`, 59 150 336 B, sha256 `fdaa998e…`, cmdline adds `diag.wifi=1`, initramfs `36c88a06…`; offline extraction of the packed image confirmed all firmware hashes, 30 segments, the patched init and the module dependency file. The USB-only image remains `6e242a24…`.
- Packaging: `packaging/firmware-oneplus-guacamoleb/APKBUILD` (proprietary local tarball; plain `board-2.bin` overrides the generic `.zst`; `apk del` restores generic state). Reproduction scripts in `tools/firmware/`; full record in `docs/phase2-wifi-firmware.md`, `manifests/sources.lock`, and `artifacts/firmware/guacamoleb-bundle-meta/manifest.json` (private, not committed).
- Uncertainties: port lists `wlanmdsp.mbn` as required, but no string in this kernel's modules/DTS requests it (shipped anyway at the documented path); board name assumes QMI board id `0xff` (fallback name); OOS 12 modem "does not fit mpss_mem" per port could not be reproduced by segment-sum (78.9 MiB also < 150 MiB) — OOS 11 is used as documented. **Wi-Fi operation is UNTESTED**; it needs an owner-authorized `fastboot boot` of the Wi-Fi image, then dmesg/remoteproc/ieee80211 evidence and RAM log export.
- Next step: owner authorization for the Wi-Fi RAM boot (no writes, DTBO untouched, recovery = power cycle / `fastboot reboot`), then collect and document the result and update Gate 2.

## 2026-11-20 — Phase 2 split: USB-only preflight + Wi-Fi integration corrections

- Board/OS: GM1901 `guacamoleb`; phone queried read-only over ADB; **no boot performed**.
- Phase: 2. USB-only `oneplus7-gm1901-test-ram.img` (sha256 `6e242a24…`) remains the baseline and was not modified.
- Preflight (OBSERVED, docs/phase2-preflight-usbonly.md): ADB authorized, `37d5a1f7`, GM1901, slot `_b`, LineageOS 22.2-20250504 (incremental 6837089661), vendor build P.202303230244, baseband Q_V1_P14,Q_V1_P14, battery 100 % + USB powered, boot completed; fastboot 37.0.0 available; image size 18 636 800 B, sha256 recomputed and MATCHES; boot_a/boot_b/dtbo_a/dtbo_b/vbmeta_a/vbmeta_b dumps and the LineageOS 24.0 replacement kit re-hashed on disk and match the recorded values; recovery path documented (Power long-press, VolUp+VolDown+Power → fastboot, `fastboot reboot`, `panic=10`). Packed-image audit: only proc/sys/devtmpfs/devpts/tmpfs/configfs mounts, no mkfs/fsck/swapon/dd/tee/flash calls, one read-only `ls /dev/block` in the collector, zero firmware/module entries. Result: **READY, awaiting explicit permission**; Wi-Fi testing stays blocked on a successful USB-only run; DTBO will not be modified.
- Wi-Fi integration corrections (OBSERVED/INFERRED): kernel 7.0 has no reference to `wlanmdsp` anywhere under `drivers/` and SM8150 has no wpss/wcnss-pil DT node; `qcom_wcnss_pil` binds the legacy `qcom,wcnss-pil` binding and is now **excluded**. The chain is mpss remoteproc (`qcom_q6v5_pas`, firmware-name `qcom/sm8150/oneplus7/modem.mdt`) → QRTR (`CONFIG_QRTR=m`, `QRTR_SMD=m`, in-kernel `QCOM_QMI_HELPERS`) → WLAN PD (`QCOM_PDR_HELPERS`/`PDR_MSG` in kernel; MSA permission via `qcom_scm_assign_mem`) → `ath10k_snoc` (QMI/WLFW). Userspace is required for the full chain: `rmtfs` (remote storage; uses the `qcom,rmtfs-mem` node at 0xf2901000; **not started and no NV storage configured — would need separate approval if pointed at modemst1/2/fsg/persist**), `pd-mapper` (PD map JSONs, read-only), `tqftpserv` (serves wlanmdsp.mbn etc. over QRTR TFTP, read-only). Alpine edge has `rmtfs` 1.3-r0, `tqftpserv` 1.3-r0, `qrtr` 1.2-r1; `pd-mapper` not found in main/community (open item). They are not in the RAM initramfs, so the RAM Wi-Fi image can only validate the early chain stages.
- New Wi-Fi image (new name/hash, v1 untouched): `oneplus7-gm1901-test-ram-wifi-v2.img`, 59 162 624 B, sha256 `ca6f37fd…`, initramfs `8ba00ec5…`, 14 modules (adds `qrtr`+`qrtr-smd`, drops `qcom_wcnss_pil`), staged logging mpss→QRTR→ath10k_snoc. v1 `fdaa998e…` and baseline `6e242a24…` unchanged.
- Packaging fix (OBSERVED): tarball layout corrected to a single top-level dir with `ath10k/` and `qcom/` at its root; `sha512sums` filled (`722f92e2…`); real APK built: `firmware-oneplus-guacamoleb-20261120-r0.apk`, 39 054 330 B, sha256 `90945de9…`, 36 files under lib/firmware; install test adds 36 files, `apk del` leaves 0.
- Next step: owner permission for the USB-only RAM boot; after a successful result, package/validate the Wi-Fi userspace daemons (incl. locating or building `pd-mapper`) before any Wi-Fi hardware test.

## 2026-11-20 — USB-only RAM boot attempt 1: FAILED (header v0 vs stock v2)

- Owner authorized the USB-only boot; all preflight checks repeated immediately before the operation (ADB authorized, slot `_b`, battery 100 %/4320 mV, image sha256 `6e242a24…` re-verified, fastboot 37.0.0, unlocked/secure state read).
- OBSERVED: `adb reboot bootloader` → fastboot within ~6 s; `getvar current-slot: b`, `battery-voltage: 4320`, `unlocked: yes`, `secure: yes`; `fastboot boot oneplus7-gm1901-test-ram.img` returned `Sending 'boot.img' (18200 KB) OKAY [0.459s] / Booting OKAY [0.081s] / Finished 0.546s`. For the next 60 s the device stayed in **Fastboot Mode** (USB PnP `Android Bootloader Interface`, `fastboot devices` still listed the serial; owner photo confirms the OnePlus "Fastboot Mode" screen) — no kernel boot, no USB gadget, no ADB, no logs collectible.
- Recovery: `fastboot reboot` + owner manual reboot returned Android; `build=6837089661`, `slot=_b`, `boot=1`, fingerprint `P.202303230244` unchanged, battery 100 %. No write operation was performed at any point.
- FAILED status recorded; Wi-Fi tests remain blocked. Raw evidence in `artifacts/pmos/2026-11-20-diag/usbone-run-1/` (`preboot.txt`, `boot.txt`, `wait-1.txt`, `restore2.txt`, `postboot.txt`, `fail-fastboot-mode.png`).
- Root cause (INFERRED, from header comparison): stock `boot_b` uses **header v2** with a separate dtb section (`dtb_size 10 134 168`, `dtb_addr 0x1f00000`), while the diagnostic image was **header v0** with the DTB appended to the kernel blob; addresses for kernel/ramdisk/tags matched, but the ABL likely did not hand the mainline DTB to the kernel and fell back to Fastboot Mode. Not excluded yet: `fastboot boot` unsupported by this ABL — a stock `boot_b` dump sanity boot would separate the causes.
- Corrected artifact prepared (not booted): `oneplus7-gm1901-test-ram-v2hdr.img`, 18 636 800 B, sha256 `04a8d4206a04f1d7d910dd40a93f70923298e6061ced9d6f60a1260c5238ec11`, Android header v2, header_size 1660, dtb 98 028 B @ `0x1f00000`, second_addr 0x0, ramdisk identical to baseline (`240f247e…`). Baseline and Wi-Fi images untouched; retry requires a new explicit owner approval for the new hash.

## 2026-11-20 — USB-only attempt 2: sanity PASS, v2hdr FAILED, AVB/os_version lead

- Owner approved the retry sequence; run `usbone-run-2`.
- OBSERVED sanity check: `fastboot boot artifacts/device/2026-11-20-slot-b/boot_b.img` (sha256 `09f1d4fe…`) → `Sending OKAY / Booting OKAY`, Android returned as a normal system in ~12 s (`build=6837089661`, slot `_b`). Therefore the `fastboot boot` path itself works on this ABL.
- OBSERVED v2hdr attempt: `fastboot boot oneplus7-gm1901-test-ram-v2hdr.img` (sha256 `04a8d420…`) → `Sending OKAY / Booting OKAY`, but the device stayed in **Fastboot Mode** for 75 s (PnP `Android Bootloader Interface`, no USB gadget, no ADB). `fastboot reboot` restored Android (`build=6837089661`, slot `_b`, boot=1). No writes performed.
- Offline header analysis (OBSERVED): stock `boot_a`/`boot_b` and LineageOS 24 `boot.img` all carry an **AVB footer** (`AVBf` @100 663 232, v1.0, vbmeta 704 B) and `os_version 15.0.0 (2025-04)` (LineageOS 24: 17.0.0/2026-11); our images are unsigned and `os_version 0`. Remaining differences from a booting image: AVB signature, rollback/os_version, dtb size.
- Attempt 3 prepared (NOT booted, single-variable change): `oneplus7-gm1901-test-ram-v3hdr-osver.img`, 18 636 800 B, sha256 `684ffdeb9d8e224228c712ff3771f2e84b3b696c50a3bfa82f07cab1115d18e1`, header v2 with stock `os_version 15.0.0 / 2025-04`, dtb 98 028 B @ `0x1f00000`. Needs a new explicit owner approval.
- Hypothesis to test: ABL anti-rollback (`os_version`) vs AVB signature enforcement (`secure: yes`). If v3 fails too, unsigned `fastboot boot` is likely impossible under the no-write constraint; the owner then decides between host-side-only continuation and a separately authorized inactive-slot write. Wi-Fi stays blocked; DTBO untouched.

## 2026-11-20 — USB-only attempt 3: FAILED; AVB discriminator prepared

- Owner approved v3; run `usbone-run-3`. fastboot vars (OBSERVED): `current-slot b`, `secure yes`, `unlocked yes`, `product msmnile`, `max-download-size 805306368`, `battery-voltage 4306`.
- OBSERVED: `fastboot boot oneplus7-gm1901-test-ram-v3hdr-osver.img` (sha256 `684ffdeb…`, header v2, os_version 15.0.0/2025-04) → `Sending OKAY / Booting OKAY`, but the device stayed in **Fastboot Mode** for 100 s (no USB gadget, no ADB). `fastboot reboot` restored Android (`build=6837089661`, slot `_b`); no writes.
- Read-only Android facts (OBSERVED): `ro.boot.verifiedbootstate=orange`, `ro.build.type=userdebug`, `ro.debuggable=1`; Android kernel `4.14.356-openela` has `CONFIG_IKCONFIG=y` but **`CONFIG_KEXEC` not set** → kexec from the running Android is not possible as a no-write alternative.
- Status: os_version/rollback is ruled out (v3 matched stock `os_version 15.0.0 (2025-04)`); the remaining causes are AVB signature verification in the `fastboot boot` path or content constraints (DTB/format/padding).
- Discriminator prepared (NOT booted): stock `boot_b` unpacked and rebuilt byte-identically (kernel 50 057 924, ramdisk 18 688 215, dtb 10 134 168, v2 header, os_version 15.0.0) with only the cmdline changed (`diagtest=1` token), which destroys the AVB signature: `disc-stock-repack-modcmdline.img`, 78 893 056 B, sha256 `57220555e8532fe7be8c559706e4c415e840975df50ad8e57211cbbc25869159`. If it boots, ABL does not require AVB for `fastboot boot` (mainline failure is content-related); if it fails, AVB enforcement makes unsigned mainline RAM boot impossible under the no-write constraint and a new owner-level decision is required.
- Next step: owner approval for the single discriminator boot; Wi-Fi remains blocked.

## 2026-11-20 — Discriminator booted: ABL does not enforce AVB; DTB board-id lead → v4 prepared

- OBSERVED: `fastboot boot disc-stock-repack-modcmdline.img` (stock kernel/ramdisk/dtb rebuilt byte-identically, AVB signature destroyed by a cmdline token, sha256 `57220555…`) → `Sending OKAY / Booting OKAY`, fastboot disappeared by t+10 s and **Android returned over ADB at t+20 s**. Therefore the ABL does **not** require a valid AVB signature for `fastboot boot`; our mainline images fail because of content, not signature.
- OBSERVED (offline DTB analysis): stock boot header-v2 `dtb` section is a 10 134 168-byte container of **20 concatenated FDT variants**, all `qcom,board-id = <0x8 0x0>`; `qcom,msm-id` is `<0x153 0x20000>` (SM8150 v2.0, our SoC) or `<0x169 0x20000>`. Our mainline DTB already matches `qcom,msm-id` but had `qcom,board-id = <0x0 0x0>` — the plausible content-level rejection is ABL matching the DTB board id (or the container layout) before kernel handoff.
- Attempt 4 prepared (NOT booted, one variable): v4hdr image = mainline kernel/ramdisk + Phase 1 DTB with only root `qcom,board-id` patched `<0x0 0x0>` → `<0x8 0x0>` (patch verified by re-parsing; 98 028 B, header v2, os_version 15.0.0/2025-04, dtb @ `0x1f00000`): `oneplus7-gm1901-test-ram-v4hdr-board8.img`, 18 636 800 B, sha256 `226bcf11bf4ee3c9523f5ddd56103a8dc1e963a805835d482de61ae39c21ce29`; patched DTB `sm8150-oneplus-guacamoleb-board8.dtb` (sha256 `9285aada…`).
- Android restored after the discriminator run (`build=6837089661`, slot `_b`, boot=1). Next: owner approval to boot v4; if it fails, next variable is the DTB container layout (single FDT vs the 20-variant container). Wi-Fi stays blocked; DTBO untouched; no writes performed.

## 2026-11-20 — Attempt 4 (board-id patch) FAILED; v5/v6 candidates prepared

- OBSERVED: `fastboot boot oneplus7-gm1901-test-ram-v4hdr-board8.img` (sha256 `226bcf11…`, mainline DTB with root `qcom,board-id` patched to `<0x8 0x0>`) → `Sending OKAY / Booting OKAY`, device stayed in **Fastboot Mode** for 120 s (no USB gadget, no ADB). Android restored cleanly (`build=6837089661`, slot `_b`); no writes.
- Conclusion: matching `qcom,board-id` alone is not sufficient. Remaining differences vs the booting discriminator: kernel/ramdisk content+size and the DTB section shape/contents.
- Candidates prepared (NOT booted): v5 = v4 + root `compatible` reordered to start with `qcom,sm8150` (same 48-byte value, order only; `oneplus7-gm1901-test-ram-v5hdr-compat.img`, 18 636 800 B, sha256 `c6095bd19643ad4b0ad938bdc3de66207b889afb35c82bd97cd159cf8265010b`, DTB `sm8150-oneplus-guacamoleb-v5-compat.dtb` sha256 `9349e36e…`); v6 = mainline kernel/ramdisk with the stock 10 134 168-byte 20-FDT DTB container as the header-v2 `dtb` section (`oneplus7-gm1901-test-ram-v6hdr-stockdtb.img`, 28 676 096 B, sha256 `556b3dd78e087eed0f5b20572c8b9b83ecbcde897e7008e8366cc94d59fec44b`) — diagnostic for whether the ABL requires the stock DTB-container shape.
- Next: owner approval to boot v5, then v6 if needed.

## 2026-11-20 — Phase 2 hardware attempts 1–8: no mainline execution; hard stop and evidence review

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, LineageOS 22.2 `6837089661`, slot `_b`, unlocked (`orange`), `secure: yes`, battery 100 %.
- Phase: 2. Changed variable: per-run single-variable chain (verified by byte diff): v2hdr → v3 `os_version` (3 B) → v4 root `board-id <8 0>` (1 B) → v5 `compatible` order (47 B); control = stock `boot_b`; discriminator = stock repack with cmdline token and no AVB footer.
- Commands: `adb reboot bootloader`; `fastboot getvar current-slot|battery-voltage|unlocked|secure`; `fastboot boot <image>`; timestamped polling of `fastboot devices`/`adb devices`/Windows PnP; `fastboot reboot`. No `flash`, no `erase`, no slot change, no unlock.
- Inputs/digests (all re-hashed today): stock `boot_b` `09f1d4fe…` (100 663 296 B) and `boot_a` `d90e1de4…`; `dtbo_b` `9ddc90cf…`; discriminator `disc-stock-repack-modcmdline.img` `57220555…` (78 893 056 B; kernel/ramdisk/DTB byte-identical to stock, cmdline + `diagtest=1`, no AVB footer); v0 `6e242a24…`; v2hdr `04a8d420…`; v3 `684ffdeb…`; v4 `226bcf11…`; v5 `c6095bd1…`; v6 `556b3dd7…` (built, **never booted**); Wi-Fi variants `fdaa998e…`/`ca6f37fd…` (never booted). Full matrix: [phase2-experiment-matrix.md](phase2-experiment-matrix.md).
- Observations (OBSERVED): every image answered `Sending OKAY / Booting OKAY`. Stock `boot_b` (`usbone-run-2`) and the repacked discriminator (`usbone-run-4`) were followed by a running Android (~10–20 s). v0, v2hdr, v3, v4 kept the fastboot interface alive for 60–120 s with no ADB and no USB gadget. v5 (`usbone-run-6`) lost USB at t+70 s and its repeat (`usbone-run-7`) at t+48 s, with no ADB/gadget, no recorded recovery, and no independent screen photo. `usbone-run-8` attempted to re-read the discriminator cmdline but the `fastboot boot` failed at the USB transport layer (`Too many links`) and the property/`/proc/cmdline` check was run on a *different* Android session; `diagtest` was a bare token, never importable as `ro.boot.diagtest`.
- Ground truth after the loop (OBSERVED read-only): Android current session booted 16:52:18, slot `_b`, build unchanged, battery 100 %, ADB healthy; boot history `16:34:18, 16:43:22, 16:47:46, 16:52:18` with `ro.boot.bootreason=bootloader`; `/proc/cmdline` remains unreadable by `shell` (`Permission denied`). No restore is outstanding.
- Offline findings (OBSERVED, reproducible: `tools/phase2_forensics.py`, `tools/overlay_compat.py`, evidence in `docs/evidence/2026-11-20-phase2-forensics/`): stock base FDT #4 carries `__symbols__` with **1 626 labels**; DTBO entry 1 (the one this unit uses, `androidboot.dtbo_idx=1`) has **237 label fixups that all resolve against it**; the mainline `sm8150-oneplus-guacamoleb.dtb` has **no `__symbols__` node**, so **0 of 237** resolve and label-based overlay application must fail. Stock kernel payloads are `UNCOMPRESSED_IMG` (22.2) / raw `Image` (24.0); mainline images carry gzip `Image.gz`. Kernel config (extracted) has `USB_DWC3/USB_GADGET/USB_CONFIGFS_RNDIS/FRAMEBUFFER_CONSOLE = y`; mainline DTS has `/soc@0/usb@a6f8800 status=okay` and `/chosen/stdout-path="display0"` → `simple-framebuffer`, so USB gadget and console text were expected if the kernel had started.
- Corrections (WITHDRAWN): "Attempt 5 passed the ABL / ABL handoff achieved / ABL gate solved / `compatible` ordering is the discriminating requirement" — no execution evidence, no mechanism for `compatible` ordering, upstream's DTB has the same order and boots, timings are not reproducible (70 s vs 48 s), and the filed `usbone-run-6` screen file is byte-identical to the run-1 photo (mtime 16:08:51). "The discriminator proved ABL does not require AVB" — **UNVERIFIED**: the token could not be observed, the check ran on the wrong boot session, and that run's `fastboot boot` never downloaded. "Stock boot sanity proves `fastboot boot` works" — it proves the command was accepted, not that the supplied content executed (the stock dump is identical to the flashed slot). Claim updated in [manifests/sources.lock](../manifests/sources.lock).
- Outcome: **no mainline kernel execution is demonstrated.** Leading diagnosis (INFERRED, high confidence): the intact stock DTBO is the gate — the ABL applies overlay entry 1 to the boot image's DT and the mainline DT cannot accept it; this matches the upstream "only after `dtbo` is erased" requirement and explains why the upstream-correct v0 packaging also failed here. One unproven link: whether the `fastboot boot` RAM path applies the overlay at all.
- Next step (needs owner authorization; **not executed**): the two no-write RAM boots defined in [phase2-next-decision.md](phase2-next-decision.md) — control (stock repack + `androidboot.diagtest=1`) to prove execution, and variant (same + one `__symbols__` label renamed in FDT #4) to prove overlay gating. No new speculative image variants; no hardware run without new instrumentation (property-visible token, screen photo series, USB-bus inventory (no VID filter), recorded recovery).

## 2026-11-20 — Phase 2 offline preparation: Control A built and verified, Variant B validated, runbook ready

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, Android 15 / SDK 35, build `6837089661`, slot `_b`. Phase 2. Changed variable: **host-side only** — the device was only read (`getprop`, uname); no boot, no write, no reboot. The hardware loop remains stopped.
- Inputs/digests: **Control A** `artifacts/pmos/2026-11-20-diag/control-a-diagtest.img`, 78 893 056 B, sha256 `4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5`; stock pre-AVB content sha256 `921435c42cad3deed56355bc4aba51dbb586de866803a7c2e9e01793c46c038c`; the **only** change vs stock is one 23-byte cmdline run at offset 329 (` androidboot.diagtest=1`). Kernel/ramdisk/DTB container are byte-identical to `boot_b` (`5df9970d…`/`e84e9c95…`/`f3afd969…`), header v2 `os_version 15.0.0 (2025-04)`, load addresses unchanged, no AVB footer (cannot sign). Variant-B validation artifact: DTB container 10 134 168 B sha256 `5b75d22f5413656cf07cc59e756e5ef101fa547fc85c174b63c2b5fdc83abf4e`, exactly **1 byte** different from stock (`__symbols__` label `CPU0`→`CPUQ` in FDT #4).
- Commands (host): `tools/mk_android_bootimg_v2.py --self-test` → **reproduces the stock image byte-for-byte (0 diff runs)**; build + `tools/verify_control_a.py` → **24/24 checks PASS**; `tools/fdt_overlay_sim.py` + `tools/validate_variant_b.py` → PASS; `tools/overlay_compat.py` re-run with corrected libfdt semantics. Device reads: `getprop ro.build.version.*`, all `ro.boot.*`, `uname -r`, `/proc/bootconfig`.
- Observations (OBSERVED): Android 15 init source (`android15-release`, `system/core/init/property_service.cpp`) maps **every** `androidboot.*` cmdline key to `ro.boot.*` with no allow-list (`ProcessKernelCmdline` → `ImportKernelCmdline` → `InitPropertySet("ro.boot."+suffix)`). The mechanism already works on this build: `androidboot.hardware=qcom`, `androidboot.memcg=1`, `androidboot.vbmeta.avb_version=1.0` are in the *stock boot image cmdline* and are visible as `ro.boot.hardware/memcg/vbmeta.avb_version`; kernel is `4.14.356` and `/proc/bootconfig` does not exist (no override path); `ro.boot.diagtest` is absent today. Overlay mechanism (corrected): base `/__symbols__` maps 1 626 labels to **paths** (all paths resolve, all target nodes carry phandles); DTBO entry 1 has 237 labels / **714** `"<path>:<prop>:<offset>"` fixup entries, all resolvable in the overlay. libfdt-algorithm simulation: overlay applies to the **original** FDT #4 successfully (237/237 labels, 714/714 entries, 132/132 fragments, tree 3 420→4 218 nodes) and fails against the **modified** FDT #4 at `overlay_fixup_phandles` with `FDT_ERR_NOTFOUND` (`label 'CPU0': base /__symbols__ has no such symbol`; 236/237 resolvable). Rename safety verified: single property reference (`/__symbols__`), no inline node name, container structurally valid and totalsizes/offsets unchanged.
- Outcome: **Control A is ready and verified; nothing was booted.** No partition writes. Scripts and recovery procedure prepared: `tools/phase2/preflight.ps1`, `tools/phase2/observe.ps1`, `tools/phase2/collect-android.ps1`, [phase2-control-a-runbook.md](phase2-control-a-runbook.md). Interpretation rules fixed: `ro.boot.diagtest=1` + `sys.boot_completed=1` = **OBSERVED** cmdline execution; property absent = **INCONCLUSIVE** (not "RAM boot unsupported"); transport error = invalid run; Variant B failure = **strong supporting evidence**, not proof of an exclusive root cause.
- Next step: a **single** owner-authorized `fastboot boot` of Control A (hash `4b7c2b53…`), observed with the photo series + property check. Variant B stays offline-only. The DTBO write decision is documented in advance but **not requested**, and its recovery is **not guaranteed and not a single command** ([phase2-next-decision.md](phase2-next-decision.md) §4).

## 2026-11-20 — Phase 2 Control A executed once: supplied-image cmdline execution OBSERVED (RAM boot control validated)

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, Android 15, build `6837089661`, slot `_b`. Phase 2. Changed variable: **only** the supplied image's cmdline token (`androidboot.diagtest=1`); single authorized boot, no writes, no retry, Variant B not executed.
- Commands (exactly): `adb reboot bootloader`; read-only `fastboot getvar current-slot|battery-voltage|unlocked|secure`; **one** `fastboot boot control-a-diagtest.img` (sha256 `4b7c2b53…`, verified immediately before); observation + property capture. A first launcher invocation at 17:52:23 aborted **before any boot** on a PowerShell `ErrorActionPreference=Stop`/native-stderr bug; Android was restored with `fastboot reboot` and the run was repeated once cleanly. No anchor was written by the aborted attempt; evidence preserved in `artifacts/phase2/control-a-run-prepfailure-175302/`.
- Evidence (OBSERVED, anchored to the fastboot response): `Booting OKAY` at **17:54:12.298**; garbled serial t+0.2 s; fastboot interface gone **t+7.1 s**; Android USB `22D9:2769` back at **t+16.8 s**; fresh session `btime` **17:54:16** (previous session was 16:52:18); **`ro.boot.diagtest = 1`**; `sys.boot_completed=1`; build `6837089661`; slot `_b`; `ro.boot.dtb_idx=4`; `ro.boot.dtbo_idx=1`; `ro.boot.hardware=qcom`; `verifiedbootstate=orange`. No recovery needed. Raw: `artifacts/phase2/control-a-run/` (anchor, timeline, PnP diffs, summary, `android-after.txt`), result doc [phase2-control-a-result.md](phase2-control-a-result.md).
- Conclusions: **the RAM-boot control is validated** — the ABL executes an unsigned repacked image supplied via `fastboot boot`, its cmdline reaches Android, and the ABL runs its normal device-tree/overlay step on it. This closes two previously unverified points: `fastboot boot` does execute supplied images, and **AVB is not enforced on that path**. It says nothing about mainline kernels.
- Not done / not authorised: Variant B (offline-validated only, not built, not booted); no DTBO write; no further Control A runs. Screen photos were not captured by the agent (no camera control); the decisive evidence is the property + fresh-session `btime`, which do not depend on the screen.
- Tool correction after the run: `tools/phase2/observe.ps1` now captures Android properties on **every** transition into ADB `device` state (it previously captured only the first, pre-boot session); the post-run `collect-android.ps1` and a direct `getprop` produced the decisive capture.
- Next step: **none at hardware level without a new explicit owner decision.** Remaining open question is Variant B (does an inapplicable DTBO overlay abort the RAM boot?); the DTBO-write decision and its non-guaranteed, multi-step recovery remain documented but not requested ([phase2-next-decision.md](phase2-next-decision.md)).

## 2026-11-20 — Phase 2 Variant B built and verified offline (one byte vs Control A); observer made session-aware

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, Android 15, build `6837089661`, slot `_b`. Phase 2. Changed variable: **host-side only** — the device was read (`getprop`, `/proc/stat`, `/proc/uptime`); no boot, no reboot, no write. Hardware execution of Variant B is **not** authorized.
- Inputs/digests: **Variant B** `artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img`, 78 893 056 B, sha256 **`4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34`**; built from Control A `4b7c2b53…` by changing **exactly one byte** — FDT #4 `/__symbols__` label `CPU0`→`CPUQ` at image offset 71 267 366 (`0x30`→`0x51`). Kernel/ramdisk/boot header/cmdline/load addresses byte-identical to Control A; diff vs Control A = 1 run of 1 byte; diff vs stock pre-AVB = 2 runs (cmdline 23 B at offset 329 + this byte); no AVB footer.
- Commands (host): `tools/build_variant_b.py` — **12/12 checks PASS**, refuses to write unless the only difference from Control A is that byte; `tools/verify_variant_b_image.py` — **19/19 checks PASS**; `tools/observe.ps1 -SelfTest` — **7/7 PASS**; `run-variant-b-boot.ps1 -PreflightOnly` — PASS (no reboot, no boot); observer dry runs; collector and recovery dry runs.
- Observations (OBSERVED, offline): stock DTBO entry 1 applies to **Control A's** FDT #4 with 237/237 labels, 714/714 fixup entries, 132/132 fragments (3 420→4 218 nodes), and fails on **Variant B's** FDT #4 at `overlay_fixup_phandles` with **`FDT_ERR_NOTFOUND` (code 1)**, `label 'CPU0': base /__symbols__ has no such symbol` (236/237 resolvable). Current Android session is the Control A one (`ro.boot.diagtest=1`, `btime 1795179256` = 17:54:16); the observer records pre/post session `btime` and refuses to attribute the pre-existing token to a new image (simulated mid-run anchor → `NO_NEW_SESSION_CONTROL_A_STILL_RUNNING`).
- Outcome: **Variant B is ready and fully verified offline; nothing was executed.** No partition write. Runbook with expected outcomes B1–B6, recovery and stop conditions: [phase2-variant-b-runbook.md](phase2-variant-b-runbook.md); evidence `docs/evidence/2026-11-20-phase2-variant-b/`.
- Next step: **separate explicit owner authorization** for one `fastboot boot` of `4aa91cd6…`. A B failure = strong supporting evidence for the overlay gate (not proof of an exclusive cause); B reaching a fresh Android session with the token would refute the RAM-path overlay gate. No Variant C, no DTBO write, no retry.

## 2026-11-20 — Variant B `id` field investigated: vendor/stale digest, no corrected image, experiment remains valid with a documented caveat

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, Android 15, build `6837089661`, slot `_b`. Phase 2. Changed variable: **host-side only** — read-only local-file analysis; no boot, no reboot, no write.
- Inputs: stock `boot_b.img`/`boot_a.img` dumps, Control A `4b7c2b53…`, Variant B `4aa91cd6…`, LineageOS 24.0 `boot.img` (AOSP-built control).
- Commands (host): `tools/check_bootimg_id.py` (AOSP v2 formula), `tools/probe_bootimg_id.py` (~100 candidate constructions), `tools/verify_variant_b_image.py` (now 23 checks), `tools/phase2/run-variant-b-boot.ps1 -PreflightOnly`.
- Observations (OBSERVED, offline): the AOSP v2 formula — `SHA1(kernel‖LE32(kernel)‖ramdisk‖LE32(ramdisk)‖second‖LE32(second)‖LE32(0)‖dtb‖LE32(dtb))` — was **validated** on the LineageOS/AOSP-built image (stored id `0868fe23…` == computed). The stock OnePlus image does **not** follow it: stored `d8beceae87bfb28d4a1b704937740ffb41403c65` vs computed `a658d0aacb38baf5ad1220a1433cc1de33f566da`; Control A keeps the same stored id (sections unchanged); Variant B keeps it too, with computed `5c98c5b58f40d600ad3b3a5aa2b33e01f792f894`. `boot_a` has a different stored id (`a46f1f59…`) matching its different content, so the vendor field is content-derived at build time — but **none** of the probed constructions (padded payloads, LE/BE sizes, all section permutations, per-section digests, header/whole-image variants with id zeroed, inner `UNCOMPRESSED_IMG` kernel, other partitions) reproduces it. Conclusion: vendor/stale digest over build-time inputs not present in the stored image.
- Consequence: the ABL cannot be enforcing the AOSP `id` (stock itself is non-AOSP-consistent and boots; Control A booted with the same value). Recomputation was **not** applied — a corrected AOSP value would be a blind change with no evidence behind it and would differ from the value the ABL already accepted. Variant B remains byte-exact `4aa91cd6…` with **exactly one byte** different from Control A. Investigation: [phase2-variant-b-id-investigation.md](phase2-variant-b-id-investigation.md); evidence `docs/evidence/2026-11-20-phase2-variant-b/` (`bootimg-id.json`, `bootimg-id-aosp-controls.json`, `bootimg-id-probe.txt`).
- Verification updates: image verifier now asserts the `id` identity explicitly — **23/23 checks PASS**; the Variant B launcher preflight checks the stored `id` (`d8beceae…`) in addition to the whole-image SHA-256; dry run `-PreflightOnly` PASS with no reboot/boot.
- Outcome: **no corrected image; the experiment remains valid as designed**, with an explicit caveat now recorded in the matrix and runbook: a Variant B failure is supporting evidence for the DTBO hypothesis, **not** proof excluding other ABL checks (including a vendor digest check of unknown semantics).
- Next step: **separate explicit owner authorization** for one `fastboot boot` of `4aa91cd6…` (unchanged hash). No hardware action was taken in this investigation.

## 2026-11-20 — Phase 2 Variant B executed once: B3 INCONCLUSIVE; owner-performed manual recovery; screen evidence does not identify an ABL abort

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, Android 15, build `6837089661`, slot `_b`. Phase 2. Changed variable: **only** the one-byte DTB label (`CPU0`→`CPUQ` in FDT #4 `/__symbols__`) of the pre-built Variant B image; single authorized boot; no flash/erase/slot change/DTBO modification; no retry.
- Commands: `adb reboot bootloader`; read-only `fastboot getvar current-slot|battery-voltage|unlocked|secure`; **one** `fastboot boot variant-b-cpuq.img` (SHA-256 `4aa91cd6…` and stored `id` verified immediately before); no recovery command was needed.
- Evidence (OBSERVED, anchored to the fastboot response): `Booting OKAY` at **18:53:53.261**; fastboot interface `USB\VID_18D1&PID_D00D` removed at **t+31.5 s** and **never returned**; phone absent from USB ≈2.5 min; re-enumerated as `USB\VID_22D9&PID_2768` (MTP) then ADB online. **Owner photos (corrected)**: (1) OnePlus Fastboot Mode screen with the small "… key to shutdown" text upper-left; (2) black screen with the **same** text upper-left — the prompt is present in **both** states, so it is not a distinct abort marker and does not show that the kernel never ran. **Manual recovery (OWNER-REPORTED)**: after the phone became unavailable over USB the owner **pressed Shutdown**, then **powered the phone on**; the later stock-Android boot is a manual-recovery outcome, not an autonomous ABL fallback. Fresh Android session: `btime` **1795183076 = 18:57:56**, `sys.boot_completed=1`, build/slot unchanged, **`ro.boot.diagtest` empty** (pre-boot Control A session had token `1`, `btime` 17:54:16), `bootreason=bootloader`, `verifiedbootstate=orange`, `dtb_idx=4`, `dtbo_idx=1`, battery 100 %, no fastboot device. Raw: `artifacts/phase2/variant-b-run/` (anchor, timeline, PnP diffs, session identity, recovery watch, post-recovery verification, `photos/PHOTO-MANIFEST.md`, `result.json`); result doc [phase2-variant-b-result.md](phase2-variant-b-result.md).
- Classification (predefined B1–B6): **B3 — INCONCLUSIVE** — B1 no (fastboot only 33.5 s), B2 no (fastboot never returned), B4 no (no token), B6 no (`Booting OKAY` printed); B5 is **not claimed as an ABL fallback** because the later Android session was reached by the owner's manual shutdown + power-on. The only surviving image-execution fact is that the supplied image did not reach Android in the observed session (`ro.boot.diagtest` empty). Timeline consistency: the `22D9:2768` enumeration (~18:56:53, estimated) precedes the final kernel `btime` (18:57:56) by ≈63 s, which a single continuous boot cannot explain; it is consistent with a transient pre-shutdown state plus the manual cycle, but the exact nature of that enumeration, the owner action times and a possible host-log estimate error leave it **unproven**. Weak support for the DTBO hypothesis only: the single label byte changed behaviour relative to the booted Control A, but the mechanism (overlay application vs another ABL check) is not identified, and "kernel never executed" / "ABL abort" are withdrawn.
- Recovery: **manual, owner-performed** (Shutdown, then power-on); no host-side recovery command was issued; verified after recovery: build `6837089661`, slot `_b`, `boot_completed=1`, fresh `btime` 18:57:56, no writes.
- Next step: **hardware experimentation stopped.** No destructive operations (no DTBO erase/flash, no vbmeta change, no slot change). If hardware work resumes, it needs a new explicit owner authorization and new instrumentation (timestamped photographic capture, ≥5-minute window); the destructive DTBO test requires a dedicated risk/rollback review. No Variant C.

## 2026-11-20 — Upstream installation track: parity, upstream-exact images, read-only preflight, GATE REACHED (no writes)

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`; Android 15 / LineageOS 22.2 `6837089661` on slot `_b`, unlocked (`orange`). Owner decision: install native postmarketOS with the **original upstream method** ([regueiroangel/oneplus7-postmarketos@ca85c2a0](https://github.com/regueiroangel/oneplus7-postmarketos/tree/ca85c2a02549be25db542186e1cb4ee3bd7a12d7)) instead of further RAM-only DTB experiments. Task phases 1–4 (parity, preparation, partition safety, command plan) were executed; **phase 5 (destructive installation) was not authorized and was not started**.
- Changed variable: none on the device. Host-side build work in the existing `pmos-build:2026-11-20` Docker volume; device contact limited to one **read-only** fastboot `getvar` session (and its two reboots) — no `flash`, `erase`, `set_active`, `oem`, `format`, no unlock/relock, no slot change.
- Upstream parity (OBSERVED, all byte-level): `/root/port` HEAD == pin `ca85c2a0…`, worktree clean; patch `0004` git blob `0bc029f2…` / sha256 `581b0ec0…` and patch `0006` blob `3ec279d4…` / sha256 `cea483b2…` equal the GitHub blobs; `patches/device-oneplus-guacamoleb/{APKBUILD,deviceinfo}` blobs `902819ed…`/`b8c9505a…` byte-identical to the installed pmaports package; kernel APKBUILD source list adds 0004+0006 in order with matching sha512 (`13866bb6…`, `bf0a3c23…`); kernel apk `166c203a…` (7.0.0-r3, source tag `v7.0.0-sm8150`). Patch 0006 is **actually in the built kernel** (10/10 SMB5 markers present, 2/2 pre-patch markers absent) and the DTB caps the pack at `constant-charge-voltage-max-microvolt=4100000` / `constant-charge-current-max-microamp=1000000`. DTB in the boot image: `qcom,msm-id <0x153 0x20000>` (=339), `qcom,board-id <0 0>`, `compatible oneplus,guacamoleb`, `model "OnePlus 7"`; `append_dtb` layout kernel field = vmlinuz 16 998 183 B + DTB 98 028 B; page 4096, offsets/tags as deviceinfo; rootfs sector size 4096 in deviceinfo, GPT and both filesystems.
- **Correction of the earlier payload:** the Phase 1 `--split` images (`root.img` 322ebe41…, `-boot.img` d61029b2…, boot.img 148b90de…) belong to the `fastboot-bootpart` flow and are **not** the upstream payload. The upstream method needs the combined `<device>.img` (GPT with `pmOS_boot` + `pmOS_root`) flashed whole into `userdata`, because the initramfs finds the root with `losetup -P --sector-size 4096` inside `userdata` (`mount_subpartitions()`); a split root flashed directly would be a different, upstream-incompatible layout. Rebuilt with the **same pinned sources, cached kernel/device APKs and pmbootstrap config**: `python3 pmbootstrap.py --as-root -y install --password pmos` (non-split). Environment-only workarounds needed for the non-split flow in Docker (no devtmpfs partition nodes, binfmt_misc not mounted): a small `/sys/class/block` node watcher and `mount -t binfmt_misc`; no image content differs.
- New artifacts (OBSERVED, hashed twice — in the volume and on the Windows copy): combined image `artifacts/pmos/2026-11-20-upstream/oneplus-guacamoleb.img` 1 357 905 920 B sha256 `e15704ed482d63317d1093314a937eb2fbfe0d32ded053da26b3f971c8bea8b0` (GPT 4K sectors; p1 ext2 `pmOS_boot` UUID `2c7390a1…` 503 316 480 B at LBA 2048; p2 ext4 `pmOS_root` UUID `1068bfc7…` 845 152 256 B at LBA 124928 — exactly 2 partitions, the initramfs subpartition rule); boot image `…/boot.img` 27 566 080 B sha256 `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9`, header v0 page 4096, cmdline `… pmos_boot_uuid=2c7390a1-0a2c-45ac-a723-457f7fd3dd65 pmos_root_uuid=1068bfc7-40ba-43ec-89d3-d3be21571a70 pmos_rootfsopts=defaults`, kernel `47ae11ef…`, initramfs `6559c500…` (unchanged standard initramfs), DTB `8bcbe47d…`. `tools/phase3/verify_install_images.py` → **31/31 checks PASS** (`artifacts/pmos/2026-11-20-upstream/reports/verify-install-images.json`), including GPT/ext-superblock/UUID parsing done directly on the files with no root.
- Rootfs content (OBSERVED): `device-oneplus-guacamoleb` 1-r1 + `linux-postmarketos-qcom-sm8150` 7.0.0-r3; `deviceinfo` byte-identical to upstream; sshd enabled; `/home/pmos/.ssh/authorized_keys` = build key `…B66S gm1901-build`; `unudhcpd.usb0` enabled; 826 modules; generic ath10k firmware only (Wi-Fi NOT configured — upstream pairing firmware reserved for Phase 6).
- Backups (OBSERVED today): all six partitions re-hashed and match the Phase 0 record — `boot_a d90e1de4…`, `dtbo_a 4e03b331…`, `vbmeta_a 90973d2b…`, `boot_b 09f1d4fe…`, `dtbo_b 9ddc90cf…`, `vbmeta_b b2b06153…` (`artifacts/device/2026-11-20-slot-b/`). LineageOS 24.0 kit re-hashed: boot `4e4bfc61…`, dtbo `22d4c42a…`, vbmeta `0f814b61…`, ROM `f746438e…`.
- Read-only fastboot preflight (OBSERVED, `tools/phase3/out/preflight-20261120-194808/`): `current-slot b`, `slot-count 2`, `product msmnile`, `variant SDM UFS`, `serialno 37d5a1f7`, `unlocked yes`, `secure yes`, `battery-voltage 4326`, `battery-soc-ok yes`, `max-download-size 805 306 368`, and **explicit target names resolve**: `partition-type:boot_a raw`, `partition-size:boot_a 0x6000000`, `partition-size:dtbo_a 0x1800000`, `partition-size:vbmeta_a 0x10000`, `partition-size:boot_b`/`dtbo_b` identical, `partition-type:userdata f2fs`, `partition-size:userdata 0x38B5673000` (243 561 607 168 B), `partition-size:system 0xD9000000`, `partition-size:metadata 0x1000000`. `has-slot:dtbo`/`has-slot:vbmeta`/`is-userspace` are not implemented by this ABL (same as Phase 0) — which is why the plan uses only explicit `_a`/`_b` names. The preflight script asserts on its own log that no write verb was issued; Android returned over ADB (slot `_b`, build unchanged).
- Deliverables: [phase3-installation-plan.md](phase3-installation-plan.md) (parity, artifacts, targets, exact command plan, data loss, charging/firmware safety, expected first boot, risks, authorization request), [phase3-android-restore-plan.md](phase3-android-restore-plan.md) (two restore routes + exact backup restore), `manifests/install-manifest-2026-11-20.json`, `tools/phase3/verify_install_images.py`, `tools/phase3/fastboot-preflight-readonly.ps1`.
- Outcome: **Phase 1–4 complete, gate reached.** Upstream parity PASS; images built and verified; targets and slot handling verified read-only; backups verified; recovery documented; no blocking technical issue. **No destructive command was executed**; the installation stage requires an explicit owner authorization naming `erase dtbo_a`, `flash boot_a boot.img` (`220cb07f…`), `flash userdata oneplus-guacamoleb.img` (`e15704ed…`) and `set_active a`.
- Next step (only after explicit owner authorization): execute the audited sequence of `phase3-installation-plan.md` §4 with the transport rules of §4.4, then Phase 5 first boot (SSH on 172.16.42.1, dmesg, UFS/root mount, charger limits) — no firmware/Wi-Fi work before a stable Linux boot.

## 2026-11-20 — Bounded pre-installation verification: all mandatory boot/recovery checks PASS (no writes, no rebuild)

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, Android 15 / LineageOS 22.2 on slot `_b`, unlocked. Second bounded pass requested before the destructive stage: early rootfs mounting, fastboot sparse transport, Windows NCM + recovery path, storage size. **No flash, erase, format, slot change, recovery test or boot test was executed; nothing was rebuilt; image hashes unchanged.**
- 1. Early rootfs mounting — **PASS** (all sub-checks). Inspected the *built artifacts*, not package sources: the embedded `CONFIG_IKCONFIG` config extracted from the kernel `Image` inside `boot.img` (`artifacts/pmos/2026-11-20-upstream/reports/kernel-config-embedded.txt`, 252 775 B) and the final initramfs `6559c500…` from the same boot image. `CONFIG_BLK_DEV_LOOP=y` (+`LOOP_MIN_COUNT=8`) → loop builtin, module case n/a, no `loop.ko` needed (initramfs ships only `evdev`/`uinput`/`xfs`, consistent). Loop-load fix present in final `init_functions.sh`: `modprobe loop 2>/dev/null || true` before `losetup`, with `kmod` present. `CONFIG_EFI_PARTITION=y` (GPT scan builtin), `CONFIG_SCSI_UFS_QCOM=y`/`UFSHCD=y`/`UFSHCD_PLATFORM=y` (UFS builtin), `CONFIG_EXT4_FS=y` + `EXT4_USE_FOR_EXT2=y` (ext2 boot partition), all available at the initramfs stage. Final initramfs `losetup` is **util-linux 2.42.4** with `-b/--sector-size`, `-P/--partscan`, `--direct-io`; `mount_subpartitions()` builds exactly `--show -Pf --direct-io=on --sector-size 4096` from the initramfs `deviceinfo`; boot cmdline UUIDs equal the image ext superblock UUIDs. Offline simulation with the exact args on a copy of the image placed in a simulated 243 561 607 168 B userdata: kernel created `p1` 503 316 480 B and `p2` 845 152 256 B. Residual UNVERIFIED (non-blocking): runtime UFS 4K logical sector size is not readable from the unprivileged Android shell (SELinux denies `/sys/block/*/queue/*`); it is UPSTREAM-defined and confirmed at first boot by dmesg; wrong value has a loud failure signature (`ERROR: failed to mount subpartitions!`), not a silent one.
- 2. Fastboot transport — **PASS**. Installed client `37.0.0-14910828`; its binary contains the AOSP fastboot resparse implementation (`Failed to resparse data for partition`, `sparse limit`, `Could not compute length of sparse image for`, `Failed to compute resparse boundaries`) and the dynamic chunk message `Sending sparse '%s' %zu/%zu (%u KB)`. Image 1 357 905 920 B > `max-download-size` 805 306 368 B → at least 2 chunks; **N is runtime-computed and must not be hardcoded**. Policy corrected in the plan: on any transport failure **STOP and reassess; no automatic retry of an incomplete destructive write**.
- 3. Recovery/USB — **PASS** (driver/procedure verified; actual enumeration/recovery UNTESTED). Host is Windows 11 Pro 10.0.26300 (26H2) with inbox CDC-NCM drivers `usbncm.inf`/`usbncmum.inf` matching `USB\Class_02&SubClass_0d&Prot_00` (description "UsbNcm Host Device", class Net) and RNDIS fallback `netrndis.inf`; adapter identification documented (`Get-NetAdapter`/`Get-PnpDevice`/`ipconfig`, host expected 172.16.42.2 by DHCP from the initramfs; phone 172.16.42.1). Linux-host alternative prepared (Linux PC/live USB primary; WSL2+usbipd-win secondary, `usbipd` not installed → UNTESTED; Docker cannot attach USB). LineageOS A/B recovery checked against the saved official wiki page: recovery **is** `boot.img`, official path `fastboot flash boot boot.img` then boot-menu Recovery, then **Factory Reset → Format data/factory reset**, then Apply update → `adb sideload`; appropriate for this A/B device. Tested/untested split recorded: `fastboot boot` executes images (OBSERVED) but RAM-booting this recovery image, fastboot flash+menu recovery, format and sideload are all UNTESTED; no recovery test was run.
- 4. Storage size — **PASS (automatic expansion)**. The initramfs runs its 2nd stage in the same image and calls `mount_subpartitions` → `resize_root_partition` → `resize_root_filesystem`; `resize_root_partition()` has an explicit subpartition branch (`SUBPARTITION_LOOP`) that runs `parted -f -s <loop> resizepart 2 100%` (parted 3.8 + libparted present) and `resize_root_filesystem()` runs `resize2fs` (present). Offline proof on copies: partition 2 grew 845 152 256 → **243 049 881 600 B**, and an 8 GiB end-to-end simulation grew ext4 from 806 MiB to 1 972 219 × 4 KiB blocks. `partprobe` is absent but the kernel partition size was already updated by parted. First boot can take longer; verify after boot with `df -h /`, `cat /proc/partitions`, `dmesg | grep -iE "subpartition|Resize root"` (initramfs logs to kmsg via `logger`).
- Evidence: new doc [phase3-boot-path-verification.md](phase3-boot-path-verification.md); kernel config dump `artifacts/pmos/2026-11-20-upstream/reports/kernel-config-embedded.txt`; plan updated ([phase3-installation-plan.md](phase3-installation-plan.md) transport policy, first-boot expectations, risk table); restore plan updated ([phase3-android-restore-plan.md](phase3-android-restore-plan.md) recovery entry paths, tested/untested table); manifest updated (`manifests/install-manifest-2026-11-20.json` `pre_install_verification_2026_11_20`).
- Outcome: readiness for the previously documented exact upstream installation commands **confirmed**; no rebuild required; hashes unchanged (`oneplus-guacamoleb.img e15704ed…`, `boot.img 220cb07f…`). **Still stopped at the authorization gate — no destructive operation authorized or performed.**

## 2026-11-20 — Installation run 1 (owner said "start"): dtbo_a erased, boot_a and userdata flashed; slot activation blocked by degraded ABL session

- Board/OS: GM1901 `guacamoleb`, serial `37d5a1f7`, unlocked. Phase 3 destructive stage. Owner instruction "start" at 22:00. Evidence: `artifacts/phase3-install-run/20261120-220141/` (`RUN-STATUS.txt`, per-step transcripts, AOSP fastboot source snapshot, own sparse encoder output).
- Preflight (OBSERVED): adb → bootloader; fastboot session confirmed slot `b`, `unlocked yes`, `secure yes`, battery 4326 mV, partitions `boot_a 0x6000000`, `dtbo_a 0x1800000`, `userdata 0x38B5673000`; artefact hashes re-verified (`oneplus-guacamoleb.img e15704ed…`, `boot.img 220cb07f…`).
- Executed: `fastboot erase dtbo_a` → **OKAY** 22:02:12. `fastboot flash boot_a boot.img` → **OKAY** 22:02:19. `fastboot flash userdata oneplus-guacamoleb.img` → **FAILED immediately** 22:02:28/29: client resparsed the 1 357 905 920 B raw image into a **single ~619 MB sparse chunk** and the ABL rejected the download (`FAILED (remote: 'unknown command')`); no userdata write occurred and Android still booted from slot `b` with `/data` intact (219G, 2.6G used). Per policy the failure was **not** retried blindly.
- Diagnosis (OBSERVED): (a) the string `Invalid sparse file format at header magic` is the client's benign sparse-import warning, not the failure; (b) a self-made sparse encoder (`tools/phase3/sparse_encode.py`) reproduced the same ~619 MB representation; (c) a sparse flash of the inactive `boot_a` succeeded, proving the sparse format is supported; (d) AOSP source (`fastboot/fastboot.cpp` `load_sparse_files`/`get_sparse_limit`, `fastboot_driver.cpp` `Download(sparse_file*)`) confirmed the client chunks only by `max-download-size`/`-S`; conclusion: this ABL rejects a download of that size even though it advertises `max-download-size` 805 306 368 B.
- Fix and retry (deliberate, not automatic): `fastboot -S 128M flash userdata oneplus-guacamoleb.img` at 22:13:31 → **SUCCESS**: `Sending sparse 'userdata' 1/5 … 5/5 OKAY`, `Writing 'userdata' OKAY`, total 54.3 s. `-S 128M` is now mandatory in the plan.
- Second finding (OBSERVED): after the multi-chunk sparse write the **ABL fastboot state degraded** — `getvar partition-size:dtbo_a` → `unknown command`, `getvar battery-voltage` → `GetVar Variable Not found`, and `fastboot set_active a` → `fastboot: error: Device does not support slots` (client-side pre-check could not read slot variables). `fastboot reboot` was sent. The plan now requires `fastboot reboot-bootloader` (fresh session) before `set_active`.
- Current state (OBSERVED 22:18, stable): `dtbo_a` erased; `boot_a` = pmOS boot image `220cb07f…`; `userdata` = pmOS combined image `e15704ed…` (5/5 OKAY, no read-back capability); `boot_b`/`dtbo_b`/`vbmeta_b` untouched; **active slot still `b`**. Phone enumerates only as `USB\VID_18D1&PID_D001` "Android Composite ADB Interface", `adb` **unauthorized**, no fastboot device, no USB NIC, `172.16.42.1` unreachable. Android cannot boot (userdata replaced); pmOS cannot boot (slot A not active) → phone is in a recoverable interim state, not bricked.
- Blocking action (physical, owner): either select **Reboot to bootloader** in the on-screen recovery/menu (Volume keys + Power) or hold Power 10–20 s then **Vol Up + Vol Down + Power** to reach Fastboot Mode. Then: `fastboot reboot-bootloader`, verify `getvar current-slot` = b and `slot-count` = 2, `fastboot set_active a`, verify `a`, `fastboot reboot`, observe first pmOS boot. If set_active fails on a clean session: stop and report, do not improvise.
- Rollback/fallbacks documented but NOT executed: exact Android restore ([phase3-android-restore-plan.md](phase3-android-restore-plan.md)); slot-B pmOS fallback (flash pmOS boot to `boot_b`, erase `dtbo_b`, both backed up) exists but deviates from upstream and needs a separate owner decision. No modem/persist partition was written; bootloader not relocked.
- Documents updated: [phase3-install-run-1.md](phase3-install-run-1.md) (full run log/state), installation plan §4.3/§4.4/§4.5 (mandatory `-S 128M`, ABL-state rule, set_active failure mode), `manifests/install-manifest-2026-11-20.json` (gate state + completed/pending writes).
- Next step: obtain a fresh fastboot session and complete `set_active a`; no further writes are planned before that.

## 2026-11-20 22:40–22:45 — Slot A activated; first pmOS boot observed (kernel + initramfs); host USB-NCM blocked by an old Android driver

- Follow-up after the owner entered Lineage recovery and enabled adb: `adb devices` = `37d5a1f7 recovery` (authorized). `adb reboot bootloader` → clean fastboot session: `current-slot b`, `slot-count 2`, `battery-voltage 4298`, `battery-soc-ok yes`, `unlocked yes`, `secure yes`.
- **`fastboot set_active a` → `Setting current slot to 'a'  OKAY`; `getvar current-slot` → `a`; `fastboot reboot`.** Active slot is now **A**.
- First boot (OBSERVED via owner photos, saved to `artifacts/phase3-install-run/20261120-220141/owner-photos/`): Linux kernel log on the internal display — arm64 8 CPUs, `simple-framebuffer 9c000000` registered (fb0 1080×2340, screen works), SPMI, SMMU/IOMMU, **`loop: module loaded`**, UFS/I2C/SPI, and at ~0.51 s: `qcom-smbx-charger ... charger@1000: Generation SMB5` + **`charge limits: float=4100000 uV fast=1000000 uA input=1000000 uA`** — patch 0006 verified **at runtime**, 4.10 V / 1 A as designed.
- Host-side USB: the pmOS gadget enumerated as `USB\VID_18D1&PID_D001\POSTMARKETOS` → this proves the pmOS initramfs is running (`setup_usb_network`, serial "postmarketOS"). **Windows bound it to the old Google Android driver** `oem120.inf` (`android_winusb.inf`, exact HW-ID match `USB\VID_18D1&PID_D001`, rank 00FF0001) instead of the inbox NCM driver — so no "UsbNcm Host Device" adapter appears, no usb0, `172.16.42.1` unreachable, SSH not reachable. This is a host driver-ranking issue, not a pmOS fault (the gadget's class-00 descriptors are only reachable once Windows binds `usb.inf`/USB Composite Device and creates the interface child that `usbncm.inf` matches).
- Fix attempt (needs admin): reassign the driver for the current device instance to **USB Composite Device** (Device Manager → Update driver → pick from list), which should create the NCM function child → "UsbNcm Host Device" → DHCP 172.16.42.2 → SSH. `pnputil /remove-device` is blocked (shell not elevated, access denied). Reversible; the Android driver package is retained for future fastboot/adb.
- State: no further partition writes; slot A active with pmOS; Android slot B partitions untouched. First-boot rootfs auto-resize and switch_root (console login prompt) are expected but not yet confirmed from the host — the phone screen can confirm; SSH confirmation awaits the NCM driver fix.

## 2026-11-20 22:40–23:20 — First pmOS boot on slot A: kernel + initramfs run, but UFS storage never enumerates (rootfs cannot mount)

- Owner entered Lineage recovery, authorized adb; `adb reboot bootloader` gave a clean fastboot session (`current-slot b`, `slot-count 2`, battery 4298 mV). `fastboot set_active a` → **OKAY**, `getvar current-slot` → `a`, `fastboot reboot`. **Active slot is now A** (no further partition writes).
- First boot: Linux 7.0.0-sm8150 starts; owner photos show arm64 kernel log with `simple-framebuffer` (1080×2340), SPMI/SMMU, `loop: module loaded`, and **`qcom-smbx-charger ... Generation SMB5` + `charge limits: float=4100000 uV fast=1000000 uA input=1000000 uA`** (patch 0006 working at runtime). Photos saved in `artifacts/phase3-install-run/20261120-220141/owner-photos/`.
- **Boot does not reach the rootfs.** Initramfs stage 2 log (`/pmOS_init.log`, dumped by the fail path into the `PMOS_LOGS` FAT32 USB disk): `Trying to mount subpartitions for 10 seconds... ERROR: failed to mount subpartitions!` → it then created the 32 MB logs disk, exposed it over USB mass storage and entered the telnet debug shell (`telnet 172.16.42.1:23`, "postmarketOS debug shell", banner: initrd 3.12.7-r0).
- Evidence from that shell (read-only): `/proc/partitions` contains **only ram0-15 and loop0** — no `sda`, no UFS block device. `/sys/bus/platform/devices/` has `1d84000.ufshc`, PHY `1d87000.phy` and `1d84000.ufshc/driver -> ufshcd-qcom`, `host0` running, but `/sys/bus/scsi/devices/` has only `host0`. dmesg (rotated ring, 25.97 s onward) is dominated by `ufshcd_check_errors: saved_err 0x4 saved_uic_err 0x44` (IS bits: UIC_ERROR | UIC_HIBERNATE_ENTER), `pa_err[...] = 0x80000010` (PHY-adapter-layer generic error), `dl_err[...] = 0x80008000` (data-link-layer error 0x8000), task-management timeouts, then `scsi 0:0:0:49488: Device offlined - not ready after error recovery` and `ufshcd_async_scan failed: -19`. Host state reports `ufs_version=0x300`, `quirks=0x400000`, `dev. quirks=0x310c4`; no record of `link_startup_fail`, `dme_err`, `fatal_err`, `nl_err`, `tl_err`. So the UniPro link comes up, but device init/data transfers fail with link/data errors; the UFS device is offlined and never becomes a block device.
- Root cause NOT yet established. The device tree (runtime `fdt.dtb` dumped by the fail path) matches the upstream/mainline OnePlus common DTS and the pmaports package (`ufs_mem_hc`/`ufs_mem_phy` status okay, PHY `qcom,sm8150-qmp-ufs-phy`, `qcom,ice` phandle, supplies vreg_l10a_2p5/vreg_l9a_1p2/vreg_s4a_1p8, `lanes-per-direction = <2>`, `freq-table-hz` 37.5/300 MHz). pmaports kernel config has `CONFIG_SCSI_UFS_QCOM=y`, `CONFIG_PHY_QCOM_QMP_UFS=y`; the only pmaports UFS patch (`0001-enable-ufs.patch`) targets xiaomi-cepheus, not OnePlus.
- **My diagnostic mistake**: reading `.../1d84000.ufshc/device_descriptor/*` and `flags/device_init` after the device was offlined oopsed the kernel (`NULL pointer deref in __pm_runtime_resume`, call trace `ufs_sysfs_read_desc_param` ← `bkops_termination_latency_show`, task `cat`, PID 6447, `[1168.14]`). Two `cat` processes then stayed stuck in D state and an unbind attempt (`echo 1d84000.ufshc > /sys/bus/platform/drivers/ufshcd-qcom/unbind`) hung: the driver-dir entry disappeared (remove started) but the unbind thread never finished, so the UFS host cannot be re-probed in this boot. **Lesson: never read ufshcd descriptor sysfs on this kernel after a failed init.**
- pstore is empty; no ramoops. The dmesg ring rotated because the error storm (≈1300 lines) overwrote early boot messages, so the initial UFS probe/link-startup lines are not recoverable from this boot.
- State: no partition writes since `set_active a`; slot A active with pmOS; Android slot B untouched. The phone is alive in the initramfs debug shell but UFS is unbound/stuck → this boot is a dead end and needs a power cycle.
- Next experiment (owner authorization required): **full power-off / cold power-on** (hold Power ~15-20 s, then Power on). Hypothesis: the UFS device/PHY state left by the fastboot flashing session and warm reboot prevents UniPro device init; a cold boot re-initializes it. Success criterion: `/proc/partitions` shows a UFS `sda` or pmOS reaches the login prompt / SSH on 172.16.42.1. If it fails again: patch the boot image cmdline with `log_buf_len=4M` (instrumentation only, no kernel change) and capture the full early UFS init log, preferably via `fastboot boot` if this ABL supports it (UNTESTED).

## 2026-11-20 — Phase 3 offline UFS review and matched test images

- **OBSERVED.** The old boot reached the UFS Device WLUN INQUIRY before abort, timeout and offlining. Its earliest retained fault marker is a task abort at 2.229042 s. The HCI vendor dump identifies controller revision 4.1.0 and maximum HS-G4. The post-reset boot state is reported by the handoff and its UFS remains UNVERIFIED. No device commands or writes were issued during this review.
- **UPSTREAM / INFERRED.** OnePlus 7 Pro's Linux port reports the same accumulated PA generic and DL replay flags under HS-G4 and working storage with a G3 cap. Applied the pinned driver's standard `limit-hs-gear = <3>;` mechanism to the candidate only. The compiled and runtime baseline DTBs agree on both UFS nodes. The stock rail mapping agrees while power-vote and reset details differ. [Evidence, source trace and hypothesis ranking](phase3-ufs-investigation.md)
- **OBSERVED offline.** Built `ufs-trace-control.img` and `ufs-trace-g3.img` twice with byte-identical results using `build_ufs_gear_pair.py` in the existing Docker image, network disabled, cached source volume read-only. Both carry the exact installed kernel and initramfs, a pre-mount debug shell and identical early tracing. The pair differs semantically in one DT property. Boot A, the original images and Android backups remain as recorded.
- **Next decision.** Collect bounded, current-boot evidence after the owner confirms exclusive access. Review the failure budget and hardware prerequisites before any individually approved attempt. Rootfs expansion needs separate authorization after verified UFS enumeration. [Reproducible build, hashes, capture and rollback](phase3-ufs-validation.md)

## 2026-11-20 23:57 — Hard-reset boot reproduces UFS failure; two-failure hold applied

- **OBSERVED.** Exclusive access was checked before contact. Windows NCM adapter `Ethernet 4` was up at `172.16.42.2/24`; target `172.16.42.1` answered ping and TCP 23, while TCP 22 was closed. The bounded Telnet capture identified postmarketOS, OnePlus 7 `guacamoleb`, kernel `7.0.0-sm8150`, initramfs `3.12.7-r0`, serial `37d5a1f7`, slot `_a`, project 18857, hardware revision 14, boot ID `8adf7e84-e97c-49c3-818a-f5958d14d6db` and `androidboot.startupmode=hard_reset`. No reboot, rescan, descriptor access, sysfs write or phone-side persistent write was issued.
- **OBSERVED storage result.** `/proc/partitions` again contains only ramdisks plus the `PMOS_LOGS` loop device. `host0` exists and `1d84000.ufshc` is bound to `ufshcd-qcom`, but the SCSI device class is empty and no `/dev/sd*` or `userdata` path exists. The initramfs again reports `ERROR: failed to mount subpartitions!` and exposes the debug shell.
- **OBSERVED failure comparison.** Both retained dmesg files contain 1,596 lines, 27 printed PA history entries, 27 printed DL history entries, one offlined device and one async scan `-19`. First boot versus hard-reset boot: device reset 602,469 us versus 601,579 us; task abort 2,229,042 us versus 2,226,737 us. Both record `saved_err=0x4`, `saved_uic_err=0x44`, Device power mode 1, UIC link state 1, a UFS Device WLUN INQUIRY, all-zero response UPIU, timeout and offlining. The hard-reset scan fails at 29.519 s.
- **OBSERVED DT comparison.** Runtime FDTs each have 856 nodes and 3,355 properties. Exactly one property differs: the first `androidboot.mode` in `/chosen/bootargs` is `reboot` in the original boot and `normal` in the hard-reset boot. Every UFS controller, PHY, regulator, reset, ICE and IOMMU property is identical.
- **Evidence.** Raw transcript and the copied `PMOS_LOGS` volume are under `artifacts/phase3-ufs-current-boot/8adf7e84-e97c-49c3-818a-f5958d14d6db/`. `readonly-capture.txt` SHA-256 is `0c46029932d7a61777b9aebc2711b53b79b8d2437a912d048e38ccdb307a38e9`; current `dmesg.txt` is `7026304ac9b4721753b786c47b7c9444c690ffb289e8f64a31a78c5345b34d50`; the exported archive is `b172a86c0dbd6b7e8fc74117bea91f0c0ec478b8aa41b2196822fa45b843b2f2`.
- **INFERRED review.** Warm fastboot residue is not a sufficient cause. Deterministic active-link PA/DL failure under both boot modes strengthens the HS-G4/PHY hypothesis. Rail/reset timing and DMA/IOMMU remain possible, but are weaker next experiments. Exact negotiated gear is still unobserved because both 128 KiB rings wrapped before initial power-mode negotiation.
- **Decision.** This is the second failed boot in the same unresolved UFS investigation. Hardware execution is stopped under the anti-loop rule. The next proposed experiment is one owner-approved temporary boot of `ufs-trace-g3.img` (SHA-256 `b63663367ca26d1737193e0e1e44190963085a6f30b5d8740dd08f96c4477bab`) with fresh serial, slot, battery, hash and recovery checks. It has not been executed. A matched instrumented control would improve attribution but is not automatic because it is likely to repeat the known failure. [Investigation](phase3-ufs-investigation.md) · [runbook](phase3-ufs-validation.md)

## 2026-11-21 10:05 — G3 cap boots: UFS enumerates for the first time on this GM1901

- **OBSERVED — preflight.** Artifacts re-verified before contact: candidate `ufs-trace-g3.img` 27,566,080 B, SHA-256 `b6366336…77bab`; control `bce21fc5…cb6d6`; rollback `boot.img` `220cb07f…4ffa9`; candidate DTB `042dc056…3f21`. An independent FDT parse confirmed the pair differs by exactly one property across 856 nodes: `limit-hs-gear` = `00 00 00 03` at `/soc@0/ufshc@1d84000`, with zero other value differences. Fastboot preflight passed serial `37d5a1f7`, `product msmnile`, slot `a`, `slot-count 2`, `unlocked yes`, `secure yes`, `boot_a` `raw` `0x6000000`.
- **OBSERVED — power gate.** `battery-voltage` read 4088 mV against the 4200 mV gate, so the boot was not presented. The bootloader charged only to 4096–4097 mV across 50 samples in 80 minutes; the pmOS charger patch pins `float=4100000 uV`, and with `boot_a` holding the pmOS image ABL no longer shows an off-mode charging screen (it starts Linux instead), while Android can no longer boot. 4200 mV is therefore structurally unreachable in this installation. The owner explicitly lowered the gate to **≥4050 mV for one RAM boot**, keeping every §9 stop condition and the no-write rule ([owner decisions](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/owner-authorization.md)).
- **OBSERVED — transport.** The first `fastboot boot` attempt stalled at `Sending`, because the bootloader's fastboot service had already stopped answering after ~13 minutes idle (`< waiting for 37d5a1f7>` while the USB device stayed enumerated). No kernel ran and the attempt was not consumed ([attempt record](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/stage-e-attempt1-transport-stall.md)). The second attempt was issued within one second of the bootloader appearing and succeeded.
- **OBSERVED — boot.** `10:05:15.280` command issued; `Sending 'boot.img' (26920 KB)` → `OKAY [0.668s]` → `Booting OKAY [0.079s]`, client exit 0. NCM reappeared at `172.16.42.2`, `ping 172.16.42.1` OK and TCP 23 open within ~30 s. Boot ID `dad4c2c2-c0d2-444f-926c-20e314bcd18a`, kernel `7.0.0-sm8150`, model `OnePlus 7`.
- **OBSERVED — UFS.** Runtime `limit-hs-gear` = `00 00 00 03`. The device identified itself as **SAMSUNG KLUEG8UHDB-C2D1 rev 0400** (previously UNVERIFIED). Well-known LUNs `49456`/`49476`/`49488` and six direct-access LUNs registered; `sda`…`sdf` attached, all 4096-byte logical blocks; `sda` = 61,409,280 blocks (252 GB / 234 GiB). `/dev/disk/by-partlabel/userdata -> sda19`, 243,561,607,168 B, identical to `partition-size:userdata 0x38B5673000`. `ufshcd_init` completed in 92,062 µs with `UFS_ACTIVE_PWR_MODE`, `UIC_LINK_ACTIVE_STATE`, `err 0`.
- **OBSERVED — link gear from the trace.** 5,950 lines / 1,095,472 B captured in two hash-verified chunks. Gear writes were `PA_TXGEAR`/`PA_RXGEAR` ∈ {1, 3}, `PA_TXLANE`/`PA_RXLANE` = 2, `PA_HSSERIES` = 2 (rate B), `PA_PWRMODE` = `0x11` (Fast Mode both directions). Nothing above HS-G3 was ever requested.
- **OBSERVED — no error storm.** Zero `saved_err`, `saved_uic_err`, `pa_err`, `dl_err`, `Device offlined`, `async_scan failed` and `failed to mount` in the capture; `IS: 0x0` on all 2,782 trace commands; no abort, reset or timeout strings. `/pmOS_init.log` reached `Entering debug shell` without `mount subpartitions`, and `/proc/mounts` held only initramfs pseudo-filesystems — internal storage was identified but never mounted or written.
- **INFERRED.** The HS-G4 link/PHY hypothesis is supported: the failure that reproduced identically three times did not occur with the gear capped at G3. Attribution is not exclusive because this boot also carried `pmos.debug-shell`, `log_buf_len=16M`, the trace events and different ABL boot arguments (`androidboot.mode=recovery`, `androidboot.startupmode=dc_charger`); the matched control remains unbooted by design.
- **Evidence.** [`artifacts/phase3-ufs-g3-run/20261121-001027-b6366336`](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/RESULT.md) — `g3-readonly-capture.txt` SHA-256 `30989290948763e4c8e1a9b4cbe610b4533ec3d5b830b46945fe60019b7d762b`; boot transcript, trace chunks, per-query fastboot files and a recursive `SHA256SUMS.txt`.
- **Next decision (not taken).** Gate 3 still needs both SSH paths, an approved reboot returning to a known system, and battery/thermal trends. Reaching the installed rootfs requires `pmos_continue_boot`, which creates a loop over `userdata`, may update the inner GPT, resize ext4 and mount — a write-capable experiment needing its own authorisation. The phone is left in the pre-mount debug shell as collected. [Investigation](phase3-ufs-investigation.md) · [validation](phase3-ufs-validation.md)

## 2026-11-21 10:19 — Installed rootfs mounts and boots; UFS read/write verified

- **OBSERVED — command inspected before use.** `pmos_continue_boot` turned out to be only a flag: it touches `/tmp/continue_boot` and kills `telnetd`. The work is in `/init_2nd.sh`: `mount_subpartitions` (`losetup --show -Pf --direct-io=on --sector-size 4096`) → `resize_root_partition` → `resize_root_filesystem` → `switch_root`. The write surface is the **inner** GPT and ext4 inside `userdata`; the outer Android table and every other partition stay untouched ([decision record](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/decision-continue-boot.md)).
- **OBSERVED — transition.** Issued at `10:19:00`; the telnet session dropped as designed; TCP 22 was already open at `10:19:12` while TCP 23 closed. SSH as `pmos` over the direct NCM link succeeded on `172.16.42.1:22` (host key `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`).
- **OBSERVED — rootfs.** `hostname gm1901`, `Nura edge`, kernel `7.0.0-sm8150`, boot ID unchanged (`dad4c2c2…`). `/dev/loop0p1` = `pmOS_boot` ext2, UUID `2c7390a1-0a2c-45ac-a723-457f7fd3dd65`, 480 MiB. `/dev/loop0p2` = `pmOS_root` ext4, UUID **`1068bfc7-40ba-43ec-89d3-d3be21571a70`** — exactly the expected value. `resize2fs` grew the filesystem to 59,338,350 × 4 KiB blocks (227 GiB); `/` now reports 220 G with 208.1 G free, `/boot` 449.6 M.
- **OBSERVED — GPT repair.** The kernel reported `GPT:Primary header thinks Alt. header is not at the end of the disk` (`331519 != 59463282`) and asked for GNU Parted; the initramfs `resize_root_partition` step repaired it itself, noting "an extra 59131763 blocks". No manual partitioning was performed.
- **OBSERVED — UFS I/O.** Raw read from `/dev/loop0`: 32 MiB at 305.3 MB/s. Write of 16 MiB to the ext4 root: 207.7 MB/s. Silent-write-loss check: 16 MiB written, `sync`, sha256 `b9fb382d…12a1`, `drop_caches`, re-read from media — **MATCH**. This is the failure mode the OnePlus 7 Pro reported at G4, and it does not reproduce at G3 here.
- **OBSERVED — health.** No `I/O error`, UFS/SCSI error, `EXT4-fs error` or read-only remount in `dmesg`. Thermal zones: CPU clusters 39.6–43.8 °C, PMIC `pm8150` 39.7 °C / `pm8150l` 41.2 °C, battery 24.0 °C. Battery 72 %, 4.074 V, slowly falling while running on the direct link.
- **CONSEQUENCE — the permanent boot is still the old image.** This session reached the rootfs only because the G3 DTB came from the temporary RAM boot. `boot_a` still holds the non-capped image `220cb07f…4ffa9`, so **a plain reboot returns to the failing configuration**. Gate 3's "approved reboot with return to a known system" cannot be satisfied until a production boot image carrying `limit-hs-gear = <3>` (without the debug shell and trace) is built and written to `boot_a`. That write is the next decision.
- **Evidence.** `rootfs-verification.txt`, `ufs-io-verification.txt`, `ufs-silent-write-check.txt`, `continue-boot-transcript.txt`, `inspect-continue-boot.txt` in [`artifacts/phase3-ufs-g3-run/20261121-001027-b6366336`](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/RESULT.md).

## 2026-11-21 10:26 — Production image written to `boot_a`; phone now boots Linux standalone

- **OBSERVED — production build.** Wrote `tools/phase3/build_ufs_production.py`, a variant of the pair builder that adds only `limit-hs-gear = <3>` and leaves the command line untouched. Built offline in the pinned `pmos-build:2026-11-20` container (`--network none`, `pmos-data` read-only): `ufs-production-g3.img`, 27,566,080 B, SHA-256 `f94d801f8e17f26ff062041ab4ce4246fdb2c600e5ed5f09db18ef64ae324442`; DTB `042dc056…3f21` — the same tree the successful temporary boot used. Manifest in [`artifacts/pmos/2026-11-21-production`](../artifacts/pmos/2026-11-21-production/manifest.json).
- **OBSERVED — pre-flash verification.** Independent FDT parse against the installed baseline tree: 856 nodes, 3,351 vs 3,350 properties, exactly one added property `limit-hs-gear` = `00 00 00 03`, zero other differences. Header cmdline byte-identical to the installed image and free of `pmos.debug-shell`, `log_buf_len=`, `trace_buf_size=` and `trace_event=`. Kernel payload is the installed `vmlinuz` plus a 30-byte-larger capped DTB; initramfs unchanged.
- **OBSERVED — flash.** `boot_a` = `/dev/sde11`, 100,663,296 B; its content before the write hashed to `220cb07f…4ffa9`, byte-identical to the rollback copy staged at `/home/pmos/boot_a-rollback.img`. `dd … conv=fsync` wrote 27,566,080 B at 203.4 MB/s, rc 0; read-back hash `f94d801f…4442` matched.
- **OBSERVED — first standalone boot.** Reboot at 10:26:09; USB absent 10:26:21, NCM back 10:26:25, SSH answering 10:26:30. New boot ID `a9c0383a-3239-444e-8217-cf8f4ed755f2`. ABL started normally (`androidboot.startupmode=hard_reset`, `androidboot.mode=normal`, slot `_a`) — no charger or recovery path and no temporary image involved.
- **OBSERVED — state after boot.** Runtime `limit-hs-gear` = `00 00 00 03` from `boot_a`'s own appended DTB; `/dev/loop0p2` ext4 mounted rw with 208.0 G free, `/boot` ext2 mounted; UFS identified as `SAMSUNG KLUEG8UHDB-C2D1 0400` with `sda` present; **zero** `saved_err`/`pa_err`/`dl_err`/`Device offlined`/`async_scan`/`I/O error` in `dmesg`. 8 CPUs, `MemTotal` 7,709,276 kB, load 0.00.
- **OBSERVED — thermal and power.** Over 75 s: `cpu0-thermal` 42.3 → 40.7 °C, `aoss0` 39.2 → 38.0 °C, PMIC 38.4 → 37.2 °C — stable and falling at idle. Battery 73 %, 4.102 → 4.098 V on the direct link.
- **OBSERVED — Gate 3 gap.** Network interfaces are only `lo` and `usb0` (172.16.42.1/16); there is **no `wlan0`** and `rfkill` reports nothing, because the build deliberately left the port's Wi-Fi firmware out. The second SSH path therefore does not exist yet, and Gate 3 cannot close on UFS work alone.
- **State.** Slot A active with the production image; `boot_b`/`dtbo_b` untouched; rollback image held both on the host and on the device. Gate 3 remains open on Wi-Fi SSH only; UFS, rootfs, reboot and read/write verification are done. [Investigation](phase3-ufs-investigation.md) · [validation](phase3-ufs-validation.md)

## 2026-11-21 12:10 — Bluetooth WCN3990: v3 DT registers `hci0` but the controller never answers; evidence review and one gated instrumentation experiment

- **OBSERVED — current state.** `boot_a` holds `ufs-production-bt3.img` (27,570,176 B, SHA-256 `cd8e37cd9785f8a0cac871c163bf835b3d0ad1c95e6a486ca3cdac8982046ccb`), appended DTB 98,525 B SHA-256 `392226ba…d3301`, unchanged since the 11:04 build. Production image `f94d801f…` and the staged on-device rollback `/home/pmos/boot_a-rollback.img` are intact. Live boot (uptime 3,162 s) is still the same boot that produced `verify-bt3-01.txt`; identity `gm1901` / `OnePlus 7` / `7.0.0-sm8150` re-verified read-only over USB SSH before any query.
- **OBSERVED — the failure is a command-response timeout, not a UART timeout.** `6.023345 setting up wcn399x` → `8.166869 command 0xfc00 tx timeout` → `8.167261 Reading QCA version information failed (-110)` → `Retry BT power ON:0..2` (8.185/10.361/12.535; failures at 10.343/12.519/14.694), and identically again after the 81 s manual unbind/rebind. `-110` is `-ETIMEDOUT` from `hci_cmd_timeout` (2 s `HCI_CMD_TIMEOUT`), i.e. the host accepted the HCI command and no event of any kind arrived. 2.1435 s total minus the 2 s timer leaves 143.5 ms for the whole power-on sequence — consistent with the two 100 ms pulse allowances, and proving `serdev_device_wait_until_sent()` returned without draining its budget.
- **OBSERVED — everything before the first HCI transaction is software-success.** Full dmesg (598 lines) contains no GENI/serdev/regulator/pinctrl/firmware error at all: `ttyHS0 at MMIO 0xc8c000 (irq 127)`, serdev `serial0-0`, `hci0`, four rails acquired and switched (vddio PM8150 L1 752 mV, vddxo L7 1.8 V, vddrf PM8150L L2 1.304 V, vddch0 L11 3.0–3.312 V), pins 43–46 owned by `c8c000.serial` function `qup13`, GENI IRQ 127 = 74 events, TLMM-46 wake IRQ = 2 events. The kernel has no observable signal for "pulse left the pad", "controller powered", "host TX gated by CTS" or "response received".
- **UPSTREAM — the 2019 power-off delay fix is present and executed.** `qca_send_power_pulse()` contains `msleep(100)` (on) and `usleep_range(1000,10000)` (off) after restoring flow control (`hci_qca.c:1428-1432`), and `qca_regulator_init()` sends the 0xC0 pulse at 2400 baud and the 0xFC pulse at 115200 on this board (`:1796-1797`, `:1818`, `:1826`, reopen `:1835`). The merged upstream form guarantees ≥1 ms, not the original patch's 10 ms; byte-identical in the validated v6.16 hotdog kernel, so it is a plausible contributor, not a sufficient cause.
- **UPSTREAM — 2026 WCN399x power-sequencing series.** Final revision is v4 (2026-03-10/11, 2 Bluetooth patches; v3 2026-01-19 dropped already-merged patches). The pinned 7.0.0-sm8150 tree already has the **provider** (`drivers/power/sequencing/pwrseq-qcom-wcn.c` knows `wcn3990`: vddio separate, vddxo/vddrf/vddch0/vddch1, clock unit) but **not the consumer**: `qca_serdev_probe()` still uses the legacy regulator path for WCN399x and no `qcom,wcn3990-pmu` node exists. The legacy path already enables VDD_IO first (bulk-array order), so the series addresses no demonstrated deficiency; no backport is justified.
- **UPSTREAM — driver comparison vs the validated hotdog kernel (v6.16).** `btqca.c/h`, `hci_serdev.c`, `serdev-ttyport.c`, `qca_send_power_pulse`, `qca_regulator_init`, `qca_port_reopen`, `qca_read_soc_version` are identical. The only WCN3990-path rewrite is `qcom_geni_serial.c` (30 hunks: runtime PM instead of direct resource on/off, baud programming moved into `geni_serial_set_rate()` with a silent `set_termios` early-return and a new `SE_GENI_CLK_SEL` write) plus a new SE-firmware loader (not reached — no missing-`firmware-name` error). Three regression candidates are recorded but **unverified**.
- **OBSERVED/UPSTREAM — DT is not the leading suspect.** bt3 BT node matches the working hotdog r15 contract property-for-property (four supplies, no enable GPIO/clock, `max-speed=3200000`, `firmware-name=crnv21.bin,crbtfw21.tlv`); the only deltas are the sleep pinctrl state (cosmetic — pinctrl core returns 0 for a missing state) and the erased-DTBO boot environment (hotdog boots with the stock OnePlus DTBO applied). Stock merged overlay: `bt_wcn3990` models three rails and has no GPIO/clock, UART SE13 at 0xc8c000 with GPIO43–46 = CTS/RTS/TX/RX function qup13; our mux is verified live.
- **FAILED (as a fix attempt) — v1/v2/v3 are closed.** v1 serial0 alias boot abort, v2 malformed interrupt spec, v3 registers `hci0` but the controller never answers. This is the third Bluetooth boot and the second failed attempt in the same failure signature class; hardware execution stops here under the anti-loop rule.
- **Decision — no patch, no firmware change, no pwrseq backport.** The review does not have evidence to name the mechanism between "host TX never left" (B), "host TX gated by CTS" (C), "controller not powered/awake" (D), "response lost on RX" (E) and "pulse baud wrong" (G). The next step is one **runtime-only, instrumented** bring-up attempt using kprobe events (available: `kprobe_events` present; all required symbols in kallsyms; `DYNAMIC_DEBUG`/function tracer are compiled out), which observes GENI TX/RX DMA completions, pulse triggers, `set_rate` baud/retval, RTS/`mctrl` and runtime-PM ordering. It needs explicit owner approval; it is not executed.
- **Evidence.** Live captures `artifacts/bt-investigation/20261121-live/` (598-line dmesg, identity, sysfs/PM state, regulator summary, `/proc/interrupts`, extracted bt3 DTB, kprobe symbol/prereq checks); analysis `docs/bluetooth/_analysis/upstream-616-vs-700-diff.md` + `hotdog-working-bt-dt.md`. Reports: [state machine](bluetooth/wcn3990-initialization-analysis.md) · [DT comparison](bluetooth/gm1901-dt-comparison.md) · [root cause](bluetooth/bluetooth-timeout-root-cause.md) · [instrumentation](bluetooth/instrumentation-plan.md) · [fix policy](bluetooth/proposed-fix.md) · [next test](bluetooth/next-hardware-test.md)
- **Next gate.** Owner authorization for the single kprobe run in `docs/bluetooth/next-hardware-test.md`; on success one of the four pre-registered outcomes selects (or rejects) the flow-control, GENI-TX or power-path candidate before any new image is built.

## 2026-11-21 12:45 — Bluetooth WCN3990: instrumented run proves the host transmitted everything; the controller is silent

- **OBSERVED — run 1 (instrumentation failure).** Owner approved one runtime-only kprobe run. First invocation aborted at arm: `hci_uart_send_frame` is a duplicate symbol in the `hci_uart` module and kprobe refuses non-unique names (switched to `qca_enqueue`). Second invocation armed 19 probes and triggered one unbind/bind: the failure reproduced deterministically, but the trace was empty because `events/kprobes/enable` had not been written (creating a kprobe event does not enable its recording). Evidence: +32 GENI interrupts and +1 RX-line wake edge over the cycle; device left clean.
- **FAILED — run 2 (harness deadlock).** The corrected script added a `vfs_read` pipeline sanity probe; reading the trace file then generates `vfs_read` events, so the read never terminates (positive feedback loop). The script was killed and the unreachable tracefs state cleared with `recover.sh` — no reboot needed; no Bluetooth attempt had been triggered (verified: no BT dmesg lines). The stuck task's stack confirmed the loop (`anon_pipe_read ← vfs_read`).
- **OBSERVED — run 3 (decisive, owner-approved).** 19 probes (pulse trigger/return, `serdev_device_write_buf`, `qca_enqueue`, `qca_read_soc_version`, `geni_serial_set_rate`, GENI `set_mctrl`, `geni_se_tx_dma_prep`/`tx_dma_unprep`, `geni_se_rx_dma_unprep`, `qcom_geni_serial_tx_empty`, runtime resume/suspend, `geni_se_resources_on/off`), `events/kprobes/enable=1`, safe pipeline sanity (5 events), one unbind/bind trigger, 4 attempts reproduced. Trace (300 events) shows: OFF pulse 0xC0 written at 2400 baud → **TX DMA completion after 4.9 ms** (line-rate duration), `qca_pulse_ret` 0 after 9.4 ms; ON pulse 0xFC at 115200 → **tx_done after 0.13 ms**, return after 106 ms (`msleep(100)`); reopen with RTS 0x0→0x6; `0xfc00` 5-byte frame → `serdev_wr_ret=5` → **tx_done after 0.66 ms**; then **zero RX completions** until `ver_req_ret=-110` 2.04 s later, identically for all four attempts. `set_rate` returned 0 for 2400 and 115200, so the 7.0.0 baud branch and CTS-gating hypotheses are eliminated.
- **Decision — root cause localized to the controller/module side.** The host pulses and the first HCI command are measurably on the wire at the correct rates and flow-control states; the WCN3990 never responds. Hypotheses B/C/G/H(TX) are rejected; D (controller not powered/awake or not booting) is the confirmed class. No kernel patch, no DT change, no pwrseq backport is justified. Remaining verification is electrical (rail delivery to the module, pulse decode, missing always-on/reset line) and needs owner-level hardware access. Under the anti-loop rule no further Bluetooth bring-up will be run.
- **State.** Device left on the unchanged bt3 boot: kprobes removed, `tracing_on=0`, trace buffer cleared, `hci0` present, `serial0-0` bound, no kernel warnings, uptime continuous (no reboot). Rollback facts re-verified: `/home/pmos/boot_a-rollback.img` is a 96 MiB raw `boot_a` image (SHA-256 `470b3301…`), whose first 27,566,080 bytes are the protected production image `f94d801f…`.
- **Evidence.** `artifacts/bt-investigation/2026-11-21-kprobe/` (`bt-trace-full.txt`, `run3-output.txt`, `run3-remote-files.txt`, scripts, `recover-output.txt`). Reports updated: [root cause §9](bluetooth/bluetooth-timeout-root-cause.md) · [state machine](bluetooth/wcn3990-initialization-analysis.md) · [instrumentation plan](bluetooth/instrumentation-plan.md) · [fix policy](bluetooth/proposed-fix.md) · [next test](bluetooth/next-hardware-test.md) · [DT comparison](bluetooth/gm1901-dt-comparison.md)
- **Next gate.** None autonomous: the ball is now in electrical verification (owner with meter/scope on the module rails and TX pad), or a decision to accept BT as out of scope for this unit. No vN+1 image.

## 2026-11-21 13:40 — Bluetooth WCN3990: Phase 2 offline re-audit; old "controller silent" conclusion downgraded to a leading hypothesis; one measurement-only experiment prepared

- **Scope.** Offline only: raw kprobe evidence re-read, pinned source `v7.0.0-sm8150` (`8e126db…`) re-inspected, live bt3 DTB decoded, stock Android artifacts re-examined, upstream history and two community ports reviewed (owner-provided: `TheDankMan94/oneplus7pro-postmarketos`, `regueiroangel/oneplus7-postmarketos`). No phone command, no flash, no reboot, no Bluetooth attempt. Old reports preserved unchanged; corrections collected in the new audit.
- **OBSERVED — host side holds.** 16/16 writes reached TX-DMA completion; durations track line rate (0xC0@2400 4.91–5.92 ms, 0xFC@115200 0.13–0.56 ms, 5-byte command 0.66 ms); pinmux `qup13` confirmed live; measured OFF-byte→ON-byte gaps 9.45, 11.00, 11.03, 11.03 ms (earlier reports quoted only 9.4 ms).
- **Corrected.** (1) "No RX DMA completion ⇒ controller silent" is overstated: `geni_se_rx_dma_unprep` is a DMA-unmap helper with silent-loss neighbours and the in-window RX arming was never measured. (2) `regulator_bulk_enable()` is asynchronous in this tree (array order not honoured), so "VDD_IO first" is not guaranteed — but the same applies to the 6.14–6.17 references, so it is not a 7.0 regression. (3) The previously cited "validated hotdog 6.16" evidence is not in this workspace; the verifiable sibling reference is the OnePlus 7 Pro port, whose BT success (2026-10-12, scanning/HID/A2DP) is attested on a **6.17** kernel package, not 7.0. (4) TX completion proves SE serialization, not electrically valid pad levels; `set_rate`=0 proves programming, not baud accuracy. (5) IRQ 128 (+1 per cycle) occurs after rail-off/runtime-suspend, not during the wait; the wake IRQ is disabled while the port is active.
- **New facts.** Community working 7 Pro DT is functionally identical to ours (same 4 supplies, same `qup13` pin state, `max-speed=3200000`, `firmware-name = crnv21/crbtfw21`) except it has **no wake IRQ** and uses a `serial1` alias. Vendor Android reaches the same first command with 5–10× longer settling (OFF→ON 50–100 ms; ~20–100 ms pre-OFF/wake; optional 2×0x00@38400) and sets `vddch0` to 3.312 V while mainline leaves 3.0 V. Our `firmware-oneplus-guacamoleb` package installs **no** `crnv21.bin`/`crbtfw21.tlv` (not the cause of the 0xfc00 timeout, mandatory for later stages). Shared Wi-Fi/BT dependency: none functional; Wi-Fi failure is MPSS/WLFW+userspace. Post-7.0 upstream has a GENI RX stall fix (`b93062b6d8a1`, v7.2) and a WCN399x consumer pwrseq patch (`9f168e4de5fd`, v7.1, enablement only) — candidates, not demonstrated fixes.
- **Deliverables.** [Evidence audit](bluetooth/phase2-evidence-audit.md) · [power](bluetooth/phase2-power-analysis.md) · [RX path](bluetooth/phase2-rx-path-analysis.md) · [Android comparison](bluetooth/phase2-android-comparison.md) · [shared deps](bluetooth/phase2-shared-wireless-dependencies.md) · [root-cause ranking](bluetooth/phase2-root-cause-ranking.md) · [next experiment](bluetooth/phase2-next-experiment.md) · [RU summary](bluetooth/phase2-summary-ru.md). Analysis dossiers: `docs/bluetooth/_analysis/phase2/`.
- **Ranking.** 1) controller does not start from the pulse/power sequence 35–45 %; 2) host RX loses a real answer 20–30 %; 3) unit/board hardware 10–15 %; 4) rail voltage/delivery 10–15 %; then 7.0 GENI regression 5–10 %, rail order 5–10 %, missing 32.768 kHz ≤5 %, pad/pinctrl ≤5 %, Wi-Fi dependency 2–3 %. No hypothesis is marked CONFIRMED.
- **Next gate.** One runtime-only, measurement-only session (`BT-P2-1`): one unbind/bind with kprobes on RX arming/ISR/completion, a read-only kprobe `@ADDR` snapshot of `SE_DMA_RX_LEN_IN`, GENI/DMA/IRQ status, pad levels/config for GPIO43–46, real UART clock rate, plus rail-enable timestamps. Pre-registered decision matrix and owner authorization text are in the document. **Not executed.** If the owner prefers not to run it, the alternative is the owner-level electrical procedure (boardview/technician; no test points are invented here).

## 2026-11-21 14:35 — BT-P2-1 executed (owner-authorized): root cause found — UART RX pad muxed to GPIO by the wake-IRQ request; controller-silent conclusion refuted; fix v1 prepared for approval

- **Scope.** One owner-authorized runtime-only session: 29 kprobe events (including read-only `@ADDR` register fetches), one `serial0-0` unbind/bind, 12 s capture; no flash, no reboot, no module load, no DT change. Device left on the unchanged bt3 boot, probes/tracefs cleared, `hci0` present, no WARN/oops. Artifacts: `artifacts/bt-investigation/2026-11-21-padrx/`. Two disclosed benign deviations: `kptr_restrict` toggled 0→1→0 to read raw ioremap VAs; a read-only `vfs_read` kprobe used to validate corrected pin-register addresses.
- **OBSERVED — RX was armed and idle.** `geni_se_rx_dma_prep` ret=0 twelve times (2048-byte buffer), including the reopen immediately before each command. At every timeout: `SE_GENI_STATUS=0x41000` (bit 12 `S_GENI_CMD_ACTIVE` set), `DMA_MODE_EN=1`, `S/M/DMA-RX IRQ status=0`, **`SE_DMA_RX_LEN_IN=0`**, `STALE_CNT=160`. Zero GENI interrupts in each 2.02–2.03 s wait window (36 ISR entries total, all setup/teardown); IRQ 127 delta +36 equals the ISR count. No "0 RX bytes" warning, so the zero-length path did not run.
- **OBSERVED — clock exact.** `dev_pm_opp_set_rate` = 7,372,800 Hz (48 calls), `GENI_SER_M_CLK_CFG=0x21` (div 2, CLK_EN), `CLK_SEL=0`; with QUP oversampling 32 → exactly 115,200 baud. The earlier "baud accuracy unverified" caveat is closed.
- **OBSERVED — rails.** `regulator_bulk_enable(num=4)` at each attempt start; rail-enable → first OFF byte = 1.48 ms; OFF TX-done → ON write = 9.83 ms (vendor: 20–100 ms / 50–100 ms). Not the differentiator; see root cause.
- **ROOT CAUSE (OBSERVED registers + UPSTREAM source chain).** UART pin registers: GPIO43/44/45 CFG=`0x4` (`qup13`, 2 mA, no pull), **GPIO46 (UART RX) CFG=`0x0` (GPIO function)**, `INTR_CFG=0xE2`. Mechanism: our DTB (`tools/phase3/build_bt_dtb2.py`) gives `serial@c8c000` `pinctrl-names="default"` (single state) **and** a second `&tlmm 46` wake interrupt. At probe, `dev_pm_set_dedicated_wake_irq()` → `irq_request_resources` → `msm_gpio_irq_reqres()` → `msm_pinmux_request_gpio()` muxes GPIO46 to the GPIO function; this bypasses the pinctrl core, so at every port open `geni_se_resources_on()` → `pinctrl_pm_select_default_state()` returns early because `p->state` is already `default` (`drivers/pinctrl/core.c:1377-1383`). The node has no `sleep` state, so `geni_se_resources_off()` cannot force a real transition either. Net: the RX pad stays a GPIO input forever; TX/RTS/CTS are unaffected — which is exactly why every TX-side probe passed.
- **Why the references work.** flame/vayu/hotdog define `pinctrl-names="default","sleep"` with a sleep state that muxes all four pins to GPIO (so each reopen really re-applies `default`), and the working OnePlus 7 Pro DT has no wake IRQ at all. Our bt3 DT was the only combination with wake IRQ + single default state.
- **Consequences.** The earlier "host TX correct, controller silent, fault is hardware-side" conclusion is **refuted as the primary cause**: the host could not receive by construction. The GENI RX software is exonerated; the module's own health remains UNVERIFIED until tested. Corrections C12–C16 in the audit; old reports annotated with pointers.
- **Fix v1 prepared offline (NOT deployed).** `tools/phase3/build_bt_dtb_fix.py` removes the wake interrupt only (plain GIC SPI 585 remains). Candidate DTB `artifacts/pmos/2026-11-21-bt/fix/bt-fix1.dtb` (98,509 B, sha256 `cca0e95e…fda40`); candidate boot image `…/fix/ufs-production-bt4.img` (27,566,080 B, sha256 `8efce55f…3a3b`, built from the verified `220cb07f…` baseline; vmlinuz/initramfs/cmdline unchanged). dmesg success criterion: `QCA setup on UART is completed` instead of `tx timeout`; firmware files are already installed.
- **Next gate.** Owner authorization required for the fix test (flash `boot_a` + reboot), with the staged rollback `/home/pmos/boot_a-rollback.img` and the current bt3 image `cd8e37cd…` available. Nothing is flashed without it. Docs: [BT-P2-1 results](bluetooth/phase2-padrx-results.md) · [Phase 2 audit](bluetooth/phase2-evidence-audit.md) · [ranking](bluetooth/phase2-root-cause-ranking.md) · [RU summary](bluetooth/phase2-summary-ru.md).

## 2026-11-21 15:10 — Fix v1 test (owner-authorized flash + reboot): WCN3990 Bluetooth comes up, loads firmware and scans — root cause CONFIRMED by repair

- **Change.** One variable: removed the `&tlmm 46` wake interrupt from the UART13 node (`tools/phase3/build_bt_dtb_fix.py`), keeping GIC SPI 585. Candidate DTB `cca0e95e…` (98,509 B) packed into `ufs-production-bt4.img` (`8efce55f…`, 27,566,080 B) from the verified `220cb07f…` baseline; vmlinuz/initramfs/cmdline byte-identical.
- **Flash (OBSERVED).** Preflight: `boot_a` = `/dev/sde11`, PARTNAME `boot_a`, 100,663,296 B, current head bt3 `cd8e37cd…`, rollback head `f94d801f…`, battery 79 %, 24 °C. Uploaded image hash verified remote; `dd if=… of=/dev/sde11 bs=4096 conv=fsync` = 6730/6730 records @147.2 MB/s rc 0; read-back `head -c 27566080` = `8efce55f…` (`READBACK_OK`); `sync` rc 0. Owner-authorized reboot; SSH back at uptime 11 s; `boot_a` head hash re-verified `8efce55f…`.
- **Result (OBSERVED).** dmesg: `QCA Product ID 0x0a`, `SOC Version 0x40010224`, `ROM Version 0x1001`, `Patch Version 0x6699`, `QCA Downloading qca/crbtfw21.tlv`, `QCA Downloading qca/crnv21.bin`, **`QCA setup on UART is completed`**, `MGMT ver 1.23`. `dmesg | grep -c "tx timeout"` = **0**. `hciconfig -a`: **UP RUNNING**, Qualcomm (29), HCI/LMP 5.1, `RX bytes 2488 events 229 errors 0`. `btmgmt le on` → settings `powered br/edr le ll-privacy`. **`btmgmt find` (12 s LE discovery) found 8+ advertisers, including `E4:48:6F:25:E5:15 … Buds3 Pro` (RSSI −86) and `78:3B:B3:54:0D:3C … Buds3 Pro пользователя Дмитрий` (RSSI −82)** — the radio both receives and transmits.
- **Conclusion.** The WCN3990 is healthy; the original failure was entirely the RX pad muxed to GPIO by our DTB's wake IRQ without a sleep pinctrl state. The "controller silent / hardware-side fault" assessment is refuted; root cause confirmed by repair. This closes the Bluetooth root-cause investigation with hardware evidence. The fix is now installed on `boot_a`; rollback (`f94d801f…`) and bt3 (`cd8e37cd…`) remain available.
- **Follow-ups (non-blocking).** No BlueZ service running yet (hciconfig/btmgmt present) — needed for desktop pairing; BD address is the controller default `02:00:37:F5:BA:28`, to be derived from the factory Wi-Fi MAC (`persist/wlan_mac.bin`) via a `btmgmt public-addr` rule as the OnePlus 7 Pro port does; wake-on-BT can be restored later by adding the flame/vayu `qup-uart13-sleep` state instead of leaving the wake IRQ out; Wi-Fi remains a separate subsystem. Artifacts: `artifacts/bt-investigation/2026-11-21-fix1/`. Docs: [fix test results](bluetooth/phase2-fix1-results.md) · [BT-P2-1](bluetooth/phase2-padrx-results.md) · [RU summary](bluetooth/phase2-summary-ru.md).

## 2026-11-21 15:20 — BLE HID keyboard and mouse paired and connected (new BlueZ installed offline)

- **Context.** After the BT fix the controller works; the owner turned on a BLE keyboard and mouse and asked to connect them. The image only had `bluez-btmgmt`/`bluez-deprecated` (no `bluetoothd`, no `bluetoothctl`) and the device has no network access (only `usb0` 172.16.42.1/16, no default route), so BlueZ was prepared on the host and installed offline.
- **Install (OBSERVED).** Downloaded Alpine edge aarch64 `bluez-5.87-r0`, `bluez-libs-5.87-r0`, `bluez-openrc-5.87-r0` (SHA-256 `6c2144c4…`, `4971e67e…`, `ffed6cbd…`), transferred via base64, hashes re-verified on device, `apk add --allow-untrusted` rc 0 (388 packages total, 558.5 MiB). `bluetoothd` 5.87 and `bluetoothctl` 5.87 installed; service started via `rc-service bluetooth start`.
- **HID prerequisites.** `uhid` was not loaded and `/dev/uhid` absent; `modprobe uhid` created it (misc 10,239). Added `uhid` to `/etc/modules` and `bluetooth` to the default OpenRC runlevel (`rc-update add bluetooth default`) so HID works after reboot.
- **Pairing (OBSERVED).** Both devices are BLE HID (`UUID 0x1812`, Appearance 0x03c1 keyboard / 0x03c2 mouse) and use random LE addresses that rotate, so pairing had to target the current address each time. Final state: keyboard `13:05:AA:82:0A:0C` and mouse `13:05:AA:00:08:3D`, both `Paired: yes`, `Bonded: yes`, `Trusted: yes`, `Connected: yes`; bonds under `/var/lib/bluetooth/02:00:37:F5:BA:28/`.
- **Input devices (OBSERVED).** HOG attached through `uhid`: `input: Bluetooth Keyboard … hid-generic … Keyboard` and `input: BT5.2 Mouse … hid-generic … Mouse`; `/proc/bus/input/devices` lists `event1`/`event2` (mouse) and `event3` (keyboard, `sysrq kbd leds`). A 6 s raw capture on event1/event3 recorded 0 bytes because no input was performed during the capture window — the user was asked to test typing/moving.
- **Caveats.** Before HOG attached, a `bluetoothd` restart was needed after `uhid` appeared; the keyboard had to be re-paired once because its LE address had rotated while it was asleep (`bluetoothctl pair` on the fresh address). Controller BD address is the default `02:00:37:F5:BA:28`; bond storage is keyed by that address, so a post-reboot address change would require a stable controller address (follow-up: set via `btmgmt public-addr` from the factory Wi-Fi MAC). BlueZ was installed from Alpine edge packages of the same version family as the installed tools (5.87-r0) to avoid ABI drift.
- **State.** Device left running the fixed boot image with `hci0` up, both HID devices connected, `bluetooth` service enabled, no reboot after this change. Artifacts: `artifacts/bt-investigation/2026-11-21-hid/`.

## 2026-11-21 15:25 — Wi-Fi state reconstruction and MPSS root cause: correction is userspace-only (no kernel/DT change)

- **Baseline verified first (OBSERVED).** Read-only over USB SSH `pmos@172.16.42.1`: model `OnePlus 7`, kernel `7.0.0-sm8150`, serial `37d5a1f7`. `boot_a` (`/dev/sde11`) head 27 566 080 B read back from the device = `8efce55f65187823bf26aab43d3a1f143f6914009071532826ab09dedf543a3b`, byte-identical to `artifacts/pmos/2026-11-21-bt/fix/ufs-production-bt4.img` → the running image is exactly the verified BT fix v1. No image, partition or DT was modified.
- **Bluetooth untouched and working (OBSERVED).** `hci0` up, `bluetoothctl devices Connected` = keyboard `13:05:AA:82:0A:0C` + mouse `13:05:AA:00:08:3D`, `/dev/uhid` present, `hid-generic` bound. The GPIO46 fix was not touched.
- **Current Wi-Fi state (OBSERVED).** Firmware is installed and correct (`board-2.bin fd003f19…`, `firmware-5.bin fef6539e…`, `qcom/sm8150/oneplus7/wlanmdsp.mbn c3c22b29…` = WLAN.HL.3.0.c8, `modem.mdt a7051126…` + 30 segments). `ath10k_snoc` is bound to `18800000.wifi`; `qcom_pd_mapper` is **not loaded**; `rmtfs` is **not running and not enabled**; `tqftpserv` **is running** (boot runlevel). `remoteproc0` (modem) is registered but `offline`. No `wlan0`, no `phy0`. Early boot log shows `remoteproc0: modem is available` and only the benign `supply vdd-3.3-ch1 not found, using dummy regulator` from ath10k.
- **MPSS root cause (HISTORICAL-OBSERVED + UPSTREAM).** From `artifacts/pmos/2026-11-21-bt/`: MPSS PAS loaded and ran (`remote processor modem is now up`, `state=running`) — firmware loading (stages A–C) is fine. The failure is stage D/E: with no `rmtfs` (EFS) and no in-kernel `qcom_pd_mapper` (SERVREG map incl. `msm/modem/wlan_pd` → `wlan/fw`), the WLAN protection domain was never created, so WLFW never appeared and `ath10k_qmi` never resolved. The `fatal error without message` at t=175 s came 26 s after two manual `ath10k_snoc` unbind/bind attempts (documented MSA hazard) and is a secondary symptom, not the initial defect.
- **What this corrects.** Wi-Fi is not a missing-firmware, missing-driver or missing-DT problem; the required correction is `modprobe qcom_pd_mapper` + `rc-service rmtfs start` (which starts MPSS via `rmtfs -s`) with `tqftpserv` already up. In-kernel QRTR NS and in-kernel pd-mapper mean userspace `qrtr-ns`/`pd-mapper` must **not** be installed.
- **NV safety.** `/etc/conf.d/rmtfs` already sets `rmtfs_avoid_writing="true"` → `rmtfs -r` (RAM shadow, partitions opened O_RDONLY; `modemst1/2`, `fsg`, `fsc` never written). All five protected partitions are present and unmounted; `persist` is never opened by the plan.
- **Prepared offline (not executed).** `tools/wifi/deploy-0-preflight.sh` (read-only gate: identity, boot hash, battery ≥40 %, firmware hashes, rproc offline, BT baseline), `deploy-1-bringup.sh` (the single experiment, abort-on-first-failure), `deploy-2-verify.sh` (rproc/WLFW/wlan0/reg/scan/BT checks), `rollback.sh` (stops modem through rmtfs, unloads pd-mapper).
- **Network path verified read-only.** nftables input policy `drop` but `tcp dport 22 accept` applies to all interfaces, `iifname "wlan*" udp dport 67 accept`, output accept; `sshd_config` has no `ListenAddress` restriction → SSH over Wi-Fi needs no firewall/sshd change. NetworkManager 1.58.1 + wpa_supplicant 2.11 kept as the network stack (decision documented).
- **Docs.** `docs/wifi/{current-state,mpss-root-cause,qualcomm-dependency-chain,deployment-plan,validation-plan}.md` (+ `firmware-audit.md`, `wcn3990-board-data.md`, `reference-ports.md` from parallel audits; `summary-ru.md`). Raw evidence: `artifacts/wifi/20261121-151417/`.
- **Next gate.** Owner authorization for one bounded experiment: copy the four scripts to `/tmp`, run preflight, then `modprobe qcom_pd_mapper` + `rc-service rmtfs start` with `dmesg -w` open, single attempt, abort and `rollback.sh` on the first modem fatal / BT loss / USB loss. No reboot, no flash, no DT change, no NV write.
- **Firmware audit closed (OBSERVED, `docs/wifi/firmware-audit.md`, `docs/wifi/wcn3990-board-data.md`).** All 36 bundle files hash-match `SHA256SUMS` and `manifest.json`. `firmware-5.bin` (60 B `fef6539e…`) is byte-identical to Alpine `linux-firmware-ath10k 20261019-r0` after zstd decode — valid non-BMI API-5 descriptor (TIMESTAMP 2018-10-11, FEATURES with bit19 NON_BMI, WMI_OP=4/HTT_OP=3 TLV, no FW image, accepted because NON_BMI). `board-2.bin` holds exactly one board IE `bus=snoc,qmi-board-id=ff` wrapping the OEM BDF bit-identically (BDF sha256 `e90f6d6b…` = OOS12 `bdwlan.bin`); the name is the driver's last/most permissive of three candidates (`core.c:1624-1684`), valid only if WLFW reports no board id → `0xFF` (`qmi.c:616-619`). `modem.mdt`: ELF32 EM_QDSP6, 33 phdrs, 30 stored segments = 75 885 395 B, max(p_paddr+p_memsz) = 0x97200000 = exactly `mpss_mem` end → zero "segment outside memory range" possible; banner `MPSS.HE.1.0.c11.1-00007-SM8150_GEN_PACK-2.387049.1.399262.2`, OEM build 2022-05-26, project 18857 (OOS11-era). `wlanmdsp.mbn` exact version `WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1` (OOS12). Provenance: `M1DNYT3/firmware-oneplus-guacamole` is guacamole/OOS11-EU and is **not** our source (board-2 `1a24c951…`, wlanmdsp `98963bc3…`, modem.mdt differ; only 9 files identical); OTA attribution stays INFERRED (OTAs not local). Calibration/regulatory untouched.
- **Reference-port recipe confirmed (UPSTREAM, `docs/wifi/reference-ports.md`).** OnePlus 7 Pro port: stock Alpine `rmtfs -s -P -r` writes `start` to the rproc whose modalias contains `-mpss-pas`; `qcom_pd_mapper` autoloads as an auxiliary driver and is the SERVREG locator (`msm/modem/wlan_pd`, instance 180, services `kernel/elf_loader` + `wlan/fw`); `tqftpserv` resolves `/readonly/firmware/image/wlanmdsp.mbn` next to `dirname(remoteproc0/firmware)`; `guacamole-mpss.initd`'s `echo start` + 30 s wait is a retry for rmtfs' `failed to update start state` race, not a separate mechanism; userspace `pd-mapper`/`qrtr-ns` are not used in-kernel-config setups; ath10k patch `0009` is only needed for `WLAN.HL.3.2` (we ship HL3.0.c8, and the guacamoleb port reports 7.0 working without it). Missing vs port: MAC-from-`persist` glue and WoWLAN glue — deliberately deferred, not required for Wi-Fi SSH.
- **Residual unknowns for the experiment.** The unit's real `wlfw_cap` `board_id`/`chip_id` (decides whether `qmi-board-id=ff` suffices; only observable once WLFW exists — contingency R9 in the deployment plan regenerates `board-2.bin` from the same unmodified `bdwlan.bin` with the observed id, file-level only); whether this OOS11 modem build accepts the OOS12 WLAN DSP (UNTESTED, matches the documented working port combination); OTA archive hashes (INFERRED attribution).

## 2026-11-21 16:22 — AUTHORIZED EXPERIMENT: Wi-Fi WORKS (MPSS → WLFW → wlan0 → DHCP → SSH over Wi-Fi), Bluetooth HID intact

- **Authorization and scope.** Owner approved one bounded experiment: `modprobe qcom_pd_mapper` + `rc-service rmtfs start` (rmtfs `-s` starts MPSS), no reboot, no flash, no DT change, no NV write. Executed from the USB-SSH session; `dmesg -w` captured to `/tmp/wifi-dmesg.log`.
- **Result (OBSERVED, `artifacts/wifi/20261121-151417/`).** `remoteproc0: powering up modem` → `Booting fw image qcom/sm8150/oneplus7/modem.mdt` → `remote processor modem is now up` (t+0.4 s). Aux device `qcom_common.pd-mapper.0` created and bound to `qcom_pd_mapper.qcom-pdm-mapper` (in-kernel SERVREG locator, `msm/modem/wlan_pd`). WLFW arrived: `qmi chip_id 0x30224 chip_family 0x4001 **board_id 0xff** soc_id 0x40060000`, `fw_build_id QC_IMAGE_VERSION_STRING=WLAN.HL.3.0.c8-00232-QCAHLSWMTPLZ-1.513311.2.516802.1`; ath10k then reported `wcn3990 hw1.0`, `firmware ver api 5 features wowlan,mgmt-tx-by-reference,non-bmi crc32 b3d4b790`, `htt-ver 3.70 wmi-op 4 htt-op 3`, `invalid MAC address; choosing random`. `phy0` + `wlan0` appeared; **no modem fatal, no crash**.
- **Network (OBSERVED).** `nmcli dev wifi connect Izya12` (2.4 GHz) → DHCP 10.187.1.153/24, gw 10.187.1.1; then `Izya12_5G` → 10.187.1.109/24. Scan: 20 SSIDs. SSH from host to `pmos@10.187.1.109` succeeds while USB SSH stays up (`172.16.42.1`), so Wi-Fi management is independent of USB.
- **Measurements (OBSERVED, bounded).** 2.4 GHz: 200 pings 0 % loss, RTT avg 71.6 ms (max 1796 ms), download 1.4 MiB/s. 5 GHz: 400 pings 0 % loss, avg 15.7 ms (max 83.6 ms); three consecutive 100 MiB downloads 23.6 / 26.1 / 27.8 MiB/s (300 MiB total, `tx_errors=0 rx_errors=0`); `rx_dropped=661` from scans. Temp 38.8/41.9 °C, battery 79 %/24 °C — no thermal or power anomaly.
- **Bluetooth coexistence (OBSERVED).** `hci0` UP RUNNING, `errors:0`, TX/RX counters advancing; BlueZ still lists the mouse connected during the 300 MiB traffic test; the BLE keyboard was not in `devices Connected` at that moment (BLE HID idle sleep; bond/trust untouched) — physical keypress verification still owed by the owner.
- **Anomalies, both benign and documented.** (1) `ath10k_snoc: chan info: invalid frequency 0 (idx 41 out of bounds)` — 51 debug lines, mostly during scans, no functional effect. (2) one `failed to install key for vdev 0 … -110` during the 5 GHz WPA2 4-way handshake; the retry succeeded and 300 MiB then moved with 0 % loss. (3) `supply vdd-3.3-ch1 not found, using dummy regulator` — expected (4 rails on this board).
- **State now.** MPSS running, `wlan0` associated to `Izya12_5G` (NM profile), USB SSH untouched, `boot_a` unchanged (`8efce55f…3a3b`), UFS at HS-G3, no reboot since before the fix. NOT yet persistent: `qcom_pd_mapper` load and `rmtfs` start are runtime-only, and the boot reconnect test (criterion 13) has not been run.
- **Next gate.** Owner authorization for (a) persistence: `qcom_pd_mapper` in `/etc/modules`, `rc-update add rmtfs default`; (b) one authorized reboot to prove automatic Wi-Fi reconnection + BT HID reconnection. Docs updated: `docs/wifi/deployment-plan.md` (execution record), `validation-plan.md` (results), `current-state.md` (post-experiment), `summary-ru.md`.

## 2026-11-21 16:31 — Authorized reboot test: Wi-Fi auto-brings-up (criterion 13 PASS); BlueZ did not autostart (pre-existing), fixed via idempotent local.d hook

- **Persistence applied (authorized).** `/etc/modules` += `qcom_pd_mapper`; `rc-update add rmtfs default`; `tqftpserv` already `boot`; NetworkManager profiles kept with `Izya12_5G` autoconnect-priority 10 (preferred) and `Izya12` priority 0 (fallback). `sync` OK; pre-reboot `boot_a` unchanged.
- **Reboot (authorized, one).** USB SSH returned at uptime 19 s, new `boot_id 29f0def2-…`. `boot_a` head re-hashed **`8efce55f…3a3b`** unchanged; `ufshcd` error/OCS count 0.
- **Wi-Fi came up by itself (OBSERVED, criterion 13 PASS).** dmesg: `remoteproc0: modem is available` 5.8 s → `powering up modem` 9.4 s → `Booting fw image qcom/sm8150/oneplus7/modem.mdt` → `remote processor modem is now up` 9.98 s → WLFW `board_id 0xff`, `WLAN.HL.3.0.c8-00232` 11.9 s → `phy0`/`wlan0` 15.5 s → `wlan0: authenticated`/`associated` + `Limiting TX power to 30 dBm` 19.1 s. `rmtfs` and `networkmanager` started at 00:00:22; `remoteproc0=running`; `qcom_pd_mapper` loaded and bound; `wlan0` = 10.187.1.109/24 same lease, default route via 10.187.1.1, NM `connected:Izya12_5G`. No manual step in the bring-up path.
- **New benign message (OBSERVED).** `wlan0: regulatory prevented using AP config, downgraded` at association — expected while no country is configured and cfg80211 stays in world domain (`00`, ath EEPROM default `US`/regdmn `0x3a`). Association and DHCP still succeed; setting the owner's real country later would remove the downgrade. No regulatory/calibration change was made.
- **Bluetooth finding (FAILED-then-fixed, pre-existing image issue).** After the reboot `hci0` was DOWN and no HID connected: `/etc/runlevels/default/bluetooth` exists and `rc-update show` lists it, but OpenRC never started it (also absent from `rc-status --all`), while the controller itself was healthy (`QCA setup on UART is completed`, `QCA Product ID 0x0a`, ROM `0x1001`, patch `0x6699`, `MGMT ver 1.23` twice). Manual `rc-service bluetooth start` → `hci0 UP RUNNING errors:0` and the bonded keyboard reconnected by itself (`Connected: yes`, `hid-generic … Keyboard`, `event1`). This is not caused by the Wi-Fi work; the earlier session's bluetoothd had also been started manually. Fix (minimal, reversible): `/etc/local.d/bluetooth-autostart.start` — idempotent `rc-service bluetooth status || rc-service bluetooth start`, and `local` is already in the default runlevel. Needs one more authorized reboot to prove.
- **State now.** Wi-Fi + SSH-over-Wi-Fi working after reboot; BlueZ running and keyboard connected; `wlan0` on 5 GHz; USB SSH intact; no image/partition/NV/DT change. Pending: one reboot to prove the BlueZ autostart hook, then full criterion 11/13 sign-off.

## 2026-11-21 16:40 — FINAL SIGN-OFF: all 13 acceptance criteria met on hardware (Wi-Fi + BT HID after reboot)

- **Second authorized reboot (final).** USB SSH back at uptime 15 s; new `boot_id cb66ccfc-…`; `boot_a` head re-hashed `8efce55f…3a3b` (unchanged); `ufshcd` error/OCS count **0**; `modem fatal count 0`.
- **Wi-Fi, fully automatic (OBSERVED).** `remoteproc0: modem is available` 5.5 s → `powering up modem` 9.2 s → `Booting fw image qcom/sm8150/oneplus7/modem.mdt` → `remote processor modem is now up` 9.7 s → WLFW `board_id 0xff`, `WLAN.HL.3.0.c8-00232` 11.6 s → `wcn3990 hw1.0`, `api 5 … non-bmi`, `htt-ver 3.70` 15.1 s → `wlan0 associated` / `Limiting TX power to 30 dBm` 18.9 s. `rmtfs`, `networkmanager`, `wpa_supplicant` started 32 s; `remoteproc0=running`; `qcom_pd_mapper` loaded + bound; `wlan0` = 10.187.1.109/24, default via 10.187.1.1, NM `connected:Izya12_5G`. **No manual step.**
- **Bluetooth HID, fully automatic (OBSERVED).** BlueZ autostarted through the new hook; `hci0 UP RUNNING`, `errors:0`; **both** devices connected without intervention: `13:05:AA:82:0A:0C Bluetooth Keyboard` and `13:05:AA:00:08:3D BT5.2 Mouse`. They stayed connected through 3 × 50 MiB Wi-Fi transfers (25.1 / 24.5 / 20.9 MiB/s). The owner previously confirmed that a physical keypress wakes/reconnects the keyboard.
- **Post-reboot SSH over Wi-Fi (OBSERVED).** `ssh pmos@10.187.1.109` succeeds right after boot; USB SSH remains available; `wlan0` `tx_errors=0 rx_errors=0`.
- **Criterion status: 13/13.** 1 MPSS ✓, 2 WLFW ✓, 3 ath10k no fatal ✓, 4 `wlan0` ✓, 5 regulatory observed ✓ (ath EEPROM `US`/regdmn `0x3a`, world `00`; notice `regulatory prevented using AP config, downgraded` at association but link works), 6 scan ✓, 7 association ✓ (2.4 + 5 GHz), 8 DHCP ✓, 9 SSH-over-Wi-Fi independent of USB ✓, 10 sustained 0 % loss + 20.9-27.8 MiB/s ✓, 11 both HID usable ✓, 12 no MPSS crash / no UFS regression / no unexpected reboot ✓, 13 automatic reconnect after reboot ✓.
- **Changes that persist (all reversible, no image/DT/partition change).** `/etc/modules` += `qcom_pd_mapper`; `rmtfs` → `default`; `tqftpserv` → `boot` (already); NM profiles `Izya12_5G` (priority 10) + `Izya12` (priority 0); `/etc/local.d/bluetooth-autostart.start` (idempotent BlueZ autostart fix for a pre-existing image issue). Wi-Fi PSK lives only in the NetworkManager profile (mode 600); it was never written into project files, logs or reports.
- **Optional, non-blocking follow-ups.** Set the owner's real regulatory country (removes the AP-config downgrade notice, unlocks full 5 GHz rates); factory-MAC glue from `persist`; WoWLAN; `iw` for diagnostics; look at the benign `chan info: invalid frequency 0 (idx 41)` debug noise; consider why OpenRC ignored the `bluetooth` runlevel entry (root cause of the hook).
- **Docs.** `docs/wifi/`: `current-state.md`, `mpss-root-cause.md`, `qualcomm-dependency-chain.md`, `firmware-audit.md`, `wcn3990-board-data.md`, `reference-ports.md`, `deployment-plan.md` (§11 execution record), `validation-plan.md` (§6 results, §7 sign-off), `summary-ru.md`. Raw evidence: `artifacts/wifi/20261121-151417/` (preflight, bringup, verify, measurements, pre/post reboots), `artifacts/wifi/firmware-audit/`, `artifacts/wifi/reference-ports/`.

## 2026-11-21 17:00 — Phase 4: dock attached, read-only diagnosis, prepared device-tree fix for USB-C DisplayPort (not applied)

- **Context (OBSERVED).** The owner connected the USB-C dock (HDMI monitor attached) to the running native-Linux phone. Management moved fully to Wi-Fi SSH `pmos@10.187.1.109` (the PC USB link is gone and cannot be assumed). Identity re-verified read-only: `gm1901`, OnePlus 7, serial `37d5a1f7`, kernel `7.0.0-sm8150 #4`, boot ID `cb66ccfc-e71f-4a7d-b1c9-116f44d73c27`, slot `_a`; `boot_a` first 27 566 080 B = SHA-256 `8efce55f…3a3b` = `ufs-production-bt4.img`; rollback `/home/pmos/boot_a-rollback.img` = `470b3301…3e1d`. No USB role, Type-C, mux, DRM or regulator write was performed; no reboot.
- **Root cause (OBSERVED hardware state).** PM8150B Type-C registers read via debugfs `regmap/0-02`: `TYPEC_SRC_STATUS=0x04` (sink with Rd+Ra detected), `TYPEC_STATE_MACHINE_STATUS=0x26`, `TYPEC_SM_STATUS=0xd9` (VBUS at vSafe0V), `TYPEC_MISC_STATUS=0xcb` (CC attached, debounce done, orientation known, `VBUS_DETECT=0`). The SMB5 charger is bound but `online=0`, `voltage_now=0`, battery discharging. The dock is electrically attached but receives **no VBUS** because `usb-vbus-regulator@1100` and `typec@1500` are `disabled` in the mainline DT and no TCPM owns the port. `/sys/class/typec`, `/sys/class/usb_role`, `/sys/class/extcon` are all empty; DWC3 is `dr_mode="peripheral"`; `/sys/bus/usb/devices` is empty. The stale `usb0 carrier=1` / `udc configured` state was proved non-functional from the PC side (no `VID_18D1`, no ping to 172.16.42.1).
- **Second gap (OBSERVED).** Even powered, the dock could not produce video: `display-subsystem@ae00000` and `displayport-controller@ae90000` are `disabled`, `/dev/dri` does not exist, `/sys/class/drm` has only `version`, and the dmesg shows `qcom-qmp-combo-phy 88e8000.phy: unable to determine orientation & mode from data-lanes` plus `aux_bridge… failed to acquire drm_bridge`. Classified as task Case A (dock not enumerated) with the earliest failing transition at "Type-C attach → VBUS sourced".
- **Hardware capability established from the stock device tree (OBSERVED).** Stock base FDT #4 (`boot_b.img` @70 785 044, 507 375 B, `dtsi_no 18857`, 3 208 nodes) contains a complete vendor DP stack: `qcom,dp_display@0` (`usb3_dp_com` regs, AUX/link/PLL, `qcom,phy-version 0x420`), `ssphy@88e8000` (`qcom,usb-ssphy-qmp-dp-combo` with USB+DP init sequence), PM8150B `qcom,usb-pdphy@1700` + `smb5-vbus`/`smb5-vconn`, and **`i2c@890000/fsa4480@42`** (`qcom,fsa4480-i2c`, enable `gpio100` output-low) — the same bus/address/GPIO as hotdog patch `0037`. DP capability and the SBU mux path for GM1901 are therefore observed, not assumed from the 7T Pro.
- **Kernel audit (OBSERVED).** `/proc/config.gz`: `DRM_MSM=y`, `DRM_MSM_DP=y`, `DRM_MSM_DPU=y`, `PHY_QCOM_QMP_COMBO=y`, `TYPEC=y`, `TYPEC_TCPM=y`, `TYPEC_QCOM_PMIC=y`, `TYPEC_DP_ALTMODE=m`, `TYPEC_MUX_FSA4480=y`, `REGULATOR_QCOM_USB_VBUS=y`, `USB_ROLE_SWITCH=y`, `USB_DWC3_DUAL_ROLE=y`, `USB_XHCI_HCD=y`, `DRM_AUX_BRIDGE=y`, `DRM_AUX_HPD_BRIDGE=y`. Driver-side DT contracts verified from the pinned source (`phy-qcom-qmp-combo.c`, `qcom_pmic_typec.c`, `displayport.c`, `dp_link.c`, `fsa4480.c`, `qcom_usb_vbus-regulator.c`). **No kernel patch is required for this experiment**; the 7 Pro port's `i2c-geni` FIFO patch only affects ≥32-byte transfers and FSA4480 traffic is 1–2 bytes.
- **Prepared offline (not applied).** One board-DTS patch (169 lines, device-tree only) adding: FSA4480 on i2c4@0x42 with gpio100 pinctrl; PM8150B `typec@1500` + `usb-vbus-regulator@1100` enabled with `vdd-pdphy-supply` and a dual-role `usb-c-connector` carrying 5 V/3 A source+sink PDOs and a DP alt mode (`svid=0xff01`, `vdo=0x1c46`); connector ports 0/1/2 wired to DWC3 HS, QMP mux and FSA4480 SBU; QMP `orientation-switch` and the two dangling endpoints terminated; DWC3 `dr_mode="otg"` + `usb-role-switch`; `mdss` and `mdss_dp` enabled with `data-lanes = <0 1>` (2-lane HBR2, 2 SS lanes left to the dock hub). Build chain: pinned `v7.0.0-sm8150` source + port patch `0004` + this patch → cpp+dtc `sm8150-oneplus-guacamoleb-dp.dtb` 99 223 B `b94098d5…` → existing verified `build_bt_dtb_fix.py` (BT node/pinctrl/alias preserved) → `set_gear.py` (UFS G3 cap preserved) → final DTB 99 704 B **`a9d5e75b6684d1ffc82bdfc95f4e15e73b0aa42d5c2e7b2cced427dc42bd770e`** → packed into baseline `ufs-production-bt4.img` → candidate boot image 27 570 176 B **`9adc573a81adf8c226dabf6275159028ffd1428bd212de8eb694bc715b79586c`**.
- **Offline verification (OBSERVED).** Candidate DTB vs the running DTB: exactly 14 new nodes and 11 intended property changes, no nodes lost; all graph endpoints and supplies resolve (connector↔QMP, connector↔DWC3, connector↔FSA4480, DPU→DP→PHY); altmode SVID/VDO correct; UFS gear cap and Bluetooth node/alias/plain-GIC interrupt preserved; vmlinuz, initramfs and the boot header command lines are byte-identical; AOSP legacy id recomputed; image size arithmetic correct. Repro: comment-only edit + rebuild reproduced the same DTB SHA-256.
- **Held.** No physical experiment was performed and none is authorised. The next action is the single owner-approved `boot_a` write + reboot in `docs/displayport/validation-plan.md` §4, followed by read-only stage checks S1–S7; a DRM test pattern requires a separate approval (offline `modetest` binary prepared, runs from `/tmp`, no package installation).
- **Docs.** `docs/displayport/`: `current-dock-state.md`, `gm1901-hardware-topology.md`, `kernel-capability-audit.md`, `reference-comparison.md`, `root-cause-analysis.md`, `proposed-fix.md`, `validation-plan.md`, `summary-ru.md`. Raw evidence: `artifacts/displayport/20261121-1640/` (live state + dmesg + config, stock FDT/DTBO extracts, driver sources, candidate DTB/DTB/image/manifest, diffs and validators).

## 2026-11-21 17:45 — Phase 4 correction: baseline preserved, staged plan (Stage A first), no hardware action

- **Owner correction applied (no hardware action taken).** The Phase 4 work was re-scoped: (a) the exact installed DTB must be reconstructed and preserved rather than replaced by a fresh source build; (b) the `Rd+Ra` dock statement was reclassified as OBSERVED register value + INFERRED decoding, and dock model/video technology is UNVERIFIED; (c) the plan is split into Stage A (USB-C ownership + USB host only) and dependent Stage B (DP Alt Mode + MDSS/DP); (d) MDSS/DisplayPort were removed from the first experiment; (e) security handling tightened.
- **Exact installed DTB reconstructed (OBSERVED).** Running `boot_a` prefix `8efce55f…3a3b` (recorded read-only at 12:01:28Z). The DTB appended to that image is `bt-fix1.dtb`, 98 509 B, SHA-256 `cca0e95e706f45939e3696840bdde0dbf7dd986f114911b9f2b32efab59fda40` — it already contains UFS `limit-hs-gear = <3>`, the Bluetooth UART13 node + `bluetooth` child (wcn3990, 4 rails, `crnv21.bin`/`crbtfw21.tlv`, `max-speed 3200000`, plain-GIC interrupt, no wake IRQ) and the `hsuart0` alias. `/sys/firmware/fdt` was dumped from the running boot (100 686 B, `7e6b218c…`); it differs from the installed DTB only by 6 kernel boot fixups: `/chosen` `bootargs`, `kaslr-seed`, `linux,initrd-start/end`, `/memory@80000000` `reg` + `ddr_device_type`. No production property was lost or hidden. Saved in `artifacts/displayport/20261121-1640/installed/` with proof in `README.md`.
- **Stage A candidate built from the installed DTB, not from upstream source (OBSERVED).** `tools/displayport/stage_a_dtb.py` edits `bt-fix1.dtb` with libfdt: 6 new nodes (the `typec@1500/connector` subtree), 10 changed properties, 0 removed nodes, no phandle renumbering, all other bytes untouched. Final DTB `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` (99 165 B). Boot image `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` (27 570 176 B) packed by `tools/displayport/build_boot_dtb.py` from `ufs-production-bt4.img`; vmlinuz, initramfs, cmdline and extra_cmdline byte-identical to the running image.
- **Stage A change set (OBSERVED in the diff).** `typec@1500` okay + `vdd-pdphy-supply` (`ldo2`); new `connector` (`usb-c-connector`, dual/dual, self-powered, source PDO `0x26019096`, sink PDO `0x2601912c`, `op-sink-microwatt 15000000`) with `port@0` → DWC3 HS and `port@1` → QMP PHY port@0; `usb-vbus-regulator@1100` okay + 0.5–3 A window; QMP `orientation-switch`; DWC3 `dr_mode="otg"` + `usb-role-switch`. Deliberately absent: `mdss`, `mdss_dp`, `data-lanes`, DP alt mode, FSA4480, i2c4/`qupv3_id_0`.
- **Verification (OBSERVED, offline).** `tools/displayport/verify_stage_a.py`: ALL CHECKS PASS — exact node/property change set, UFS and Bluetooth properties byte-identical, `hsuart0` preserved, MDSS/DP/FSA4480/i2c4 still disabled, connector↔DWC3 and connector↔QMP graph links resolve in both directions, `vdd-pdphy-supply` → PM8150 `ldo2`. Image checks: baseline DTB located by FDT magic + totalsize and SHA-verified; new DTB embedded; vmlinuz/initramfs/cmdline identical; legacy id recomputed; size arithmetic exact.
- **Classification cleanup.** `Rd+Ra` = OBSERVED register `0x1508=0x04` + INFERRED decoding; dock unpowered/no-enumeration = OBSERVED; dock chipset/video technology and "same dock as the LineageOS test" = UNVERIFIED; charging = not demonstrated (`online=0`). Full status in `docs/displayport/current-dock-state.md`.
- **Staging and safety.** Earlier all-in-one draft moved to `artifacts/displayport/20261121-1640/candidate-stage-b-draft/` with a NOT-FOR-FLASHING README. Stage A assets in `candidate-stage-a/`. SSH host key now pinned (`known_hosts.displayport`, `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`), no `StrictHostKeyChecking=no`; offline builds use `--network none` with only the evidence dir and `tools/displayport` mounted. Known issue: a private SSH key was printed in an earlier tool log in this session; it is absent from all reports/artifacts and should be rotated in the next authorised maintenance window.
- **No hardware action.** No `boot_a` write, no reboot, no fastboot, no role switch, no regulator change, no DRM modeset, no persistent change. Fresh preflight at 2026-11-21T12:36:13Z: battery 72 %, 24 °C, hottest zone 38.8 °C, charger `online=0`, Wi-Fi/Bluetooth/UFS healthy (`artifacts/displayport/20261121-1640/preflight-stageA.txt`).
- **Next (needs owner approval).** One Stage A experiment per `docs/displayport/validation-plan.md` §4–§5; Stage B is dependency-gated and not planned for execution. Docs: `current-dock-state.md`, `gm1901-hardware-topology.md`, `kernel-capability-audit.md`, `reference-comparison.md`, `root-cause-analysis.md`, `proposed-fix.md`, `validation-plan.md`, `summary-ru.md`.

## 2026-11-21 19:40 — Phase 4 Stage A executed with owner authorisation: USB-C host + charging VALIDATED; Stage B (DP) next

- **Authorisation and action (OBSERVED).** The owner approved the single Stage A experiment and ran the disruptive snippet himself: `dd` of `ufs-production-stageA.img` (27 570 176 B, SHA-256 `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`) to `/dev/disk/by-partlabel/boot_a`, read-back and one reboot. Pre-write `boot_a` was `8efce55f…3a3b`; the production restore copy `/home/pmos/ufs-production-bt4.img` had been staged and verified. No other partition, no fastboot, no modeset, no role/regulator writes.
- **Stage A result (OBSERVED, new boot ID `ee8bbd5f-068c-47e1-ae10-e387d59aacc1`).** PASS on all criteria: Type-C port registered (`/sys/class/typec/port0` + partner, PD 3.0, `vconn_source=yes`, orientation reverse); `data_role=[host]`, `power_role` currently sink; USB host `xhci-hcd` with hub `1a86:809d` (6 ports) and Ethernet `1a86:5394` (`cdc_ether`, link down because no cable); charging works (battery ≈+0.5 A, 61 %→64 %, charger `online=1`, ~4.54 V); regressions none (`mdss`/`mdss_dp` still disabled, UFS gear 3, Wi-Fi associated, Bluetooth keyboard+mouse reconnected, ext4 rw).
- **TCPM course (OBSERVED, log saved).** DRP toggle → partner Rp detected → sink attach → PD contract 5 V/3 A → VCONN_SWAP → DR_SWAP to host → Discover Identity `35a3:0000.0306` → SVID `0xff01` → DP Alt Mode mode 1 VDO `0x00000c05`. The dock is a **PD source** that powers and charges the phone; `regulator.usb_vbus` stays `disabled`, so the phone never sources VBUS. `partner.type=ama` is the PD product type *Alternate Mode Adapter* (`IDH_PTYPE_AMA`), not an audio accessory.
- **Dock DP capability (OBSERVED).** `/sys/class/typec/port0-partner/port0-partner.0`: `svid=ff01`, `mode=1`, `vdo=0x00000c05`, `active=no`. `active=no` is explained by source: `typec_displayport` needs the connector-side `altmodes/displayport` node (port alt mode) to bind and enter the mode; the Stage A DTB deliberately omitted it. Pin assignments C and D are advertised by the dock; static compatibility with the reference port VDO `0x1c46` gives `0x0c & 0x1c = 0x0c` (C/D), and 2-lane `data-lanes` is valid for both.
- **Installed baseline after Stage A (OBSERVED).** Running DTB = Stage A `e23b31e0…`; `/sys/firmware/fdt` = `808e2946cebde4619102113192a9c9c649d76f471be71b4c32e016cd37515f79`, differing from it only by the 6 kernel boot fixups (`/chosen` bootargs/kaslr/initrd, `/memory` reg + `ddr_device_type`), recorded in `installed/stageA-runtime-vs-dtb-diff.txt`.
- **Stage B design (prepared, not built, not authorised).** Add by libfdt edit of the installed Stage A DTB: FSA4480 on i2c4 `0x42` (GPIO100 state, `mode-switch`, `orientation-switch`), connector `port@2` SBU link, connector `altmodes/displayport` (`svid=0xff01`, `vdo=0x00001c46`), `mdss`/`mdss_dp` `okay` with `data-lanes=<0 1>`. Expected chain: alt mode `active=yes` → `/dev/dri/card0` → `card0-DP-1 connected` → EDID/modes → (separate approval) `modetest` pattern. Kernel, initramfs, cmdline and userspace remain unchanged; only `boot_a` would be written; rollback asset `8efce55f…` is on the device.
- **Docs.** Updated `docs/displayport/`: `current-dock-state.md` (Stage A result), `root-cause-analysis.md` (Blocker A resolved, Blocker B characterised with dock VDO/active=no), `proposed-fix.md` (Stage A record + Stage B design), `validation-plan.md` (Stage A executed record + Stage B gates), `summary-ru.md` (owner report). Raw evidence: `artifacts/displayport/20261121-1640/stageA-*.txt`, `installed/installed-fdt-stageA.fdt`, `stageA-tcpm-log.txt`.
- **Next.** Offline Stage B candidate build + full verification, then a separate owner approval for one `boot_a` write and reboot. No hardware action until that approval.

## 2026-11-21 20:20 — Stage B attempt #1 FAILED (device hung), recovered via fastboot to Stage A

- **Prepared (OBSERVED, offline).** Stage B DTB built by libfdt edit of the installed Stage A DTB: `1752d9ebc1f9f3d5a8ba965dc4dfcfac43ee03487d68a8376e9c8eb5551d5ae5` (99 696 B), adding exactly 8 nodes (FSA4480 on i2c4@0x42 + GPIO100 state, connector port@2 SBU link, connector `altmodes/displayport` svid `ff01` vdo `0x1c46`, mdss/mdss_dp enabled, `data-lanes=<0 1>`), 6 changed properties, 0 removed nodes; Stage A properties, UFS `limit-hs-gear=<3>` and Bluetooth nodes byte-identical. Boot image `c62712c4c4faaed3da26f4b0b01e1c580d8c0b5f6fa2d70165bcf8916c7f25b0` (27 570 176 B) built from the Stage A image with vmlinuz/initramfs/cmdline byte-identical.
- **Executed with the owner's autonomous-reboot permission.** Preflight passed (battery 69 % charging from dock, 40.4 °C, same Stage A boot). `boot_a` pre-write `3b55051b…`; dd + read-back `c62712c4…` verified; reboot.
- **FAILED:** no ICMP/SSH for > 8 minutes after the reboot; Wi-Fi never associated. `CONFIG_PANIC_TIMEOUT=0` (panic hangs) and the DTB has no ramoops/pstore node, so no crash log was preserved. Boot loader later reported active slot `b` (it had switched slots after the failed boots; `misc` bootloader-control area reads as zeros, vendor slot metadata location still unknown).
- **Recovered:** fastboot (serial `37d5a1f7`) → `flash boot_a` of the validated Stage A image (`3b55051b…`, `OKAY`) → `--set-active=a` → `reboot`. Device returned on Wi-Fi: boot ID `1f230acd-e91b-454a-85a3-566f06b2a067`, `slot_suffix=_a`, Stage A state restored (typec/vbus okay, mdss/dp disabled, UFS gear 3, Wi-Fi/BT up, `boot_a` read-back `3b55051b…`).
- **Budget:** 1 failed hardware experiment on the Stage B root cause; one further attempt remains before the mandatory evidence review. Next attempt is planned as a single-variable isolation, written to **slot b** while the validated Stage A stays in slot a (rollback then needs only `fastboot --set-active=a`, no re-flash).
- **Evidence:** `artifacts/displayport/20261121-1640/stageB-failure-record.txt`, `stageB-preflight.txt`, `stageB-flash.txt`, `stageB-recovery-state.txt`, `candidate-stage-b/` (DTB, image, verification, manifest).

## 2026-11-21 20:35 — Owner security correction: SSH key exposure, host-key policy, Phase 4 read-only baseline

- **Security incident (OBSERVED).** The private key `.sshwork/id_ed25519` had been printed into the
  session transcript earlier. Adopted as EXPOSED (`SHA256:1mwXNSl4eKH++kHu5K+L45LcQSaQxBYh7VN9WiFfOSA`,
  comment `gm1901-build`; it is the only `authorized_keys` entry on the device, checked read-only).
- **Host-side remediation executed (no device change).** Scanned the workspace: two duplicate private
  key copies existed inside the evidence tree (`artifacts/phase3-install-run/20261120-220141/`,
  `artifacts/pmos/2026-11-20/ssh/`). Both were moved to `.sshwork/exposed-20261121/` (one file needed an
  ACL grant because it was read-only); `artifacts/` now scans clean for private-key material. No key
  material is referenced by any `SHA256SUMS` or report.
- **Host-key policy.** Pinned `known_hosts.displayport` entry verified:
  `10.187.1.109 ssh-ed25519`, fingerprint `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`. All
  device access uses `-o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.displayport`;
  `StrictHostKeyChecking=no`/`UserKnownHostsFile=NUL` are banned. `tools/wifi/run-authorized.ps1` was the
  last script using them and now takes a `-KnownHosts` parameter with strict verification.
- **Rotation plan written:** `docs/security/ssh-key-rotation.md` — new key generated offline, authorized,
  **independently verified**, and only then is the old key revoked; rollback via `authorized_keys` backup.
  **Device SSH authentication is unchanged**; executing the rotation needs separate owner authorization.
- **Phase 4 read-only re-check (OBSERVED 15:40 UTC, boot `1f230acd-…`).** Dock enumerated: USB2 hub
  `1a86:809d`, Ethernet `1a86:5394` (`cdc_ether`), `data_role=[host]`; PD discovery complete
  (`35a3:0000.0306`, SVID `0xff01`, mode VDO `0x00000c05`); partner alt mode `active=no`;
  `connector/altmodes` absent in the installed DTB; `mdss`/`mdss_dp` disabled; `/dev/dri` empty; no DRM.
  At that instant the phone was the PD **source** (`power_role=[source]`, `charger online=0`, battery
  discharging 72 %), i.e. it was powering the dock — a dock-state condition, not a kernel blocker.
  Evidence: `artifacts/displayport/20261121-1640/phase4-readonly-snapshot-20261121T1540Z.txt`.
- **Complete semantic FDT comparison** written to `docs/displayport/fdt-semantic-comparison.md`:
  production `cca0e95e…` -> Stage A `e23b31e0…` (+6 nodes, 10 changed props), Stage A -> B1 typec-only
  `287a1e4d…` (+8 nodes, 3 props), Stage A -> B2 display-only `d6dc862c…` (0 nodes, 3 props), Stage A ->
  B-full `1752d9eb…` (+8 nodes, 6 props). UFS node byte-identical to production (gear 3) and Bluetooth
  nodes byte-identical in every candidate; no phandle renumbering (all edits by libfdt).
- **No hardware action taken** in this turn: no write, flash, slot change, USB-role/regulator change,
  driver rebind or DRM modeset. Stage B1/B2 remain offline candidates awaiting explicit authorization;
  the previous autonomous-reboot permission is treated as no longer in effect for new hardware steps.
- **Next (safest):** with owner consent, a clean dock replug and one fresh read-only snapshot to confirm
  stable PD/enumeration; any image test requires a new explicit authorization plus a pre-stated
  risk/rollback decision (validated Stage A remains in `boot_a`, candidate would go to `boot_b`).

## 2026-11-21 21:01–21:04 local (16:01–16:04Z) — Dock reconnected: read-only capture, PD handshake unstable

- **No hardware action** (read-only SSH only); no reboot, flash, slot change, USB role/regulator write,
  driver rebind or DRM modeset.
- Owner replugged the dock. Read-only observations: at t≈2432 s the dock briefly enumerated (USB2 hub
  `1a86:809d`, Ethernet `1a86:5394`, `cdc_ether eth0`), then the whole USB tree dropped ~3.7 s later.
  TCPM then logged `PD RX header 0x1181` → **`Data role mismatch, initiating error recovery`** →
  `ERROR_RECOVERY → PORT_RESET → SRC_UNATTACHED` (kernel check: both ends report the same data role).
- Settled state (16:02–16:04Z): dock supplies VBUS (charger online=1, 4.54 V; battery Charging +0.64 A at
  68 %) but no PD identity (`partner.type=not_dfp`, `supports_usb_power_delivery=no`), no alt-mode object,
  `vconn_source=no`; `a600000.usb-role-switch: role=device`, `usb0` gadget DOWN (configfs `g1`) — the phone
  is a **USB device**, no xHCI host, no USB enumeration; no DRM (`mdss`/`mdss_dp` still disabled).
- Interpretation: cable/hub/Ethernet path is electrically fine (it worked briefly); the dock's PD
  controller does not complete the handshake and spins TCPM error recovery. This is a dock-state blocker
  for any DP test, independent of the DT gaps previously identified.
- Evidence: `artifacts/displayport/20261121-1640/phase4-readonly-snapshot-20261121T1601Z.txt`,
  `phase4-dock-poll-20261121T1603Z.txt`, `phase4-usb-role-state-20261121T1604Z.txt`;
  `docs/displayport/current-dock-state.md` §7.
- Next (owner-side, no kernel change): fully power-cycle the dock (unplug its own power source if present,
  keep the phone disconnected ≥30 s; optionally another USB-C cable / flipped connector), then one fresh
  read-only snapshot. Stage B candidates remain offline-only pending explicit authorization.

## 2026-11-21 21:17–21:19 local (16:17–16:19Z) — Second dock: stable Type-C/PD/USB3 + DP adapter, still no DP mode

- **No hardware action** (read-only SSH). Owner attached a different, bus-powered USB-C "Digital AV Adapter".
- Stable over 60 s: PD `SRC_READY` (phone = source, 5 V/1.5 A requested; `usb_vbus` enabled, 3 A limit),
  partner `ama` identity `057e:2003.0001`, USB3.1 hub `05e3:0626` @ 5000 Mb/s, USB2.1 hub, adapter
  control function `343c:0000` "USB Type-C Digital AV Adapter", `data_role=[host]`, xHCI host present;
  battery discharging ≈ −0.45 A (dock is phone-powered).
- DP alt mode partner object: `svid=ff01`, `mode=1`, `vdo=0x00000c05`, **`active=no`**; typec bus driver
  `typec_displayport` is loaded but `port0-partner.0` shows `driver=none` — the driver needs a
  connector-side alt-mode node, which the installed Stage A DTB does not have.
- No DRM: `/dev/dri` empty, `mdss`/`mdss_dp` disabled. VDO decode (INFERRED): dock plug pins C,D; planned
  connector VDO `0x1c46` gives C,D,E → intersection C,D, so 2-lane DP is compatible (pin D keeps USB3).
- Bluetooth side observation: hci0 `UP RUNNING`, QCA firmware setup completed; no HID devices connected at
  this instant (keyboard/mouse powered off) — separate workstream, not affected.
- Evidence: `phase4-readonly-snapshot-second-dock-20261121T1617Z.txt`,
  `phase4-second-dock-detail-20261121T1618Z.txt`, `phase4-bt-state-20261121T1620Z.txt`;
  `docs/displayport/current-dock-state.md` §8.
- **Next needs explicit owner authorization** (point 7): one isolation experiment — Stage B1 (Type-C-only,
  offline DTB `287a1e4d…`, image `ac830ad5…`) written to `boot_b`, `--set-active=b`, reboot; expected
  `port0-partner.0 active=yes` with TCPM Enter Mode ACK and no hang; validated Stage A stays in `boot_a`.

## 2026-11-21 21:39 local — CRITICAL policy: Android slot B is preserved; Linux tests are slot-A only

- **Owner decision (effective immediately):** slot B is the original Android recovery/boot environment
  and is **not available for Linux experiments**. Linux development and every future USB-C/Type-C/
  DisplayPort/DRM-KMS image targets **slot A only**.
- **Prohibitions now in force:** never flash, erase, format, repurpose or overwrite any `_b` partition
  (`boot_b`, `dtbo_b`, `vbmeta_b`, `system_b`, `vendor_b`, `modem_b`, `dsp_b`, `bluetooth_b`, others);
  never switch slots (`set_active b`/`--set-active=b`/bootctl slot switch) or change A/B slot metadata,
  bootloader retry counters, AVB metadata or partition layouts without a separate explicit owner request;
  slot B is never a test/rollback/staging target; preserve shared `persist`, `fsg`, `modemst1/2` and all
  firmware/calibration partitions.
- **Verified slot-B material (OBSERVED).** Phase-0 backups at `artifacts/device/2026-11-20-slot-b/`
  (manifest added): `boot_b.img` 100 663 296 B `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d`,
  `dtbo_b.img` 25 165 824 B `9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75`,
  `vbmeta_b.img` 65 536 B `b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe`
  (original slot-A images also backed up: `boot_a` `d90e1de4…`, `dtbo_a` `4e03b331…`, `vbmeta_a` `90973d2b…`).
  A read-only device re-check (16:41 UTC) read back **the same three hashes** from
  `/dev/disk/by-partlabel/{boot_b,dtbo_b,vbmeta_b}` → slot-B boot partitions are byte-identical to the
  Phase-0 originals. Evidence: `slot-b-integrity-check-20261121T1642Z.txt`,
  `slot-b-partition-inventory-20261121T1640Z.txt`.
- **Inventory (read-only):** `boot_b` 100 663 296 B, `dtbo_b` 25 165 824 B, `vbmeta_b` 65 536 B,
  `system_b` 3 640 655 872 B, `vendor_b` 1 073 741 824 B, `odm_b` 104 857 600 B, `modem_b` 314 572 800 B,
  `dsp_b` 67 108 864 B, `bluetooth_b` 1 048 576 B, `abl_b` 8 388 608 B, `xbl_b` 3 670 016 B, plus the other
  `*_b` partitions. Only boot/dtbo/vbmeta have byte-exact local backups; the rest were never written.
- **Distinctions recorded:** slot-B partitions are preserved (OBSERVED); Android bootability is
  **UNVERIFIED** — shared `userdata` already holds the pmOS GPT image, so do not claim Android works and
  never boot Android against `/data`; slot B is protected from all further Linux experiments (POLICY).
- **Write audit:** project writes so far are `erase dtbo_a`, `flash boot_a` (install + one recovery),
  `flash userdata`, `set_active a` (historical, before this rule). **No `_b` partition was ever written.**
- **Documents updated:** `AGENTS.md` (new mandatory section), `ONEPLUS7-LINUX-PLAN.md` (new policy
  section with hashes), `docs/slot-b-preservation.md` (canonical policy + verification commands),
  `docs/displayport/proposed-fix.md` and `validation-plan.md` (deployment/rollback now slot-A-only),
  `docs/displayport/current-dock-state.md`, `candidate-stage-b/manifest-stageB1.json`.
- **Superseded:** the earlier plan to stage the Stage B isolation candidate in `boot_b` is **withdrawn**.
  Any future candidate test would write `boot_a` only and needs a separate explicit authorization;
  rollback = authorized re-flash of the validated Stage A image (`3b55051b…`), never a slot switch.
- **No hardware action taken** by this correction: no flash, reboot, slot switch or partition write.
  Offline DisplayPort analysis/builds continue normally.

## 2026-11-21 21:50–21:54 local (16:50–16:54Z) — xfce4 installed; pmOS trigger auto-reflashed boot_a with stock DTB

- **Owner request:** "установи xfce4 и все обязательные зависимости". Executed:
  `sudo apk update` + `sudo apk add --no-interactive xfce4`. Result: APK exit 0, 388 → **609 packages**
  (`OK: 968.6 MiB in 609 packages`), `xfce4`, `xfce4-session`, `xfwm4`, `thunar`, `xfce4-panel` present,
  `/usr/sbin/startxfce4` and `/usr/share/xsessions/xfce.desktop` installed, disk 1.6 GiB used / 207 GiB free.
  No X server or display manager was pulled in (GUI cannot start yet: no `/dev/dri`, only `/dev/fb0`).
- **Unrequested side effect (OBSERVED):** the same apk transaction ran the `postmarketos-mkinitfs` trigger;
  `boot-deploy` rebuilt the boot image from the **packaged stock DTB** and flashed it to `boot_a`
  (log: `==> Flashing boot image`, `Flashing boot.img to 'boot_a'`, 27 566 080 bytes copied at 16:51:39Z).
  New `boot_a` image = `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9`
  (= `/boot/boot.img`), DTB inside = `8bcbe47d60a2f07299cb891699c492d01a80c73bbe34acc0d342ffef85f55e6a`
  (98 028 B, packaged stock). This was **not authorised** as a boot-image change.
- **Impact (offline semantic diff):** stock DTB has **no `limit-hs-gear = <3>`** (UFS HS-G4 risk returns),
  **no Bluetooth fix** (`geniqup@cc0000`/`serial@c8c000` disabled, `hsuart0` alias missing, `bluetooth`
  node absent), and none of the Stage A Type-C additions. Running system is unaffected (boot ID unchanged,
  Stage A image still in RAM), but a reboot would boot the stock-DTB image.
- **Rollback assets verified on device:** `ufs-production-stageA.img` `3b55051b…` (27 570 176 B),
  `ufs-production-bt4.img` `8efce55f…`, `boot_a-rollback.img` `470b3301…` — all intact.
- **No hardware action taken beyond the requested package install:** no reboot, no slot switch, no slot-B
  access. Restore of `boot_a` and any prevention write are pending explicit owner authorisation.
- **Documents:** `docs/xfce-install-record.md` (install record, side effect, mitigation options, evidence
  hashes); evidence under `artifacts/xfce/` (+ `SHA256SUMS`).

## 2026-11-21 22:02–22:05 local (17:02–17:05Z) — AUTHORIZED RECOVERY: boot_a restored to Stage A; boot-deploy DTB source corrected

- **Authorization:** owner "CRITICAL RECOVERY AUTHORIZATION" (verify Stage A image, preflight, audit
  mkinitfs/boot-deploy DT source, correct the DT source with backup, restore only boot_a, read back and
  verify, prepare durable prevention). No reboot, no slot B, no userdata/dtbo/vbmeta/modem/firmware
  changes, no package installs, no kernel/USB-C/DP/Wi-Fi/BT config changes, one boot-partition write only.
- **Preflight (all PASS):** `model=OnePlus 7`, `compatible=oneplus,guacamoleb oneplus,oneplus7 qcom,sm8150`,
  cmdline `androidboot.serialno=37d5a1f7`, `androidboot.slot_suffix=_a`; Wi-Fi `10.187.1.109`, LAN ping OK;
  battery 61 % Discharging, 24.0 °C, max zone 42.4 °C. `/home/pmos/ufs-production-stageA.img` 27 570 176 B
  SHA-256 `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` (exact expected) and its
  embedded DTB at offset 17 002 279 = 99 165 B `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479`.
  Pre-write `boot_a` image region (27 566 080 B) was the unintended stock-DTB image `220cb07f…`.
- **Audit (OBSERVED):** `postmarketos-mkinitfs` 2.12.2-r0, `boot-deploy` 0.25.0-r0; deviceinfo
  `/usr/share/deviceinfo/deviceinfo` → `device-oneplus-guacamoleb` (pkg `device-oneplus-guacamoleb-1-r1`);
  `deviceinfo_dtb="qcom/sm8150-oneplus-guacamoleb"`, `append_dtb=true`, `flash_kernel_on_update=true`;
  `find_dtb()` resolves the source as **`/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb`**; flashing target is
  `findfs PARTLABEL=boot$(ab_get_slot)` and `dd` (log: "Flashing boot.img to 'boot_a'"). DTB file owned by
  `linux-postmarketos-qcom-sm8150-7.0.0-r3`.
- **DT source correction (authorized):** backed up stock file to
  `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb.stock-20261121T1704Z` (98 028 B `8bcbe47d…`, also fetched
  locally); installed the verified Stage A DTB to the source path (99 165 B `e23b31e0…`, root:root 644).
- **boot_a restore (single write):** `dd if=/home/pmos/ufs-production-stageA.img of=/dev/disk/by-partlabel/boot_a
  bs=1M conv=fsync` + `sync`; 27 570 176 bytes at 208.2 MB/s. **Read-back** `head -c 27570176` →
  `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` — exact match.
- **State after:** boot image = validated Stage A; DT source = Stage A DTB; running system unchanged (same
  boot ID, uptime continues); no reboot; slot B/userdata/dtbo/vbmeta/modem/firmware untouched.
- **Prepared (NOT applied) prevention:** operational post-apk verification checklist; verify-only apk commit
  hook design; local override package design; rejected: trigger override, immutable-file attribute, automatic
  reflashing. Any future controlled test of mkinitfs/boot-deploy that may write a boot partition needs separate
  approval. Full record: `docs/recovery-2026-11-21-boot-a.md`; evidence `artifacts/recovery-20261121/`.

## 2026-11-21 22:12–22:25 local (17:12–17:25Z) — Boot-deployment safety investigation (no device changes)

- **Scope:** make ordinary apk/mkinitfs/boot-deploy operations unable to silently flash boot_a/boot_b,
  preserve the verified Stage A DTB across kernel updates, enable offline build/staging, and keep every
  boot-partition write behind explicit owner authorization. Read-only device audit; isolated container
  simulation only. No install, reboot, flash or hardware experiment.
- **Chain (OBSERVED):** apk trigger `postmarketos-mkinitfs` (scripts.tar.gz) → plain `mkinitfs` →
  `/usr/share/mkinitfs-triggers/boot-deploy` → `/usr/bin/boot-deploy` → `flash_updated_boot_parts`;
  first line of that function gates on `deviceinfo_flash_kernel_on_update == true`; target slot comes from
  `ab_get_slot()` (`androidboot.slot_suffix` in `/proc/cmdline`) → `findfs PARTLABEL=boot$suffix` → `dd`.
- **Trigger vs hook order (apk-tools v3.0.10 `src/commit.c`):** pre-commit hook (L476) → package
  install/scripts → **triggers (L504)** → post-commit hook (L509). A post-commit verification hook cannot
  prevent the flash; a pre-commit hook would abort the whole transaction. `apk(8)` confirms
  `/etc/apk/commit_hooks.d` / `/lib/apk/commit_hooks.d` semantics and `--commit-hooks`/`--scripts`.
- **Supported control point (OBSERVED):** `boot-deploy`'s `source_deviceinfo()` uses
  `/usr/share/misc/source_deviceinfo`, which sources `/usr/share/deviceinfo/deviceinfo` and then
  **`/etc/deviceinfo`** (override, currently absent, no package owner). `mkinitfs` also supports
  `-no-bootdeploy`.
- **Recommended mechanism (verified in isolation):** `/etc/deviceinfo` with
  `deviceinfo_flash_kernel_on_update="false"` and `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"`,
  plus verified Stage A DTB at `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb` (non-package path;
  kernel updates only rewrite `/boot/dtbs/qcom/…`). This disables partition writes during ordinary apk
  operations and preserves the Stage A DTB without touching a package-owned file.
- **Simulation (actual installed scripts, container `--network none`):** flag=true+_a → fake boot_a
  overwritten (reproduces incident), boot_b untouched; flag=false+_a → no writes; flag=true+_b → fake
  boot_b overwritten (danger demonstrated); flag=false+_b → no writes. `/etc/deviceinfo` override test
  through real `source_deviceinfo`: flag=false + custom DTB path — PASS. `find_dtb` resolves
  `stage-a/…` to the protected DTB (`e23b31e0…`), `qcom/…` to the package path (`8bcbe47d…`).
- **Offline staging (new tool `tools/boot-policy/stage_boot_image.py`):** from the stock-DTB
  boot-deploy-generated image (`220cb07f…`) + verified Stage A DTB it reproduced the validated Stage A
  image **bit for bit** (`3b55051b…`, 27 570 176 B; cmdline/kernel-prefix/ramdisk identical, embedded DTB
  `e23b31e0…`); `device_write: none`.
- **Device state:** unchanged — no writes; `boot_a` = `3b55051b…`, DTB source = `e23b31e0…`,
  `/etc/deviceinfo` absent, same boot ID. **Automatic flashing is still enabled on the device** until the
  policy above is applied (separate authorization required); do not run package operations casually.
- **Documents:** `docs/boot-deployment-policy.md` (mechanism, exact config, risks, controlled deployment
  plan); evidence `artifacts/boot-policy/` (audits, apk sources, simulation results, offline candidate).

## 2026-11-21 22:27 local (17:27Z) — Phase 1 boot-deploy safety policy APPLIED (authorized)

- **Authorization:** owner message "Authorization — Apply Boot-Deploy Safety Policy Only", Phase 1 only.
- **Preflight (all PASS):** OnePlus 7 / `oneplus,guacamoleb`, serial `37d5a1f7`, slot `_a`, Wi-Fi
  `10.187.1.109` OK, battery 54 % / 24 °C, `boot_a` image prefix `3b55051b…`, `boot_b` full partition
  `09f1d4fe…`, Stage A DTB source `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` = `e23b31e0…`;
  target paths absent; audited file hashes unchanged (`source_deviceinfo` `debf1c4c…`, functions
  `016eb727…`, `/usr/bin/boot-deploy` `5457efb1…`, deviceinfo `88657591…`).
- **Applied (OBSERVED):** created `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb` (99 165 B,
  `e23b31e0…`, root:root 0644, no apk owner); created `/etc/deviceinfo` (93 B,
  `38f45d3c30ee89e3ef72acf8890533a4ef6d762577658af202d0470cae914ec1`, root:root 0644, no apk owner)
  containing exactly `deviceinfo_flash_kernel_on_update="false"` and
  `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"`; written via verified temp file + sudo copy
  (not via any package/mkinitfs/boot-deploy run).
- **Validation (OBSERVED):** real installed `source_deviceinfo` (as root) yields `effective_flash=false`,
  `effective_dtb=stage-a/sm8150-oneplus-guacamoleb`, `arch=aarch64`, `append_dtb=true`; real installed
  `find_dtb()` returns the protected Stage A DTB; installed `boot-deploy` guard line 960 unchanged.
- **No boot-partition change:** `boot_a` image prefix `3b55051b…` (unchanged), `boot_b` full-partition
  `09f1d4fe…` (unchanged); `/boot/boot.img`, `initramfs`, `vmlinuz`, `linux.efi`,
  `/boot/sm8150-oneplus-guacamoleb.dtb` unchanged; no `apk`/`mkinitfs`/`boot-deploy`/`dd`/slot/reboot
  action; same boot ID, slot `_a`.
- **Effect:** automatic flashing is now disabled by supported configuration in the installed
  `boot-deploy 0.25.0-r0`; future mkinitfs/boot-deploy runs rebuild `/boot` with the Stage A DTB but
  return before any `findfs`/`dd`. Slot B is not reachable by automatic deployment.
- **Docs:** `docs/boot-deployment-policy.md` §8 (applied state), `docs/xfce-install-record.md` cross-ref.
  Evidence: `artifacts/boot-policy/phase1/` (+ `SHA256SUMS`), `artifacts/boot-policy/SHA256SUMS`.
- **Not authorized / not done:** Phase 2 (controlled package-update test), any `apk`/`mkinitfs`/
  `boot-deploy` execution, boot-partition writes, slot changes, reboot, Xorg/desktop packages,
  USB-C/DisplayPort experiments.

## 2026-11-21 22:31 local (17:31Z) — Phase 2 controlled package-update test PASSED (automatic flashing blocked)

- **Authorised single transaction:** `sudo apk fix --no-interactive postmarketos-mkinitfs` → exit 0,
  `(1/1) Reinstalling postmarketos-mkinitfs (2.12.2-r0)`; 609 packages / 968.6 MiB unchanged (no other
  installs/upgrades); no reboot, no slot change, no manual boot-partition write.
- **Trigger chain observed:** mkinitfs trigger → mkinitfs → boot-deploy;
  `==> kernel: appending device-tree stage-a/sm8150-oneplus-guacamoleb`; installed `/boot/initramfs`,
  `/boot/sm8150-oneplus-guacamoleb.dtb`, `/boot/boot.img`; **no `Flashing boot image` line** — the
  `deviceinfo_flash_kernel_on_update="false"` gate returned before any `findfs`/`dd`.
- **Boot partitions unchanged:** `boot_a` image prefix `3b55051b…9586c`; `boot_b` full partition
  `09f1d4fe…2c612d`. Policy files unchanged (`/etc/deviceinfo 38f45d3c…`, protected DTB `e23b31e0…`).
- **Staged artifacts only:** `/boot/boot.img` 27 561 984 B `7883d0fa…` with appended DTB `e23b31e0…`
  (Stage A, verified offline; cmdline preserved), `/boot/initramfs` 10 455 580 B `cc516cd5…`;
  `/boot/vmlinuz`/`linux.efi` unchanged. Nothing deployed to a boot partition.
- **System:** same boot ID `1f230acd-…`, uptime continuous, slot `_a`.
- **Meaning:** Phase 1 policy works end-to-end for the apk → mkinitfs → boot-deploy path; automatic
  deployment is disabled in the installed boot-deploy version. Kernel/DT updates are staged in `/boot`
  and can be turned into a deployable candidate offline (or deployed only after explicit authorisation).
- **Not done / not authorised:** deployment of the staged image, reboot/boot test, any boot-partition
  write, Xorg/desktop packages, USB-C/DisplayPort experiments.
- **Docs/evidence:** `docs/boot-deployment-policy.md` §7.1; `artifacts/boot-policy/phase2/`.

## 2026-11-21 22:33–22:45 local (17:33–17:45Z) — Internal-display (fbdev) investigation for XFCE on the phone screen

- **Priority change (owner):** bring XFCE up on the built-in 1080x2340 DSI screen
  first, then resume USB-C DisplayPort; existing DP work preserved.
- **Mode:** read-only only. No packages installed, no Xorg started, no test
  pattern written, no device configuration changed, no reboot/flash/slot change.
- **Framebuffer (OBSERVED):** `/proc/fb` = `0 simple` (legacy simplefb, no DRM);
  `/dev/fb0` 1080x2340x32, stride 4320, `blank=0`, fbcon bound (`vtcon1`), active
  VT tty1; `/chosen/framebuffer@9c000000` (`simple-framebuffer`, `a8r8g8b8`,
  reg 0x9c000000 + 0x9a3f80, width 1080, height 2340, stride 4320,
  `stdout-path=display0`); driver bound to `simple-framebuffer`; dmesg confirms
  `Console: switching to colour frame buffer device` and `fb0: simplefb registered!`.
  Read-only 64 KiB fb sample is non-zero (pixels present). No
  `/sys/class/backlight` device (brightness fixed by bootloader; Android uses DCS
  commands).
- **Display DT (OBSERVED):** `display-subsystem@ae00000`, DP controller,
  `dsi@ae94000`/`ae96000`, `phy@ae94400`/`ae96400` all `disabled`; no panel or
  backlight nodes. Kernel config has `CONFIG_DRM_MSM{,_DSI,_DP,_DPU}=y`,
  `CONFIG_FB_SIMPLE=y`, but **`# CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01 is not set`**
  (panel driver exists in the tree, not built).
- **Android comparison (OBSERVED archived DT/DTBO):** Android base FDT enables
  downstream `qcom,sde-kms` MDSS; DTBO fragment@34 provides
  `qcom,mdss_dsi_samsung_s6e3fc2x01_cmd` (Samsung S6E3FC2X01, DSI cmd mode,
  24 bpp, 1080x2340@60, DSC, `bl_ctrl_dcs` brightness, reset/te/poc GPIOs, panel
  supplies) and fragment@35 the display node; ABL selects it via
  `msm_drm.dsi_display0=dsi_samsung_s6e3fc2x01_cmd_display:`.
- **Xorg/fbdev feasibility:** `xf86-video-fbdev` uses `/dev/fb0` without DRM/KMS;
  XFCE 4.20 already installed, but Xorg/xinit/fbdev/input drivers are not;
  `dbus-x11`, `elogind`, `iceauth`, xfkeyboard-config present. Simulated minimal
  set `xorg-server xf86-video-fbdev xf86-input-libinput xinit` = 17 packages
  (+9.8 MiB) incl. `xauth`, fonts, `xkbcomp`, `postmarketos-base-ui-x11` (meta,
  no files); `xterm` = 3 packages (libxpm, libxaw, xterm).
- **Boot-deploy safety gate (OBSERVED):** `/etc/deviceinfo` present with
  `deviceinfo_flash_kernel_on_update="false"`; protected Stage A DTB
  `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb` = `e23b31e0…2479`; boot-deploy
  0.25.0-r0 guard line present; slot `_a`; `boot_a` prefix `3b55051b…9586c`;
  `boot_b` `09f1d4fe…2c612d` — both unchanged.
- **Prepared (NOT executed, awaiting owner approval):** install the minimal Xorg
  set; start Xorg with fbdev on VT7 as root using a `/tmp` config; first test =
  xterm window, then `xinit startxfce4`; stop with `pkill`/`chvt 1`; no display
  manager, no autostart, no persistent config. Full commands, risks and fallback
  analysis: `docs/internal-display-fbdev.md`.
- **Task 5 conclusion:** fbdev does not require internal DRM/DSI. Enabling
  internal DSI would need a kernel rebuild (panel driver symbol currently unset)
  plus DT panel/backlight enablement; enabling MDSS/DPU is shared with the DP
  work and would help DP, but it is not required for the first XFCE-on-screen
  milestone.
- **Evidence:** `artifacts/internal-display/` (device checks, safety gate,
  session prerequisites, decompiled Stage A DTS, package metadata).

## 2026-11-21 23:15 local (18:15Z) — Xorg/fbdev test attempt 1 stopped at preflight (battery 3%)

- Owner authorised the internal-display test. Preflight found the device had
  **rebooted since 17:43Z** (`boot_id` now `c8ac0c68-4c2f-4f72-905c-d724dd38a374`,
  uptime ~8 min; not issued by this session) and the battery was **3 % (Charging,
  0.65 A, 3.996 V, charger online)**.
- Per the power-check stop rule and to avoid a power loss during package writes,
  **nothing was installed, no Xorg was started, no pixels were written**.
- Read-only re-verification: slot `_a`, `boot_a` `3b55051b…9586c`, `boot_b`
  `09f1d4fe…2c612d`, `/etc/deviceinfo` + protected DTB `e23b31e0…2479` intact,
  `/boot` staged files unchanged (`boot.img 7883d0fa…`, `initramfs cc516cd5…`),
  `ext4 errors_count=0`, framebuffer still `simple` 1080x2340, package count 609
  (no Xorg packages), Wi-Fi SSH up.
- Resume when battery >= 30 % (prefer >= 50 %); owner to confirm the reboot was
  intentional and ideally report what the internal screen showed at boot (a live
  boot console would confirm the simplefb scanout without writing anything).
- Evidence: `artifacts/internal-display/test/preflight.txt`,
  `post-reboot-state.txt`.

## 2026-11-22 02:10–02:12 local (2026-11-21 19:48–19:49Z test; 02:10Z report) — Internal fbdev test FAILED: panel image is frozen

- **Authorised minimal test performed** (owner: "разрешаю тест"): installed
  `xorg-server 21.1.26-r0`, `xf86-video-fbdev 0.5.0-r6`,
  `xf86-input-libinput 1.5.0-r0`, `xinit 1.4.4-r0`, `xterm 412-r0` (20 packages,
  exit 0, 629 packages, +11.3 MiB). No mkinitfs/boot-deploy/flash lines;
  `boot_a` `3b55051b…9586c` and `boot_b` `09f1d4fe…2c612d` unchanged.
- **Xorg/fbdev started correctly on VT7** (`/tmp/xorg-fbdev.conf`: fbdev,
  `/dev/fb0`, 1080x2340, depth 24): Xorg log shows FBDEV `/dev/fb0`, hardware
  `simple` 9871 kB, shadow framebuffer, mode `current` 1080x2340, GLX swrast,
  libinput; Xorg/xinit/xterm running, VT7 active; `fb0.blank=0`.
- **Framebuffer memory was written**: 642 081 non-zero bytes immediately after
  start; after rollback the console redraw left 2 969 775 non-zero bytes.
- **Owner report: screen did not change** ("На экране, без изменений"), current
  state "Застывший текст консоли, не меняется".
- **Rollback:** killed xterm/Xorg, `chvt 1`, VT1 active, no X processes; same
  boot ID, battery charged to 78 % (charger connected), SSH/Wi-Fi intact.
- **Root cause (INFERRED, strong evidence):** simplefb is a frozen
  bootloader/early-boot frame; the command-mode DSI pipeline is not refreshed
  after handoff, so writes to `/dev/fb0` (Xorg and fbcon) never become visible.
  DRM-less fbdev is **not** a viable path to the internal screen.
- **Required next:** internal DRM/DSI enablement — kernel rebuild with
  `CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01` (upstream driver exists; compatible
  `samsung,s6e3fc2x01-ams641rw`; supplies vddio/vci/poc; reset GPIO; DCS
  backlight) plus DT enablement of MDSS/DPU/DSI0/PHY and the panel node on the
  verified Stage A baseline; offline build/staging only first. Enabling
  MDSS/DPU also benefits the DP work. Requires separate authorisation (kernel +
  new `boot_a` image + boot test; Stage A rollback preserved).
- **Incident note:** during the long charge wait the device had rebooted
  unexpectedly (boot_id `c8ac0c68…`, boot ~18:08Z, `androidboot.startupmode=dc_charger`,
  battery 3–4 % at boot, no pstore, ext4 errors 0, boot partitions unchanged) —
  most consistent with battery depletion then charger-booted; documented, not
  caused by this test. Owner confirmed the reboot was not intentional.
- **Docs/evidence:** `docs/internal-display-fbdev.md` §10–11;
  `artifacts/internal-display/test/` (install, Xorg logs, fb hashes, owner
  observations, RESULT-fbdev-failed.txt, rollback).

## 2026-11-22 12:15 local (07:15Z) — Reference check: how other OnePlus 7 ports solved the built-in display

- Owner asked to check `regueiroangel/oneplus7-postmarketos` (our port) and
  `TheDankMan94/oneplus7pro-postmarketos`.
- **regueiroangel (OnePlus 7): display NOT solved.** Headless server bring-up;
  README lists display/touch "not tested / not configured"; DTS patch keeps
  the bootloader `simple-framebuffer` and disables the touchscreen; no
  MDSS/DSI/panel/DRM implementation anywhere in the repo. Confirms our baseline.
- **TheDankMan94 (OnePlus 7 Pro): display SOLVED** by kernel patch
  `0004-drm-msm-enable-native-guacamole-dsc-panel.patch`:
  * documents the exact frozen-simplefb mechanism we observed (command-mode
    panel GRAM updates only via DPU/DCS triggers after handoff);
  * DTS: remove simplefb chosen/reserved-memory; enable `mdss`, `mdss_mdp`,
    `mdss_dsi0`, `mdss_dsi0_phy`; panel node with `samsung,oneplus-dsc`,
    vddio `vreg_l14a_1p8`, AVDD fixed regulator on GPIO130, reset GPIO6,
    TE GPIO8 (`mdp_vsync`), 4 data lanes;
  * new generated `panel-samsung-oneplus-dsc` driver (command-mode DCS, DSC
    PPS, DCS backlight) + Kconfig/Makefile;
  * MSM DSI host fix for 2 DSC slices per packet (`dsc_slice_per_pkt`);
  * `CONFIG_DRM_PANEL_SAMSUNG_ONEPLUS_DSC=y`.
- **Guacamoleb delta:** our panel is S6E3FC2X01 1080x2340 command-mode **without
  DSC**, reset GPIO6, TE GPIO8, POC GPIO130, supplies vddio + lab/ibb (PM8150L
  AMOLED block, `qcom,pm8150l@5/qcom,amoled`). Their driver/timings cannot be
  copied directly. Upstream `panel-samsung-s6e3fc2x01.c` exists but targets the
  OnePlus 6T (SDM845; vddio/vci/poc, TE GPIO10, video-burst) — candidate only.
- **Revised plan (offline, needs authorisation later):** generate a guacamoleb
  panel driver from the archived vendor DTBO with
  `linux-mdss-dsi-panel-driver-generator` (or adapt the 6T driver), add Stage-A
  DT nodes for MDSS/DPU/DSI0/PHY + panel rails, enable the panel driver in the
  kernel, build/stage offline, verify FDT/image, then a separately authorised
  boot test. Enabling MDSS/DPU also benefits USB-C DP; DP alt mode remains
  separate work.
- Reference files saved: `artifacts/reference-ports/`; analysis:
  `docs/reference-ports/oneplus7-display-solutions.md`,
  `docs/internal-display-fbdev.md` §12.
- No device changes, packages, flashes or reboots in this step.

## 2026-11-22 13:05 local (08:05Z) — Offline DRM/DSI internal-panel candidate built

- Reference comparison done earlier: the OnePlus 7 port (regueiroangel) is
  headless; the OnePlus 7 Pro port (TheDankMan94) solves the same frozen-simplefb
  problem with the MSM DPU/DSI stack + a generated panel driver.
- Generated a guacamoleb panel driver from the archived vendor DTBO with
  `linux-mdss-dsi-panel-driver-generator` (`dtbo-entry-1.dtb` ->
  samsung_s6e3fc2x01_cmd). Adapted it:
  * command-mode DSI flags (`MIPI_DSI_MODE_LPM | NO_EOT_PACKET |
    CLOCK_NON_CONTINUOUS`; no `MIPI_DSI_MODE_VIDEO_BURST` — the generator's
    video flag would prevent DCS updates on this command-mode panel);
  * supplies `vddio` + fixed `poc` on TLMM GPIO130 (vendor `platform-poc-gpio`),
    reset GPIO6 active low, 4 lanes, DCS backlight max 1023;
  * unique compatible `oneplus,guacamoleb-panel`; 7.0 `drm_panel_add/remove`
    API; built-in Kconfig symbol
    `CONFIG_DRM_PANEL_SAMSUNG_S6E3FC2X01_GUACAMOLEB=y`.
- Kernel source/tag: `gitlab.nura.eco/soc/qualcomm-sm8150/linux`
  `v7.0.0-sm8150` (commit `8e126dbc4044`), exact running-device config plus
  the panel symbol; `CONFIG_LOCALVERSION_AUTO` disabled only to keep release
  `7.0.0-sm8150`. Built with Debian clang/LLD 19.1.7 (installed kernel used
  Alpine clang 23.1.5; same source/config, no module ABI involved). Build
  completed cleanly; `vmlinux` contains the driver and compatible string.
  `Image.gz` sha256 `c753eeade47bacb613db8a32462e0a9ed44be18ff86a17f0a96db75c24fe80e2`
  (17 018 678 B).
- DTB built by libfdt on the exact verified Stage A DTB (`e23b31e0…`): enables
  MDSS/DPU/DSI0/PHY0, binds DSI0 vdda to PM8150L LDO3 and PHY vdds to PM8150
  LDO5, adds POC/AVDD fixed regulator on GPIO130, adds panel@0 (vddio=LDO14,
  reset GPIO6, 4 lanes). Output
  `a54aaa4f3195ef05ddbe18519199cc5058af94b1d51f402b7db26c7165f32951`
  (99 726 B); no phandle renumbering.
- Boot image built from the Stage A baseline image
  (`3b55051b…9586c`): header/cmdline/initramfs byte-identical, new
  `Image.gz` + DTB embedded, legacy AOSP id recomputed. Candidate
  `51ec13892e062c7edf62d048b800b6a26de35a08823ca9dd66f4d0a16364cbff`
  (27 590 656 B) fits `boot_a` (100 663 296 B). Artifacts:
  `artifacts/internal-display/panel/`.
- Module fallback also built (Stage A kernel + panel DTB only): module
  `panel-oneplus-guacamoleb.ko` sha256
  `34eb80c51e8bda3e08940ba67b2d380e95d8dd44120be20d5cb21dc9e43ade65`,
  vermagic `7.0.0-sm8150 SMP preempt mod_unload aarch64`; every undefined
  symbol is exported by the kernel. Not preferred for the first test because a
  late module load can lose the DRM component probe race.
- Known risk: lab/ibb PM8150L AMOLED rails are not modeled; candidate relies
  on the bootloader leaving them on (same assumption as the working 7 Pro port).
  If the screen stays dark while MDSS/DSI probe cleanly, next step is a
  PM8150L AMOLED/LAB-IBB regulator driver, not a repeat.
- **No device writes, no flash, no reboot, no packages installed in this step.**
  Device unchanged: boot_id `c8ac0c68-4c2f-4f72-905c-d724dd38a374`, battery
  78 % Charging, slot A, Stage A `boot_a`. `boot_a` partition size
  100 663 296 B; candidate fits.
- Next: owner authorization for `boot_a` flash and (separately) reboot;
  post-boot read-only checks in `tools/internal-display/post-boot-check.sh`;
  plan in `docs/internal-display-test-plan.md`; rollback Stage A image above.

**Correction (same step).** The DTB was revised to add the TE pin mux
(`panel-te-default-state`, GPIO8 -> `mdp_vsync`, attached via `pinctrl-0` to the
panel node). Final hashes: panel DTB
`cddb43da69b446a4f7469efaca7674f8bcbbccb6f43ec16a26c765ad9e1aeba1`
(99 882 B); primary boot image
`2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc`
(27 590 656 B); module/DTB-only fallback image
`cbad9c375ce57316fe842145188563c06c5f44069824922f83a8b9cf15885a71`.

## 2026-11-22 08:22 local (03:22Z) — Gate 1 PASSED: boot_a flashed with internal-panel candidate

- Owner authorized the reflash with logging, then instructed execution. Flash
  performed with full logging in
  `artifacts/internal-display/panel/test/flash-20261122-082233.log`.
- First attempt failed without writing: the existing fastboot session was
  **degraded** (`getvar max-download-size/current-slot/battery-voltage` all
  `GetVar Variable Not found`), so the bootloader rejected the 26 944 KB
  download with `Requested download size is more than max allowed`. No
  partition write occurred. This matches the previously recorded ABL behaviour
  after long/degraded fastboot sessions.
- Corrective action (not a blind retry): `fastboot reboot-bootloader` produced
  a fresh fastboot session; read-only getvars then returned
  `max-download-size: 805306368`, `current-slot: a`,
  `battery-voltage: 4089`, `partition-size:boot_a: 0x6000000`.
- `fastboot -S 128M flash boot_a` with candidate `boot-panel.img`
  (SHA-256 `2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc`)
  → `Sending 'boot_a' (26944 KB) OKAY`, `Writing 'boot_a' OKAY`,
  `Finished. Total time: 0.851s`, RC 0.
- Device left in fastboot. **No reboot/OS boot was performed**; Gate 2
  requires a separate owner authorization. `boot_b` was never addressed; no
  slot switching.
- OBSERVED: fastboot reported success. Boot/display behaviour is UNTESTED.
- Next: Gate 2 authorization → `fastboot reboot`, then read-only
  `tools/internal-display/post-boot-check.sh`; if the screen updates and
  `/dev/dri` exists, minimal Xorg modesetting test.

## 2026-11-22 08:24–08:36 local (03:24–03:36Z) — Gate 2 PASSED: internal display live; keyboard blocked by module BTF mismatch

- `fastboot reboot` OKAY. The Wi-Fi SSH probe did not come up (expected once
  modules failed), but the USB gadget network was alive: `172.16.42.1`,
  OpenSSH 10.6 on the phone. Its ED25519 host key was verified against the
  pinned fingerprint `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`
  before use.
- **OBSERVED (owner):** the internal panel shows live boot animation and a
  login prompt. This is the first visible output on the built-in screen.
- **OBSERVED (SSH):** `/dev/dri/card0`, `card0-DSI-1 status=connected
  enabled=enabled`, backlight `ae94000.dsi.0` 1023/1023, `msmdrmfb frame buffer
  device`, boot id `135ee54d-e530-40f3-9767-0861eb88b21f`, uptime ~506 s,
  battery 80 % Charging.
- **OBSERVED warning:** `dsi_link_clk_set_rate_6g` warning during panel/fbdev
  init, and a later `dpu_encoder_helper_wait_for_irq ... encoder is disabled`
  error at t≈343 s; display nevertheless works. To be followed up later.
- **FAULT:** `/proc/modules` is empty. The kernel rejects every existing module
  with `failed to validate module [..] BTF: -22`; `CONFIG_MODULE_ALLOW_BTF_MISMATCH`
  is not set in the built kernel. Root cause: our kernel was built with
  clang 19/pahole 1.30, the rootfs modules with clang 23/pahole 1.32; BTF base
  mismatch. Consequences: no `ath10k` (Wi-Fi), no `btqca`/`bluetooth`, no
  USB HID/evdev; only the PMIC power key is in `/proc/bus/input/devices`.
  This explains why the keyboard does not connect and why Wi-Fi SSH is down;
  USB gadget SSH still works.
- **PREPARED, NOT FLASHED:** candidate B boot image `boot-panel-btf.img`,
  SHA-256 `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263`
  (27 586 560 B), `Image.gz` `e84116eba258d6cbd9ea401067d4970ec63b6007c972308d5fbcaae5b8aac0d8`,
  same panel DTB `cddb43da…`, built with
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y` so the existing modules can load with a
  warning. It changes no hardware behaviour other than the module loader.
- Next: separate owner authorization for the second `boot_a` flash and then a
  separate reboot; verify `/proc/modules`, `wlan0`, HCI/input devices, keyboard.

## 2026-11-22 08:45 local (03:45Z) — Offline kernel/module compatibility audit

- Owner instructed: do not flash Candidate B yet; audit compatibility first. No
  hardware action was performed: no reboot, no flash, no package install, no
  module load; the working panel system was only read over USB SSH.
- Audited objects: installed `/boot/vmlinuz`
  `47ae11ef…` (identical to the Stage A kernel prefix), installed rootfs
  modules (826 `.ko.zst`, 17.9 MiB, `/lib/modules/7.0.0-sm8150`), Candidate A
  (currently running panel kernel, `Image.gz c753eead…`), Candidate B
  (`Image-btf.gz e84116eb…`), installed Stage A DTB `e23b31e0…`, final panel
  DTB `cddb43da…`.
- Module ABI checks (OBSERVED): all 20 sampled modules have exact vermagic
  `7.0.0-sm8150 SMP preempt mod_unload aarch64`, all have `.BTF`, none has
  `__versions`; `CONFIG_MODVERSIONS`, `MODULE_SIG`, `TRIM_UNUSED_KSYMS` are not
  set; no `Module.symvers` on rootfs/build tree; with no CRCs,
  `check_version()` returns success at `crc == NULL`. Candidate B kernel
  exports 14 610 symbols; all undefined imports of the 20-module dependency
  closure resolve (TOTAL_MISSING 0).
- Module load failures (OBSERVED): `/proc/modules` empty; dmesg has 85
  `failed to validate module [..] BTF: -22` lines for 14 distinct modules, and
  **zero** `Unknown symbol`, `disagrees about version`, `invalid module format`
  or `version magic` messages. Loader order in `kernel/module/main.c` puts the
  BTF notifier after structure-version/symbol/relocation checks, so the
  observed failures are split-BTF-only.
- `CONFIG_MODULE_ALLOW_BTF_MISMATCH` (source audit): referenced only in
  `kernel/bpf/btf.c`; when set it downgrades a BTF-parse failure to a one-time
  warning and does not bypass vermagic, symbol, CRC, relocation or init checks.
- Candidate A/B config diff is exactly one line (`MODULE_ALLOW_BTF_MISMATCH`);
  DTB, initramfs (`6559c500…`) and cmdline are byte-identical; only the kernel
  payload and resulting boot-image hashes differ.
- DTB audit: 0 removed nodes; 5 added display nodes; 10 changed display
  properties; UFS `limit-hs-gear=3`, Bluetooth node, Wi-Fi node, Type-C Stage A
  nodes, `/chosen` and simplefb topology all unchanged.
- Recommendation: static evidence supports ABI compatibility with a
  split-BTF-only failure; one controlled Candidate B test is the temporary
  recovery; the durable solution is a matched kernel + complete module set under
  a distinct release (`7.0.0-sm8150-panel`), preserving old modules for Stage A
  rollback. Details: `docs/internal-display-module-audit.md`.
- No hardware action taken; explicit owner authorization is required before the
  Candidate B `boot_a` flash and separately before reboot.

## 2026-11-22 08:55 local (03:55Z) — Candidate B flashed once to boot_a; reboot not performed

- Owner authorized exactly one flash of Candidate B to `boot_a`; owner placed
  the phone in fastboot manually. Watcher performed preflight then one flash
  command; no retry, no reboot, no other partition write.
- Device identity: `serialno: 37d5a1f7`, `product: msmnile`,
  `current-slot: a`, `battery-voltage: 4227`, `max-download-size: 805306368`.
- Candidate: `boot-panel-btf.img`, SHA-256
  `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263`,
  size 27 586 560 B; re-verified immediately before flash.
- Command/output:
  `fastboot -S 128M flash boot_a …\boot-panel-btf.img`
  → `Sending 'boot_a' (26940 KB) OKAY [0.693s]`,
  `Writing 'boot_a' OKAY [0.093s]`, `Finished. Total time: 0.819s`, exit 0.
- Post-flash `current-slot: a`. Device left in fastboot. **No reboot, no boot
  test, no rootfs/package changes.** Read-back verification not performed
  (no supported non-disruptive method); write verification remains pending.
- Rollback remains Stage A `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`.
- Next: separate owner authorization for reboot and functional validation
  (`/proc/modules`, Wi-Fi, Bluetooth, keyboard, display).

## 2026-11-22 08:57–08:59 local (03:57–03:59Z) — Candidate B boot PASSED; modules, Wi-Fi, BT keyboard/mouse restored

- Owner authorized reboot + functional validation. One `fastboot reboot` was
  issued from fastboot: `Rebooting OKAY [0.002s]`, exit 0; no flash, no slot or
  rootfs change.
- New boot: kernel `7.0.0-sm8150 #2`, boot_id
  `1fb02f28-a3bb-4e9c-9b14-ab1e49d842ff`, uptime ~45 s, battery 86 %
  Charging. `/proc/modules` = **52** (was 0).
- Expected BTF warning: `Kernel module BTF mismatch detected, BTF debug info
  may be unavailable for some modules` (one occurrence). Fatal
  `failed to validate module` = **0**; `Unknown symbol` = **0**;
  `disagrees about version` = **0**. The one-line Candidate B kernel flag
  works as audited.
- **Wi-Fi restored (OBSERVED):** `wlan0 UP 10.187.1.109/24`, NetworkManager
  connection `Izya12_5G`, `nmcli` state connected (100); SSH over Wi-Fi
  succeeded (`WIFI_SSH_OK`, same boot_id).
- **Bluetooth restored (OBSERVED):** `hci0` unblocked; QCA firmware downloaded
  and controller ready (`BlueZ 5.87`). Paired devices displayed; keyboard
  `13:05:AA:82:0A:0C` and mouse `13:05:AA:00:08:3D` report
  `Paired: yes, Trusted: yes, Connected: yes`; HID inputs created
  (`Bluetooth Keyboard` event1, `BT5.2 Mouse` event2/event3). Third keyboard
  `13:05:AA:0B:D0:20` remains paired but not connected.
- `/proc/bus/input/devices` contains 3 `kbd` handlers (power key + BT keyboard
  + mouse keyboard); actual physical keystroke input still needs owner visual
  confirmation.
- **Display:** `/sys/class/drm/card0-DSI-1 status=connected enabled=enabled`,
  backlight 1023/1023; visual confirmation of the login prompt requested.
- Logs: `artifacts/internal-display/panel/test/reboot-b-20261122-085741.log`,
  `postboot-b-20261122-085758.txt`,
  `postboot-b-followup-20261122-085830.txt`.
- No rollback needed; Stage A rollback image remains
  `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`.
  Candidate B is a temporary recovery; the matched kernel+modules build under a
  distinct release remains the durable follow-up.

## 2026-11-22 09:00 local (04:00Z) — Owner confirmed local login; internal display + keyboard/mouse fully working

- **OBSERVED (owner):** Bluetooth keyboard and mouse are connected; owner entered
  login/password and is now logged into the system on the internal display.
- **OBSERVED (SSH):** `loginctl list-sessions` shows local session
  `c5 10000 pmos seat0 tty1 active` (plus SSH sessions); boot_id
  `1fb02f28-a3bb-4e9c-9b14-a6b1e49d842ff`, kernel `7.0.0-sm8150 #2`,
  uptime ~141 s, modules 52, `wlan0` connected `10.187.1.109/24`.
- `/proc/bus/input/devices`: `Bluetooth Keyboard` event1 (kbd), `BT5.2 Mouse`
  event2/event3 (incl. mouse keyboard); `card0-DSI-1` connected/enabled.
- Evidence: `artifacts/internal-display/panel/test/owner-login-20261122-0905.txt`.
- This completes the immediate milestone: native Linux on the internal
  1080x2340 AMOLED panel with working Bluetooth keyboard/mouse and Wi-Fi,
  reached via Candidate B (temporary BTF-mismatch kernel) + existing modules.
- No rollback, flash, or further system change was needed. Candidate B remains
  in `boot_a`; Stage A rollback `3b55051b…` is preserved. The durable fix is
  still the matched kernel+modules build under a distinct release.

## 2026-11-22 09:05–09:16 local (04:05–04:16Z) — Handoff reconciliation, Gate 4 authorized, matched build started

- Read-only re-audit over the pinned Wi-Fi SSH path (pinned host key
  `SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`, verified before use).
  Boot id unchanged `1fb02f28-a3bb-4e9c-9b14-ab1e49d842ff` (uptime 569 s at
  first check), slot `_a`, kernel `7.0.0-sm8150 #2`, `/proc/modules`=52, BTF
  warning 1, `failed to validate module`=0, `Unknown symbol`=0, battery 87 %
  Charging.
- **Boot-deploy safety policy VERIFIED PRESENT on the running system**:
  `/etc/deviceinfo` SHA-256 `38f45d3c…` with
  `deviceinfo_flash_kernel_on_update="false"` and
  `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"`; protected DTB
  `e23b31e0…`. The 2026-11-21 policy survived the Candidate A/B flashes. No
  package transaction is blocked by boot-deploy safety.
- Internal display confirmed: `card0-DSI-1` connected/enabled, `fb0`
  `msmdrmfb`, backlight 1023/1023; owner session `c5 … seat0 tty1 active`.
  Wi-Fi `10.187.1.109` NM-connected, USB `172.16.42.1` up, BT keyboard+mouse
  connected (event1/2/3).
- **SMMU fault characterisation (OBSERVED + INFERRED).** Exactly 10
  `arm-smmu 15000000.iommu: Unhandled context fault` lines, all inside a single
  0.3 ms burst `t=0.872905…0.873165 s`, IOVAs `0x9c000000…0x9c053100`, SIDs
  `0x800`/`0xc20`, none afterwards during >570 s uptime. `stageA.dts` shows
  `/chosen/framebuffer@9c000000` (`reg = 0x9c000000 + 0x9a3f80`, 1080x2340
  a8r8g8b8) — the addresses match the bootloader simple-framebuffer exactly, so
  the burst is a DRM/DPU handoff artifact reading the boot framebuffer through
  the display SMMU before its own mappings exist, not an ongoing fault. Display
  works. Remaining follow-up (not urgent): a later DTB revision can drop
  `chosen/simple-framebuffer` as a single-variable experiment.
- Other boot warnings: `WARNING … clk-rcg2.c:136` from
  `dsi_link_clk_set_rate_6g` during `guacamoleb_panel_probe` (t=0.802 s,
  non-fatal); `msm_dpu: no GPU device was found` (expected); `pm8009 ldo2`
  RPMh address (pre-existing).
- **Xorg readiness verified (no package install needed):** `xorg-server
  21.1.26-r0` with built-in modesetting, `xinit`, `xterm`, `libinput`,
  `xf86-input-libinput`, `libepoxy`, `xkeyboard-config`, Mesa/EGL/GBM/DRI;
  `/usr/libexec/Xorg.wrap` setuid root; `/etc/X11/Xwrapper.config`
  `needs_root_rights=yes`; no display manager; no X server running; XFCE
  packages installed. `docs/SESSION_HANDOFF.md` created.
- **Gate 4 authorized by the owner (2026-11-22 09:20 local):** minimal Xorg
  test on the internal display, owner runs on the phone keyboard from tty1
  (SSH has no seat): `startx /usr/bin/xterm -- :0 -nolisten tcp vt7`.
  Verification will use `~/.local/share/xorg/Xorg.0.log` + DRM connector state.
- **Offline matched build started:** docker image `pmos-kbuild:7.0` (Debian
  clang/LLD 19.1.7, pahole 1.30), volume `pmos-kernel` (incremental tree from
  the Candidate A/B build), source tag `v7.0.0-sm8150` commit `8e126dbc4044`,
  Candidate B config with `CONFIG_LOCALVERSION="-sm8150-panel"` and
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH` removed; kbuild release verified
  `7.0.0-sm8150-panel` (two launcher attempts failed at the pre-build check
  because `include/config/kernel.release` was stale before `syncconfig`; no
  device impact). Script `tools/kernel-matched/build-matched-kernel.sh`,
  outputs `build/matched/`.
- No flash, no reboot, no package transaction, no persistent device change in
  this step.

## 2026-11-22 09:19–09:24 local (04:19–04:24Z) — Gate 4 PASSED: Xorg/modesetting on the internal panel, BT input works

- Owner ran the authorized command locally at the tty1 console (SSH has no
  seat): `startx /usr/bin/xterm -- :0 -nolisten tcp vt7`.
- OBSERVED over SSH: `startx` → `xinit` → `/usr/bin/X :0` on vt7;
  `/tmp/.X11-unix/X0` present; Xorg 1.21.1.26 started as root (setuid
  `Xorg.wrap`), log `/var/log/Xorg.0.log` (242 lines, **0 `(EE)` errors**);
  autoconfigured driver **`modesetting`** on `/dev/dri/card0`; output **DSI-1
  connected**, initial mode **1080x2340 +0+0**, modeline
  `1080x2340x60.0 172.94 1080 1152 1168 1204 2340 2372 2376 2394`, screen
  physical size 285x619 mm. Glamor refused on llvmpipe (expected — no GPU
  driver) and the driver fell back to software drawing; DPMS enabled (600 s).
- OBSERVED input: libinput added `BT5.2 Mouse` (pointer, id 8),
  `BT5.2 Mouse Keyboard` (id 9/11) and `Bluetooth Keyboard` (KEYBOARD, id 10)
  from event2/event3/event1; `xset q` reachable over `DISPLAY=:0`.
- **OBSERVED (owner, physical): white xterm on black at 1080x2340; Bluetooth
  keyboard and mouse input works. Gate 4 PASSED.**
- Clean exit: `(II) Server terminated successfully (0). Closing log file.`;
  VT returned to `tty1`; connector still connected/enabled; backlight 1023;
  dmesg shows **no** DPU/DSI error during the whole X session.
- Evidence: `artifacts/internal-display/panel/test/xorg-gate4-20261122.log`
  (host copy of `/var/log/Xorg.0.log`, SHA-256 `1413f81a…`).
  No package install, no persistent change; manual, reversible session.
- Next: Gate 5 — manual XFCE session (`startxfce4`), owner-authorized
  2026-11-22 09:24 local.

## 2026-11-22 09:24 local — USB-C dock/adapter observed in host mode (read-only)

- dmesg t=845 s (04:07Z): `USB2.1 Hub` `05e3:0610`, `USB HUB` `1a86:8091`,
  **`USB Type-C Digital AV Adapter` `343c:0000`**, `USB3.1 Hub` `05e3:0626`;
  xHCI host controllers `usb1`/`usb2` exist; `/sys/class/typec/port0` and
  `port0-partner` are populated; gadget `usb0` is DOWN.
- Owner confirmed he plugged the USB-C→HDMI dock/adapter. USB **host mode and
  hub enumeration work**; DRM exposes only `card0-DSI-1` and
  `card0-Writeback-1` — no `card0-DP-1`, because `mdss`/`mdss_dp` are still
  disabled in the appended Stage A-derived DTB. No HDMI picture is expected
  until the DP path is implemented (Priority 4). No Type-C/DP/regulator/driver
  writes were performed.

## 2026-11-22 09:19 local — Matched kernel + module set BUILT OFFLINE (not deployed)

- Docker `pmos-kbuild:7.0` (Debian clang/LLD 19.1.7, pahole 1.30), volume
  `pmos-kernel`, source tag `v7.0.0-sm8150` commit `8e126dbc4044`, Candidate B
  config with `CONFIG_LOCALVERSION="-sm8150-panel"` and
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH` removed.
- Release **`7.0.0-sm8150-panel`**; 825 `.ko.zst` modules with depmod data;
  vermagic verified on samples (`ath10k_snoc`, `bluetooth`, `evdev`,
  `cfg80211` — all `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`);
  `.BTF` section present; `Image.gz` `488ace81…` (17 017 616 B); module tar
  `modules-7.0.0-sm8150-panel.tar.zst` `2e64c92f…` (14 415 698 B); config
  `498c7381…`; `System.map` `2fde75cf…`. Script
  `tools/kernel-matched/build-matched-kernel.sh`, outputs `build/matched/`.
- Matched boot image built offline from the verified Stage A baseline:
  `build/matched/boot-panel-matched.img` SHA-256
  `923ae3d776e1303384458227577c2198d4f8780f0555ebc90a544c86fcbe3f12`
  (27 590 656 B), panel DTB `cddb43da…`, cmdline/initramfs byte-identical,
  builder checks PASS.
- **Nothing deployed.** Deploying it needs three separate owner authorizations
  (install module tree → flash `boot_a` → reboot), see
  `docs/matched-kernel-deploy.md`.

## 2026-11-22 09:25–09:31 local (04:25–04:31Z) — Gate 5 attempt: XFCE session processes stopped; X exited cleanly

- Owner ran `startxfce4` at the tty1 console (authorized). startxfce4 started X
  on VT1 (`XDG_VTNR=1`): `xinit /etc/xdg/xfce4/xinitrc -- /etc/X11/xinit/xserverrc vt1`.
  Xorg 1.21.1.26 came up with 0 `(EE)`, output DSI-1 1080x2340, input devices
  added; `/tmp/.X11-unix/X0` and `DISPLAY=:0 xset q` worked.
- **FAILED (diagnosed):** all XFCE-level processes (`xfce4-session` 4785,
  `dbus-launch`, `xfwm4`, `xfsettingsd`, `xfce4-panel`, `xfdesktop`,
  `xfce4-power-manager`, systray) entered state **T (stopped)**,
  `wchan=do_signal_stop`. `xfce4-session` had its **own process group**
  (pgrp=4785) while the tty foreground pgrp stayed xinit's 4765 →
  background-terminal-read class stop (SIGTTIN). `kill -CONT -4785` resumed but
  they re-stopped immediately (pending tty read). Xorg itself stayed healthy.
- Recovery: the stopped session group was SIGKILLed; xinit then terminated the
  X server cleanly (`Server terminated successfully (0)` at t=1746.5 s), console
  returned to tty1; leftover session daemons (2× dbus-daemon, xfconfd, at-spi
  pair, tumblerd) were killed. No leftover X, no socket, no session.
- Post-state: VT tty1, DSI-1 connected, backlight 1023, uptime 1849 s,
  battery **82 % Discharging** — normal for USB-C host/AV-adapter mode (the
  343c:0000 adapter does not pass PD charging). No hardware write, no package
  install.
- Next attempt (Gate 5 retry, still within the owner-authorized XFCE test): use
  a **pty-backed** launch so the session cannot take a background-tty stop —
  `startx /usr/bin/xterm -- :0 -nolisten tcp vt7`, then inside xterm
  `dbus-run-session -- xfce4-session </dev/null`. If the session stops again,
  next diagnostic is `/proc/<pid>/syscall` (expect `read(0,...)`) plus an
  `xfwm4`-only isolation test, not another blind repeat.

## 2026-11-22 09:32–09:38 local (04:32–04:38Z) — Gate 5 PASSED: XFCE runs on the internal panel; accidental power-key shutdown, clean reboot

- Owner ran the pty-backed retry exactly as prepared:
  `startx /usr/bin/xterm -- :0 -nolisten tcp vt7`, then in the xterm
  `dbus-run-session -- xfce4-session </dev/null`. The background-tty stop of
  the first attempt did not recur.
- **OBSERVED (owner):** XFCE started normally (panel + desktop + xfwm4) on the
  internal AMOLED screen, keyboard and mouse input worked, and the owner logged
  out of the XFCE session successfully. Some error lines were printed in the
  xterm during startup — exact wording not captured (reproduce with
  `2>&1 | tee` next time). **Gate 5 PASSED.**
- Owner then pressed the Power key once by accident: the system shut down
  cleanly (elogind power-key action) and the owner powered it back on.
- **OBSERVED after reboot (SSH 09:38):** new boot ID
  `1c68d52a-c601-44a4-9d2a-76c10694a7fb`, uptime 209 s, kernel
  `7.0.0-sm8150`, slot `_a`, `/proc/modules`=52, BTF warning 1, 0
  `failed to validate module`/`Unknown symbol`; `card0-DSI-1`
  connected/enabled, backlight 1023; Wi-Fi `10.187.1.109` and USB
  `172.16.42.1` up; Bluetooth keyboard **and** mouse connected; battery 80 %
  Discharging. `/etc/deviceinfo` `38f45d3c…` and the protected Stage A DTB
  `e23b31e0…` are unchanged. Candidate B therefore boots reliably, including
  after a clean power-off.
- Open items: (a) capture the XFCE/xterm stderr text next session; (b) a short
  Power-key press = poweroff (elogind default) is risky for a desktop/phone —
  an authorized elogind config change can be considered later; (c) keep the
  matched-kernel deployment as the next hardware gate.
- No flash or reboot was performed by the agent; the shutdown/reboot was
  owner-initiated.

## 2026-11-22 09:43–09:45 local (04:43–04:45Z) — Gate M1 PASSED: matched module tree installed (no reboot)

- Owner authorized the agent to execute M1 with full logging (sudo credential
  supplied verbally; **not stored in any file and not logged**).
- Transfer: `modules-7.0.0-sm8150-panel.tar.gz` (SHA-256
  `fe6c571a1ea64de650ca92d848d0689bd2db916c123c38cccb091f45d48f3ede`,
  14 410 512 B — `.tar.gz` because the device has no `zstd` binary) to `/tmp/`
  over the pinned Wi-Fi SSH path; digest re-verified on the device; dry
  extraction as pmos listed 825 modules.
- Install (root): `sudo tar -xzf … -C /` then
  `sudo depmod -a 7.0.0-sm8150-panel` — both exit 0 (only sudo's prompt text on
  stderr, no errors). Source `/tmp` archive removed afterwards.
- **OBSERVED verification:** `/lib/modules/7.0.0-sm8150-panel` = **825**
  `.ko.zst` (17.9 MiB) with `modules.dep.bin`, `modules.alias.bin`,
  `modules.symbols.bin`; `/lib/modules/7.0.0-sm8150` unchanged = **826** files
  (17.9 MiB); free space unchanged (207 GiB); running system untouched
  (kernel `7.0.0-sm8150`, `/proc/modules` = 52).
- Integrity/dependency spot checks: `ath10k_snoc.ko.zst` device SHA-256
  `0abce719…` equals the host staging hash; `modinfo` vermagic
  `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`;
  `modprobe -S 7.0.0-sm8150-panel --show-depends ath10k_snoc` resolves the full
  chain (rfkill → qcom_glink_smem → qcom_common → cfg80211 → mac80211 → ath →
  ath10k_core → ath10k_snoc) and `btqca` resolves (rfkill → ecc →
  ecdh_generic → bluetooth → btqca).
- USB gadget `172.16.42.1` reachable from the host (1 ms) → the USB cable to the
  PC is connected, so fastboot will enumerate without replugging.
- No flash, no reboot, no other partition write, no slot change. Evidence:
  `artifacts/kernel-matched/20261122-m1/m1-install-20261122-094417.log`
  (+ `.status` = `PASS`).
- Next gate: **M2** — one-shot flash of `boot-panel-matched.img`
  (`923ae3d7…`) to `boot_a`, then **M3** reboot — each with separate owner
  authorization.

## 2026-11-22 09:50–09:58 local (04:50–04:58Z) — Gate M2 attempt FAILED at USB transfer; NO partition write; phone recovered to Candidate B

- Owner authorized M2 (one flash) and M3 (reboot after success) and put the
  phone into fastboot; USB cable to the PC connected.
- Attempt 1 preflight (04:50:45Z) stopped **without any write**:
  `getvar current-slot` → `unknown command`, other getvars
  `GetVar Variable Not found` — the documented degraded-ABL session.
  The documented corrective step `fastboot reboot-bootloader` returned
  `unknown command`; the session stayed degraded.
- Owner performed a full power cycle back into fastboot (04:53Z). Fresh session
  was healthy: `product: msmnile`, `current-slot: a`,
  `battery-voltage: 4139`, `max-download-size: 805306368`; the in-script
  preflight passed every check.
- Attempt 2 (04:53:13Z): exactly one flash command was issued;
  `Sending 'boot_a' (26944 KB) FAILED (Write to device failed (no link))`
  after ~5 s. **`Writing 'boot_a'` was never reached → no partition write
  occurred; `boot_a` still contains Candidate B.** The host then saw
  `???????????? fastboot` (descriptor unreadable) and `getvar` timed out; the
  phone's fastboot USB stack was wedged.
- Anti-loop: this is failed hardware experiment **#1** for the root cause
  "flash transport reliability". One more attempt is permitted only with
  changed variables (different host USB port / cable re-seating, no adb
  process, fresh bootloader session, verified `fastboot devices` serial and
  getvars before the single flash).
- Recovery: owner force-powered the phone off, re-seated the cable and booted
  Linux. **OBSERVED 09:57 local:** new boot ID
  `ea8a7be5-9304-4322-8bce-9edfc6778a9e`, kernel `7.0.0-sm8150` (Candidate B —
  proves `boot_a` untouched), slot `_a`, 50 modules, 1 BTF warning, 0 module
  failures; DSI-1 connected/enabled, backlight 1023; Wi-Fi `10.187.1.109`;
  battery 82 % Charging; `/etc/deviceinfo` and protected DTB hashes unchanged.
  USB UDC reported `not attached` (data cable not enumerated) and Windows still
  listed a ghost `???????????? fastboot` entry — both must be cleaned before
  any retry.
- **M2 remains NOT DONE.** M1 module tree remains installed and inert. No
  flash, no partition write, no slot change occurred at any point.

## 2026-11-22 10:00–10:12 local (05:00–05:12Z) — HDMI/DP staged plan prepared offline; M2 flash deferred by owner

- Owner decision: **defer M2** (matched-kernel flash) and continue with
  XFCE/HDMI first. Nothing was flashed; `boot_a` is still Candidate B.
- **USB topology clarified (OBSERVED, read-only).** `/sys/class/typec` shows an
  attached PD partner of `type=ama` (`port0-partner.0` present,
  `supports_usb_power_delivery=yes`), TCPM `data_role=[host]`,
  `power_role=source`, `vconn_source=yes`; `usb0` DOWN, UDC `not attached`,
  battery 84 % Charging. That partner is the **USB-C Digital AV
  adapter/dock, not the PC** — the phone's USB is healthy in host mode and the
  `???????????? fastboot` entry on the host is a stale ghost. Any future
  fastboot/flash needs a **direct phone↔PC data cable** and a verified
  `fastboot devices` line (`37d5a1f7`) plus working getvars before any command.
- **Kernel DP readiness re-verified (SOURCE-VERIFIED)** in the built tree:
  `CONFIG_DRM_MSM_DP=y`; `dp_display.c` matches `qcom,sm8350-dp` (our DTB also
  carries `qcom,sm8150-dp`); DPU `qcom,sm8150-dpu`; QMP combo PHY
  `qcom,sm8150-qmp-usb3-dp-phy` with `drm_aux_bridge_register()`;
  `CONFIG_TYPEC_QCOM_PMIC=y` (registers the DRM HPD bridge via
  `devm_drm_dp_hpd_bridge_alloc`), `CONFIG_TYPEC_DP_ALTMODE=m`,
  `CONFIG_TYPEC_MUX_FSA4480=y`. The DP bridge chain is
  `mdss_dp port@1 → QMP aux bridge → connector SBU port@2 → FSA4480 → TCPM HPD
  bridge`.
- **DT baseline audit (OBSERVED).** The current panel DTB already contains the
  full DP controller/QMP-PHY graph and `qup-i2c4-default-state` pinmux, but
  `displayport-controller@ae90000` is `disabled`, the DP output endpoint has no
  `data-lanes`, and there is no connector `altmodes`, no SBU `port@2`, no
  `typec-mux@42`/FSA4480, and `geniqup@8c0000`/`i2c@890000` are disabled.
- **Prepared offline (NOT deployed).** `tools/displayport/dp_dtb_on_panel.py`
  (retargeted historic Stage B builder; needs `fdt_*_namelen`, so libfdt was
  compiled from the kernel tree `scripts/dtc/libfdt/*.c` into
  `libfdt-new.so`) produced, from the panel DTB `cddb43da…`:
  * **DP-1** `artifacts/displayport/20261122-dp/dp1-panel.dtb` SHA-256
    `f0a926af…` (99 898 B): `mdss_dp` okay + `data-lanes = <0 1>`; verified
    structural diff = **0 nodes added, exactly 2 property changes**;
  * **DP-2** `…/dp2-panel.dtb` SHA-256 `0aa3bc67…` (100 406 B): DP-1 plus
    `altmodes/displayport` (svid `0xff01`, vdo `0x00001c46`), connector SBU
    `port@2` ↔ FSA4480, and `i2c4`/`geniqup@8c0000` enabled with
    `typec-mux@42` (`fcs,fsa4480`, `mode-switch`, `orientation-switch`,
    gpio100 `fsa-usbc-ana-en` state); verified = **8 nodes added, 0 removed,
    5 property changes**, UFS/BT/Wi-Fi/panel nodes untouched;
  * boot images on the current Candidate B kernel (`Image-btf.gz
    e84116eb…`) with the byte-identical Stage A header/cmdline/initramfs:
    `boot-dp1-btf.img` SHA-256 `646ce05f…`, `boot-dp2-btf.img` `a33409ca…`
    (27 586 560 B each; builder checks PASS).
- Test strategy: prove the fastboot link with a **direct PC cable**, then use
  **`fastboot boot`** (temporary RAM boot, no partition write) — DP-1 first,
  then DP-2 with the dock attached — each step separately authorized.
- Plan: `docs/displayport/2026-11-22-dp-staged-plan.md`; diffs in
  `artifacts/displayport/20261122-dp/{dp1,dp2}-vs-panel.diff.txt`,
  `SHA256SUMS`.
- No hardware action taken in this step.

## 2026-11-22 10:36–10:48 local (05:36–05:48Z) — DP-1 temporary boot: FAILED (early hang, black screen, no USB/Wi-Fi); control temp-boot PASSED

- Owner reinstalled the Windows fastboot driver after the ghost-device removal
  (Code 28); fastboot link restored and verified: `37d5a1f7 fastboot`,
  `serialno 37d5a1f7`, `product msmnile`, `current-slot a`,
  `battery-voltage 4205`, `max-download-size 805306368`,
  `partition-size:boot_a 0x6000000`.
- **DP-1 temporary boot (authorized):** `fastboot boot boot-dp1-btf.img`
  (SHA-256 `646ce05f…`) → `Sending OKAY`, `Booting OKAY`, RC 0. The phone
  never appeared: no USB gadget/enumeration, no Wi-Fi SSH for >2.5 min; owner
  reports a **black screen and full unresponsiveness**; forced power cycle
  (Vol+/Vol−/Power) was required. **No partition write occurred** (temporary
  boot only); `boot_a` remains Candidate B. Recovery boot ID
  `d4ab0ed2-8a61-40a1-846f-d16e4011bf98` (Candidate B, `mdss_dp` disabled,
  panel/Wi-Fi/BT normal, boot-deploy policy intact).
- **Control experiment (authorized):** `fastboot boot` of the exact image that
  is in `boot_a` (`boot-panel-btf.img`, SHA-256 `1fa6dabb…`) → `Sending/Booting
  OKAY`, **SSH up after 48 s**, new boot ID
  `a0e2b967-cad5-4690-b564-1d7af2af4f2b`, kernel `7.0.0-sm8150`. Conclusion:
  the `fastboot boot` transport itself works on this ABL; the DP-1 hang is a
  **real kernel-level DP-enable issue**, not a transport artifact.
- Classification: FAILED — first DP hardware experiment (anti-loop budget: 1 of
  2). Next DP attempt must add instrumentation (pstore/ramoops console capture)
  or a different hypothesis; no blind repeat of the same DP-1 image.
- Evidence: `build/matched/fastboot-boot-dp1-20261122-103647.log`,
  `build/matched/fastboot-boot-control-20261122-104647.log`,
  `build/matched/fastboot-probe-20261122-1035.log`.

## 2026-11-22 10:52–11:07 local (05:52–06:07Z) — MILESTONE: HDMI external display works via USB-C dock under native Linux

- **DP-1p (mdss_dp enabled + ramoops instrumentation) temporary boot: PASSED.**
  `fastboot boot boot-dp1p-btf.img` (`8cf6da6f…`) → SSH up in 24 s, boot ID
  `4bbce900…`; `msm_dpu ... bound ae90000.displayport-controller (ops
  msm_dp_display_comp_ops)`; `card0-DP-1` appeared (`disconnected`), DSI panel
  unchanged. The earlier DP-1 (without ramoops) hang did not reproduce — the
  control temp-boot had already proved the transport works, so that hang is
  attributed to a one-off boot-image transfer/ABL glitch, not to DP itself.
- **DP-2p (altmode + SBU port@2 + FSA4480/i2c4 + DP + ramoops) temporary boot:
  PASSED.** `fastboot boot boot-dp2p-btf.img` (`45055780…`) → SSH up in 24 s,
  boot ID `ad90b71a-7399-43aa-b3ac-6d4bc954f2ed`; FSA4480 probed at i2c
  `0-0042` (driver `fsa4480`), DP AUX registered as `i2c-1` = `dpu_dp_aux`,
  and both DRM bridges appeared: `aux_bridge.aux_bridge.0` +
  `aux_hpd_bridge.dp_hpd_bridge.0`; `card0-DP-1` present.
- **Owner attached the USB-C Digital AV adapter (343c:0000) with an LG HDR
  WFHD monitor: `card0-DP-1` status=`connected`, enabled=`enabled`, dpms=`On`,
  EDID = 256 bytes read (base-block DTD decodes to 2560x1080 @ ~60,
  181.25 MHz pixel clock). Owner confirms: the HDMI monitor shows an
  image/console, and the internal AMOLED keeps working.** This is the first
  external video output on this device under native Linux (OBSERVED).
- Observed issues (not blocking): (a) a burst of 43 × `vblank wait timed out on
  crtc 0` WARNINGs (`drm_crtc_wait_one_vblank` from
  `drm_fb_helper_damage_work`) around the DP enable; count stable afterwards
  and both displays keep working; (b) the DP connector currently offers only
  low VESA modes (1024x768…640x480) although the EDID primary DTD is
  2560x1080@60 — the DP link likely trained at a low rate (or modes were pruned
  by bandwidth); needs root debugfs `link_status` next; (c) the bus-powered
  AV adapter makes the phone the VBUS source → battery discharging (~82 %);
  (d) dock USB = hubs `05e3:0610` / `05e3:0626` / `1a86:8091` + adapter
  `343c:0000`, no Ethernet device on this adapter.
- No partition write; temporary RAM boot only. Artifacts:
  `build/matched/boot-dp{1p,2p}-btf.img`, `build/matched/boot-reader-btf.img`,
  DTBs in `artifacts/displayport/20261122-dp/`, evidence
  `artifacts/displayport/20261122-dp/dp2p-hdmi-evidence-20261122.txt`
  (`f363e1e4…`).
- Next decision (owner): (a) permanently deploy the validated DP-2p image to
  `boot_a` (partition write; rollback = re-flash Candidate B `1fa6dabb…`),
  which requires explicit authorization; or (b) first test XFCE on the HDMI
  monitor while the temporary boot is still active; (c) investigate the DP
  link rate / 2560x1080 mode; (d) later combine with the matched kernel
  (`7.0.0-sm8150-panel`).

## 2026-11-22 11:14–11:27 local (06:14–06:27Z) — XFCE desktop on the internal AMOLED + external LG HDR WFHD at 2560x1080 (temporary boot)

- **Link diagnosis (read-only root debugfs, `DP-1/dp_debug`):** `drm_dp_link`
  rate = 540000 (5.4 GHz/lane = HBR2), num_lanes = 2, `dp_link.bw_code = 20`,
  lclk = 540 MHz. Bandwidth is already sufficient for 2560x1080@60, so the
  earlier short mode list was **not** a link-rate problem.
- **Root cause of the short mode list (OBSERVED, resolved):** the connector's
  first probe happened before the EDID was available and DRM does not re-probe
  while the connector stays connected; the connector kept the no-EDID fallback
  mode set (640x480…1024x768). A dock replug alone did not refresh it, but the
  Xorg modesetting probe did: `card0-DP-1/modes` now starts with 2560x1080
  (plus the monitor's CEA 4K input modes). Lesson: after hot-plugging the dock
  on a fixed boot, force a userspace reprobe (Xorg or `modetest`) before
  judging the available modes.
- **Xorg 1.21.1.26 (modesetting, glamor refused on llvmpipe) started via the
  known-good sequence (`startx /usr/bin/xterm -- :0`, then
  `dbus-run-session -- xfce4-session`), and produced (OBSERVED):**
  * `Output DSI-1 using initial mode 1080x2340 +0+0`
  * `Output DP-1 using initial mode 2560x1080 +1080+0`
    (extended desktop, virtual screen 3640x2340)
  * full XFCE session: xfce4-session, xfwm4, xfconfd, xfce4-panel,
    xfdesktop, xfce4-power-manager; BT keyboard/mouse input works; X logs
    "client bug: event processing lagging" (software rendering, not fatal).
- Evidence: `artifacts/displayport/20261122-dp/xorg-hdmi-20261122.log`
  (`29ebec20…`), `hdmi-xfce-evidence-20261122.txt`.
- Still a temporary RAM boot (`boot_a` untouched). Remaining work: permanent
  deployment decision, Xorg layout/DPI tuning, matching kernel + DP combined
  image, vblank warnings, 4K modes.

## 2026-11-22 11:25–11:26 local (06:25–06:26Z) — DP-2p image PERMANENTLY FLASHED to boot_a; permanent boot verified

- Owner authorization: one `boot_a` write of the temporary-boot-validated DP-2p
  image, with explicit risk/rollback presented (rollback = re-flash Candidate B
  `1fa6dabb…`; slot B untouched; no slot switch).
- Preflight (all fresh): `serialno 37d5a1f7`, `product msmnile`,
  `current-slot a`, `battery-voltage 3973`, `max-download-size 805306368`,
  `partition-size:boot_a 0x6000000`; image `boot-dp2p-btf.img` SHA-256
  `45055780f475…`, 27 586 560 B, hash re-verified on the host immediately
  before the write.
- **Write succeeded:** `Sending 'boot_a' (26940 KB) OKAY`,
  `Writing 'boot_a' OKAY`, RC 0
  (`build/matched/flash-dp2p-authorized-20261122-112511.log`). One write, no
  retry, no other partition touched, slot unchanged.
- `fastboot reboot` → SSH up after 16 s with **new boot ID
  `e7ccb31e-8dc5-49bc-92b0-608a0ca29bd7`**, kernel `7.0.0-sm8150`;
  `/proc/device-tree/.../displayport-controller@ae90000/status = okay`;
  `card0-DP-1` present (disconnected until the dock is attached); FSA4480 bound
  (`i2c 0-0042`); 57 modules loaded; `/etc/deviceinfo` still `38f45d3c…`
  (boot-deploy flash protection intact); cmdline `slot_suffix=_a`; battery
  73 % charging over USB from the PC.
- Therefore HDMI/DP support is now **permanent in boot_a** (survives reboots);
  the temporary-boot workaround is no longer needed for HDMI.
- IMPORTANT for the deferred matched-kernel deployment (M2): the matched image
  must be rebuilt with this DP change set (panel DTB + DP-2 + ramoops), otherwise
  applying M2 would regress HDMI. The M1 module tree (`7.0.0-sm8150-panel`)
  remains installed and inert.

## 2026-11-22 11:31 local (06:31Z) — permanent HDMI validation: XFCE on internal AMOLED + external 2560x1080

- Fresh boot from the flashed `boot_a` (DP-2p image), boot ID
  `e7ccb31e-8dc5-49bc-92b0-608a0ca29bd7`, dock + HDMI monitor attached
  (OBSERVED):
  * `card0-DP-1`: connected, enabled, DPMS On, EDID 256 B, `modes` starts with
    **2560x1080**;
  * `card0-DSI-1`: connected, enabled; internal panel unaffected;
  * Xorg 1.21.1.26 (modesetting): `Output DSI-1 using initial mode
    1080x2340 +0+0` and `Output DP-1 using initial mode 2560x1080 +1080+0`
    (extended desktop 3640x2340);
  * XFCE session running (xfce4-session, xfwm4, xfce4-panel, xterm);
  * Type-C partner AMA (dock), `/etc/deviceinfo` still `38f45d3c…`, slot `_a`,
    battery 72 % discharging (bus-powered dock; charges when on the PC cable).
- Evidence: `artifacts/displayport/20261122-dp/permanent-hdmi-xfce-evidence-20261122.txt`,
  `xorg-permanent-20261122.log` (`2cbbd22f…`), `xorg-hdmi-20261122.log`
  (`29ebec20…`), `hdmi-xfce-evidence-20261122.txt`.
- State: Linux desktop with internal + external display is now the **default
  permanent configuration** on this device.

## 2026-11-22 11:38–11:45 local (06:38–06:45Z) — transient inner-display failure after permanent DP-2p boot; hard reset recovered (OBSERVED)

- After the permanent DP-2p boot (`e7ccb31e…`) with the dock + XFCE running, the
  inner AMOLED stopped updating; the phone ended in a hard reset
  (`androidboot.startupmode=hard_reset`, `androidboot.mode=reboot` in the new
  boot cmdline), new boot ID `d7584d3c-013c-4929-a168-1274d8f268ad`. Owner
  reports the screen works again now.
- Current boot evidence (read-only, saved in
  `artifacts/displayport/20261122-incident/display-state-after-freeze-20261122.txt`):
  DSI connected/enabled/DPMS On, backlight 1023/1023, DP connected at
  2560x1080, XFCE running; `pstore` empty (no ramoops record for the reset);
  exactly one DPU error: `[drm:dpu_encoder_helper_wait_for_irq] *ERROR*
  encoder is disabled id=33, callback=dpu_encoder_phys_cmd_ctl_start_irq,
  IRQ=[1, 9]` at t≈332 s; `dsi_err_worker: status=4` at 0.99 s (boot handoff,
  same as previous boots).
- Interpreted as a cmd-mode encoder commit/disable race class of failure
  (analysis in `docs/m2-dp2p-consolidation.md` §5), not a hardware fault.

## 2026-11-22 11:45–12:05 local (06:45–07:05Z) — M2 consolidated build with the DP-2p change set (offline; NOT deployed)

- Work package: consolidate the validated DP-2p configuration into a matched
  kernel+modules M2 build, preserve the DP-2p boot image as a protected
  reference (`45055780…`), and prepare everything offline.
- Build tree incident (transparently recorded): an intermediate docker run
  executed `make syncconfig` without `ARCH=arm64 LLVM=1`, which rewrote the
  tree `.config` for the host arch and caused a link failure. Fixed by copying
  the pinned `.config.panel-matched` (`498c7381…`) back into the tree,
  re-running `olddefconfig`/`syncconfig` (hash re-verified) and rebuilding.
- Final build (single kernel+modules build): release `7.0.0-sm8150-panel`,
  `Image-m2-dp2p.gz` `1ab5a8e1…` (version banner carries build #5/timestamp;
  `System.map` `2fde75cf…` identical to the earlier matched build → code
  layout unchanged), 825 modules installed with
  `STRIP=/usr/lib/llvm-19/bin/llvm-strip` (distro `strip` cannot handle
  AArch64), `depmod` OK, tarballs `d5957374…`/`068bce88…`.
- Module identity proof: every one of the 825 new `.ko.zst` files is
  byte-identical to the M1 tarball already installed on the device
  (`MODULE_CONTENT_IDENTICAL_TO_M1=YES`), i.e. the device already carries the
  exact M2 module set; the single-build BTF pair removes the need for
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH`.
- M2 boot image built from the Stage A baseline (read-only template) + matched
  kernel + the validated DP-2p DTB: `build/m2-dp2p/boot-m2-dp2p.img`
  `f92c067e…`, 27 590 656 B; verifier (`tools/m2/verify_boot_image.py`) PASS
  (kernel `1ab5a8e1…`, DTB `8d194490…`, ramdisk `6559c500…`, legacy SHA-1 id,
  Stage A cmdline).
- DTB semantic compare (`tools/m2/fdt_semantic_compare.py`): panel →
  DP-2p = 9 added nodes, 0 removed, 2 added props, 3 property changes, all
  inside the explicit allowlist → exit 0; protected nodes unchanged.
- Boot-deploy audit (read-only): `/etc/deviceinfo` `38f45d3c…` unchanged
  (`flash_kernel_on_update=false`, `deviceinfo_dtb="stage-a/…"`); boot-deploy
  functions hashes unchanged; `/boot` untouched; Stage A fallback image
  `3b55051b…` and Candidate B `1fa6dabb…` re-verified on host; slot B never
  touched.
- Investigation deliverables: DRM vblank source trace (fbcon flush waits for
  vblank on DSI crtc; skipped when X holds master; failures follow a cmd-encoder
  disable race) and hotplug/reprobe finding (kernel HPD + EDID work; mode list
  refreshes only on a userspace connector probe). Details in
  `docs/m2-dp2p-consolidation.md` §§5–6.
- **No flashing/reboot/package-install occurred on the device in this work
  package.** M2 deployment is pending explicit owner authorization.

## 2026-11-22 13:50–14:10 local (08:50–09:10Z) — M2 DP-2p pre-deployment safety review (offline + read-only; NO hardware action)

- Work package: resolve the remaining pre-deployment questions for M2 before
  requesting flash authorization. No rebuild, no flash, no reboot, no package
  install; `boot_a`, the M2 candidate and every rollback image were only read.
  Full report: `docs/m2-preflight-review.md`; evidence: `artifacts/m2-preflight/`.
- **Current device snapshot (read-only over the verified Wi-Fi SSH path,
  08:58–09:05Z):** boot `82a129c6-ea22-424f-b406-dfd4eab70a99` (started
  08:42:51Z via `startupmode=dc_charger`), kernel `7.0.0-sm8150 #2`, slot `a`,
  serial `37d5a1f7`, model OnePlus 7/`guacamoleb` (`prjname=18857`, hw 14).
  `boot_a` still holds the validated DP-2p image `45055780…`.
- **Battery/power:** capacity 65 % → 68 % during the audit while the charger was
  online (pm8150b 4.93 V/97 mA, Type-C PD 5 V/3 A) → net-charging;
  `qcom-battery` reported "Discharging" (known reporting quirk); battery
  24.0 °C, CPU ≤ 39.6 °C, load 0.06. **Still below the then-current 80 %
  flash gate** — a fresh measurement is mandatory before any future flash.
  *(Superseded 2026-11-22 15:05: the owner set the minimum battery capacity
  to 60 %; see the policy-update entry at the end of this journal.)*
- **Initramfs audit (offline, `tools/m2/audit_initramfs_m2.py`):** the ramdisk in
  `boot-m2-dp2p.img` is the Stage A initramfs byte-identically
  (`6559c500…`, zstd newc cpio, 10 464 295 B) and identical to the DP-2p boot
  image ramdisk. It bundles only 3 modules (evdev/uinput/xfs) for
  `7.0.0-sm8150`; no early-boot script contains a hardcoded `7.0.0-sm8150`
  string (0 hits); the only `/lib/modules` reference (`load_modules
  /lib/modules/initramfs.load`) is dead code because this self-contained
  initramfs jumps to `init_2nd.sh` at `init:45`. On the effective path every
  module load is guarded (`modprobe libcomposite || true`,
  `modprobe loop || true`, `if ! modprobe "$type"`), and UFS, loop, ext4, USB
  gadget/NCM/DWC3, DRM and ramoops are all built into the M2 kernel (=y,
  verified from `config-m2-dp2p.aarch64`). Empirical proof: the exact same
  initramfs boots and mounts the loop-mounted UFS rootfs on this unit today.
  Verdict: **M2 cannot break rootfs discovery or the recovery path through the
  reused initramfs.**
- **Rootfs module tree (read-only):** `/lib/modules/7.0.0-sm8150-panel` =
  825 `.ko.zst`, 17.9 MB, depmod metadata regenerated on-device 04:44Z
  (`modules.dep` 91 146 B, `.dep.bin` 127 839 B, `.alias*`, `.builtin*`,
  `.softdep`, `.symbols*`). A SHA-256 manifest of the device tree (captured
  read-only) is **byte-identical to the M2 module archive** (825/825 matches);
  the M1 and M2 hash lists are identical. Container ELF audit of all 825
  modules (`tools/m2/module_elf_audit.py`): every module reports
  `vermagic=7.0.0-sm8150-panel SMP preempt mod_unload aarch64` and has a `.BTF`
  section (magic 0xeb9f v1); no ELF parse failures; dependency chains
  (`ath10k_snoc → ath10k_core,qcom_common`, `hci_uart → bluetooth,btbcm,btqca`)
  resolve. Old `7.0.0-sm8150` tree (826) untouched.
- **Checksums re-computed (all match, `m2-preflight-verification.txt`, 109
  checks ALL PASS):** DP-2p boot `45055780…`; M2 boot `f92c067e…`
  (27 590 656 B); M2 kernel `1ab5a8e1…` (+ uncompressed `4a6a018a…`);
  DP-2p DTB `8d194490…`; module archives `d5957374…`(zst)/`068bce88…`(tar);
  Candidate B `1fa6dabb…`; Stage A `3b55051b…`; slot-B `boot_b` `09f1d4fe…`,
  `dtbo_b` `9ddc90cf…`, `vbmeta_b` `b2b06153…` (host backups re-verified).
  The M2 boot header is legacy v0/page 4096, cmdline byte-identical to DP-2p,
  ramdisk byte-identical, appended DTB **byte-identical to the validated DP-2p
  DTB** (878 nodes), kernel release `7.0.0-sm8150-panel` (banner `#5 … 06:56:08Z`),
  size 27.5 MB ≤ `boot_a` 0x6000000. DTB assertions all pass: UFS HS-G3
  `limit-hs-gear=3`, BT UART13/wcn3990 identical to the validated `bt-fix1`
  (no GPIO46 wake IRQ), MPSS/WLFW/Wi-Fi, DSI panel@0, Type-C/FSA4480/DP
  alt-mode, DP controller `okay`, ramoops@a9800000, Stage A bootargs and the
  loop0p1/loop0p2 storage layout. Kernel-config delta vs DP-2p is exactly 2
  lines (`CONFIG_LOCALVERSION`, `CONFIG_MODULE_ALLOW_BTF_MISMATCH` off).
- **Display incident reassessment:** no log exists from the freeze window —
  `logbookd` crashed (its DB's last write is 06:24:33Z, before the freeze boot
  at 06:26Z), there is no journald, `/var/log/dmesg` is per-boot and root-only,
  and `/sys/fs/pstore` is root-only and was **never** read as root. The earlier
  handoff statement "pstore empty" was a permission-limited read as `pmos` and
  is corrected. `androidboot.startupmode=hard_reset` also occurs on ordinary
  Stage A boots, so it does not prove a watchdog; the OpenRC watchdog service is
  not started and no process holds `/dev/watchdog` (userspace-watchdog reset
  excluded). Hardware watchdog/PMIC/SoC reset, owner-forced power-off and a
  display-triggered reset remain possible; freeze scope (DSI-only vs complete
  system freeze) is unknown. Plausible contributor remains the known fbcon/
  vblank cmd-encoder commit race (43 vblank timeouts in the DP-2p temporary
  session; one `dpu_encoder_helper_wait_for_irq … encoder is disabled` error at
  t≈332 s in the post-incident boot), but it is unproven as the reset cause.
  **M2 has identical display code, config and DTB → no freeze fix is claimed.**
- Other live observations: ramoops registers and persists printk
  (`0x400000@0xa9800000`, ecc 0); 10 SMMU context faults in one burst at
  t≈1.00 s (boot framebuffer hand-off, SIDs 0x800/0xc20) and none later; no
  DPU/DSI/vblank/clk warnings in the current boot; only SSH peer is the audit
  host; boot-deploy protection `/etc/deviceinfo 38f45d3c…` intact; no competing
  agent.
- Recommendation recorded: **conditional GO** for one controlled M2 flash test,
  gated on a fresh battery check (≥ 80 % at the time; **superseded 2026-11-22
  15:05 by the owner's ≥ 60 % policy** — see the policy-update entry at the end
  of this journal), stable power, a verified direct fastboot link, image/rollback
  hash re-checks and armed runtime monitoring; flash and
  reboot need separate owner authorization; rollback = re-flash DP-2p
  `45055780…` (or Candidate B / Stage A) to `boot_a`, never a slot switch. No
  hardware action taken.

## 2026-11-22 14:20–14:35 local (09:20–09:35Z) — M2 final preparation for the controlled test (read-only; NOT authorized, NOT executed)

- Work package: prepare everything for the single controlled M2 test requested
  by the owner, without flashing or rebooting. Runbook created:
  `docs/m2-deployment-runbook.md` (GATE A flash / GATE B reboot / GATE C core
  validation / GATE D dock+displays / GATE E monitoring, with stop conditions
  and rollback).
- **GATE-A preflight 15/15 PASS** (`artifacts/m2-preflight/gate-a-preflight-20261122.txt`):
  Wi-Fi and USB SSH reachable; direct PC USB cable confirmed from both sides
  (phone `usb0` 172.16.42.1, host `UsbNcm Host Device #2` 172.16.42.2; Type-C
  partner is not the AMA dock, no DP/hub devices, DP-1 disconnected); battery
  **78 % and rising** (65→68→74→76→78 % this session), charger `online=1`
  "Charging" 4.93 V, battery 24.0 °C; serial `37d5a1f7`, OnePlus 7
  `guacamoleb`, slot `_a`, kernel `7.0.0-sm8150`, DP controller `okay` (DP-2p
  image still in `boot_a`), `boot_a` 196 608 sectors = 100 663 296 B, UFS
  `limit-hs-gear=3`; only the audit host's SSH peers, no X, no competing agent.
  A local `tty1` session (c15, seat0) came up at t≈2259 s, consistent with the
  owner at the device — physical presence itself remains owner-confirmed.
- **Baseline preservation:** `tools/m2/record-baseline.ps1` re-hashed all 14
  protected artifacts → **ALL MATCH**:
  `artifacts/m2-preflight/baseline-manifest-20261122.txt` (M2 `f92c067e…`,
  DP-2p `45055780…`, M2 kernel `1ab5a8e1…`, DP-2p DTB `8d194490…`, module
  archives `d5957374…`/`068bce88…`/`fe6c571a…`, Candidate B `1fa6dabb…`,
  Stage A `3b55051b…`, slot-B `boot_b`/`dtbo_b`/`vbmeta_b`, M2 config
  `498c7381…`, Stage A DTB `e23b31e0…`). Device `/lib/modules/7.0.0-sm8150-panel`
  re-checked against the M2 archive: 825/825 byte-identical in a second,
  independent read-only snapshot; old `7.0.0-sm8150` tree (826) untouched;
  `/etc/deviceinfo` `38f45d3c…` and `/boot` stage-a DTB unchanged.
- **Crash diagnostics prepared:** `tools/m2/capture-dmesg.ps1` (poll-based
  kernel-log capture, UTC timestamps, reboot detection via boot_id/line-count,
  reconnect loop; self-tested: 738-line initial dump + incremental lines) and
  `tools/m2/capture-heartbeat.ps1` (5 s heartbeat: boot_id, uptime, battery,
  thermal, wlan, DSI DPMS, DP status; self-tested). `tools/m2/root-pstore-capture.sh`
  is ready for a one-command owner run: pstore is root-only and `sudo` is
  interactive for `pmos`, so the root read has **not** been done yet — this is
  the only outstanding diagnostic step. Ramoops stays registered
  (`0x400000@a9800000`, ecc 0) and no records were cleared.
- **New incident evidence:** the DPU cmd-encoder error
  (`dpu_encoder_helper_wait_for_irq … encoder is disabled id=33 … ctl_start_irq`)
  recurred on the current healthy boot at t≈2248.9 s, immediately after a
  Bluetooth HID reconnect; the system remained fully alive (dmesg, Wi-Fi and USB
  SSH, sessions, DSI connected/enabled). The error class alone is therefore not
  sufficient to explain the freeze; the freeze cause remains unknown and M2 is
  not a fix.
- **Remaining blocker:** explicit owner authorization for GATE A (one
  `fastboot flash boot_a build/m2-dp2p/boot-m2-dp2p.img`) and separately for
  GATE B (reboot), plus owner confirmation of physical presence / optional root
  pstore read. No flash, reboot, service restart or persistent configuration
  change was performed.

## 2026-11-22 15:05 local (10:05Z) — owner policy update: battery minimum 80 % → 60 % for controlled hardware operations

- Owner decision: the minimum battery capacity for controlled hardware
  operations is now **≥ 60 %** (previously 80 %). Applied to the M2 preflight
  and documentation; the previously reported 78 % already satisfies the revised
  threshold, but a fresh measurement immediately before any flash remains
  mandatory.
- Updated: `tools/m2/preflight-gate.ps1` (threshold 60 %, plus explicit
  voltage-stability and safe-temperature checks), `docs/m2-deployment-runbook.md`
  (policy block, GATE A precondition, monitoring stop criteria),
  `docs/m2-preflight-review.md` (battery gate + GATE A precondition),
  `docs/SESSION_HANDOFF.md` §18. `AGENTS.md` requires a fresh battery reading
  but defines no numeric threshold, so it required no change.
- Preserved unchanged: SHA-256 verification of M2 and rollback images, device
  identity `37d5a1f7`, active slot A, rollback readiness, strict Android slot-B
  protection, no slot switch, separate GATE A/GATE B authorizations.
- Revised preflight re-run (full output
  `artifacts/m2-preflight/gate-a-preflight-20261122.txt`): all checks PASS;
  battery well above the new floor and net-charging. No flash, reboot, service
  restart or persistent configuration change was performed.

## 2026-11-22 15:15–15:40 local (10:15–10:40Z) — restricted passwordless sudo prepared (OFFLINE; NOT installed)

- Owner request: least-privilege passwordless sudo for recurrent diagnostics
  (pstore/ramoops first), explicitly without `NOPASSWD: ALL` and without any
  handling of the sudo password.
- **Privilege analysis (OBSERVED, read-only):** active sudo is **sudo-rs
  0.2.15** (`/usr/bin/sudo`, setuid; `sudo-rs-0.2.15-r0` +
  `postmarketos-base-sudo-rs-79-r0`; classic sudo not installed). `/etc/sudoers`
  `0440 root:root 503 B` from `postmarketos-base-sudo-rs`, contains
  `@includedir /etc/sudoers.d` (upstream pmOS template); `/etc/sudoers.d`
  `0755 root:root`, empty. `pmos` in `wheel`, but the prepared policy targets
  `pmos` directly. Root-only diagnostics inventory recorded (pstore, `/var/log/dmesg`,
  `/sys/kernel/debug`, `boot_a` block device, etc.); pstore/debugfs/block reads
  are denied to `pmos` today.
- **Prepared artifacts (reviewed):**
  `tools/m2/pstore-export-ro` (3156 B, `c347e53b…d188c`, root:root 0755 target;
  no arguments, fixed `/bin/*` paths, `set -f`, `cd /`, reads only
  `/sys/fs/pstore` + stat/clock, never clears or writes, `PSTORE-EXPORT-RO v1`
  archive with per-record size/SHA-256 and byte-exact base64);
  `tools/m2/sudoers/90-pmos-agent-diagnostics` (831 B, `86f9a8d3…08b8`,
  root:root 0440) with exactly
  `pmos ALL=(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""`;
  generator `tools/m2/build-installer.py`; self-contained installer
  `tools/m2/install-pstore-helper.sh` (11152 B, `6494f747…2207c`, embeds both
  files, hash-verifies them into a root-only temp dir, checks the `/etc/sudoers`
  includedir and parent-dir ownership/permissions, runs `visudo -c -f` +
  `visudo -c` and positive/negative functional tests, rolls back on failure);
  host wrapper `install-pstore-helper.ps1`; uninstaller
  `uninstall-pstore-helper.sh`; capture/verify `collect-pstore.ps1` +
  `verify-pstore-capture.py`.
- **Verification:** arm64 Alpine container with the same sudo-rs 0.2.15 and the
  pmOS sudoers template reproduced — `visudo` OK, non-tty `sudo -n` runs the
  helper as `pmos`, argument/shell/`cat /etc/shadow` denied, `sudo -n -l` shows
  exactly the one entry, installer idempotent, uninstaller removes the grant,
  fake binary records captured and verified byte-exactly. Evidence:
  `artifacts/m2-preflight/container-test/`, `container-test-output.txt`,
  `container-install-output.txt`.
- **Live phone NOT modified (OBSERVED):** `/usr/local/sbin` and the drop-in are
  absent, `/etc/sudoers` unchanged (0440, 503 B, mtime 2026-11-15), `sudo -n`
  still fails, boot_id unchanged, no reboot.
  Evidence: `artifacts/m2-preflight/device-unmodified-20261122.txt`.
- M2 runbook crash-diagnostics step now prefers the restricted helper
  (`collect-pstore.ps1`) once approved/installed, keeping the interactive capture
  as fallback. Passwordless sudo is not flash authorization: GATE A and GATE B
  remain separately authorized. Future helper expansion (boot_a hash, dmesg
  export, DRM debugfs, UFS health) is proposed only.

## 2026-11-22 15:41–15:45 local (10:41–10:45Z) — restricted helper installed by owner; pstore captured; preflight 17/17

- Owner authorized and ran `tools/m2/install-pstore-helper.ps1`; installer output:
  embedded hashes verified, `/etc/sudoers` includedir present, files installed
  (helper 755 root:root 3156 B `c347e53b…d188c`; drop-in 440 root:root 831 B),
  parent dirs root:root 0755, `visudo -c -f` + `visudo -c` parsed OK, functional
  tests passed. Transcript: `artifacts/m2-validation/install-pstore-helper-20261122-154128.log`.
- pmos policy now shows `(ALL) ALL` (pre-existing wheel rule, password-gated) plus
  `(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""`. Independent read-only
  verification: `artifacts/m2-validation/helper-install-verify-20261122.txt` —
  helper hash matches, positive capture runs without password, argument/shell/
  `cat /etc/shadow`/`ls /root` all denied rc=1; `sudo -n /bin/true` fails (wheel
  rule still requires password); staged `/tmp/m2-install-*.sh` removed.
- **pstore capture:** `artifacts/m2-validation/pstore-20261122-154229.txt` —
  `TOTAL_FILES 0`, `TOTAL_BYTES 0`, verifier `VERIFY PASS`. Ramoops registered
  (4 MiB; record/console 0x40000, pmsg 0x200000) but empty → no pre-reset record
  available for the display-freeze investigation; freeze remains UNKNOWN.
  Read-only capture, nothing cleared.
- **Wrapper bug fixed:** `ssh -t`'s "Connection to … closed" on stderr aborted
  the PowerShell wrapper after the successful install; now native calls run with
  `Continue`, judged by exit code, staged file cleanup in `finally`; syntax-checked.
- **GATE-A preflight re-run** (`10:44:33Z`, `gate-a-preflight-20261122-after-helper.txt`):
  **17/17 PASS** — battery 89 %, 24.0 °C, voltage stable, slot `_a`, serial
  `37d5a1f7`, `boot_a` 100663296 B, DP okay, UFS HS-G3, 14/14 hashes, 2 peers.
  `boot_a` untouched; device still in Linux. GATE A flash and GATE B reboot
  remain separately unauthorized.

## 2026-11-22 15:56–15:59 local (10:56–10:59Z) — GATE A executed: M2 written to boot_a

- Owner confirmed GATE A authorization and put the phone into fastboot manually.
  Exactly one flash performed; no retry; no slot switch; no other partitions.
- Pre-check (all PASS): `fastboot devices` sole device `37d5a1f7`; `current-slot: a`;
  `partition-size:boot_a: 0x6000000` (100 663 296 B); `partition-type:boot_a: raw`;
  `product: msmnile`; `unlocked: yes`; `battery-voltage: 4266` mV (fastboot does
  not expose SoC/temp; last Linux measurement 89 %, 24.0 °C, charger online,
  voltage stable). M2 image SHA-256 recomputed
  `f92c067e…a04b95` (27 590 656 B) — matches authorized value; DP-2p rollback
  image `build/matched/boot-dp2p-btf.img` 27 586 560 B `45055780…035df2` matches.
- Command and full output (`artifacts/m2-validation/gate-a-flash-20261122.txt`):
  `fastboot -s 37d5a1f7 flash boot_a build\m2-dp2p\boot-m2-dp2p.img` →
  Sending OKAY 0.690 s, Writing OKAY 0.145 s, total 0.867 s, **exit 0**.
- Post-flash (`gate-a-postcheck-20261122.txt`): still fastboot `37d5a1f7`,
  `current-slot: a`, `partition-size:boot_a: 0x6000000`, `product: msmnile`.
  Read-back hash not available in fastboot (ABL limitation); possible after boot.
- Device remains in fastboot; **GATE B (reboot) not authorized**. Rollback path
  unchanged: DP-2p `45055780…` → Candidate B → Stage A, single `flash boot_a`
  each, never slot switch.

## 2026-11-22 16:01–16:05 local (11:01–11:05Z) — first M2 boot; GATE C PASS

- Owner rebooted manually (GATE B physical action; no agent reboot, no retry).
  USB NCM came up first, Wi-Fi a little later.
- boot_id `919c2b43…`; kernel **`7.0.0-sm8150-panel #5 SMP PREEMPT Sun Nov 22
  06:56:08 UTC 2026`**; serial `37d5a1f7`, slot `_a`; rootfs `/dev/loop0p2`
  ext4 rw; `/boot` `/dev/loop0p1` ext2.
- GATE C checks all PASS: 825 modules in `/lib/modules/7.0.0-sm8150-panel`,
  `vermagic` matches (`hid_generic` sample), no module errors; USB NCM + USB SSH
  work (172.16.42.1); Wi-Fi connected (`Izya12_5G`, 10.187.1.109) and Wi-Fi SSH
  works; `hci0` UART UP RUNNING, bluetoothd running; DSI connected/DPMS On,
  DP-1 disconnected (no dock); UFS host0 with `limit-hs-gear=3`; panic/oops/
  call-trace = 0, DPU irq errors = 0, vblank timeouts = 0, `[drm:]` errors = 0;
  the 10 SMMU context faults at t≈0.88 s match the DP-2p baseline boot signature
  (framebuffer iova 0x9c000000), not a regression; battery 90 % charging 24.0 °C,
  CPU ≤43.4 °C; OpenRC services started; `/etc/deviceinfo 38f45d3c…` intact,
  `flash_kernel_on_update="false"`; `/boot` files unchanged from Nov 21 (M2 was
  flashed directly, boot-deploy on update still disabled).
- Restricted pstore helper survived the reboot and works (`sudo -n`, 0 records).
- GATE E monitoring started on the host (dmesg stream + 5 s heartbeat).
- Next: GATE D needs owner's dock/HDMI connection, desktop session and explicit
  authorization; no further flash/reboot authorized. Rollback: DP-2p `45055780…`.

## 2026-11-22 16:07–16:20 local (11:07–11:20Z) — dock/HDMI up; XFCE autostart prepared (root step pending)

- Owner attached the USB-C dock + HDMI monitor. OBSERVED over Wi-Fi SSH (USB NCM
  disappears while the dock is connected): `card0-DP-1 connected/enabled/DPMS On`
  (12 modes, EDID max 1024x768 through `343c:0000` USB-C Digital AV Adapter +
  GenesysLogic hubs), `card0-DSI-1 connected/enabled`.
- GUI stack present without a display manager: `xfce4` 4.20, `xorg-server`
  21.1.26, `xinit`, `xterm`, `xf86-video-fbdev`, `modesetting_drv.so`,
  `dbus-run-session`; BusyBox getty on tty1–6; util-linux `agetty` with
  `-a/--autologin` available; `/bin/login -f` supported.
- Autostart design: inittab tty1 → `agetty -a pmos -J tty1 38400 linux`; user
  files `~/.profile`, `~/.xinitrc` (xterm-pty wrapper — plain `startxfce4`
  reproduced the 09:25 SIGTTIN stop; xterm + `</dev/null` is the proven Gate 5
  pattern), `~/.xfce-session`; escape hatches `~/.xfce-autostart-disabled`,
  Ctrl+Alt+F2, inittab backup rollback. Docs: `docs/desktop-autostart.md`.
- `tools/m2/deploy-xfce-user-files.ps1`: three user files written with backup of
  any pre-existing file and device-side SHA-256 verification — PASS.
- A trial `startx` over SSH was refused by `Xorg.wrap` ("Only console users are
  allowed to run the X server") — expected; the console autologin path is the
  real test.
- Root step prepared but **not executed** (needs owner's sudo password):
  `tools/m2/install-xfce-autostart-root.ps1` stages
  `install-xfce-autostart-root.sh` (`161db19d…`), backs up `/etc/inittab`,
  validates the edit, `kill -HUP 1`, polls for XFCE and prints a verification
  report; rolls back on failure. No reboot/flash performed; kernel still
  `7.0.0-sm8150-panel`.

## 2026-11-22 16:15–16:20 local (11:15–11:20Z) — XFCE autostart active on tty1; GATE D PASS

- Owner ran `tools/m2/install-xfce-autostart-root.ps1` with the sudo password.
  Root script backed up `/etc/inittab` to
  `/etc/inittab.bak-xfce-20261122-111538`, replaced only the tty1 line with
  `tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux`, validated all other
  inittab lines, `kill -HUP 1`. Transcript:
  `artifacts/m2-validation/xfce-autostart-install-20261122-161532.log`.
- OBSERVED after reload (no reboot): XFCE autostarted on tty1 through the same
  chain a boot uses (agetty autologin → login shell → `~/.profile` →
  `startx`): Xorg `modeset(0)` on vt1, xterm-pty wrapper, then `xfce4-session`,
  `xfwm4`, `xfce4-panel`, `xfdesktop`, `xfsettingsd`, `xfce4-power-manager`,
  `tumblerd`. **0 stopped (`T`) GUI processes** — the xterm-pty wrapper avoided
  the 09:25 SIGTTIN failure.
- Displays: `card0-DSI-1` 1080x2340 connected/enabled/DPMS On;
  `card0-DP-1` **2560x1080** connected/enabled/DPMS On (external ultrawide via
  the dock). `DISPLAY=:0 xset q` responds; session `c722` on `seat0/tty1` active
  (`CanGraphical=yes`).
- Xorg `(EE)` = 4, all benign BT-mouse event-lag warnings; no driver/module
  errors. Kernel: panic/Oops/call-trace 0, vblank timeouts 0, one `[drm:]`
  error — the known `dpu_encoder_helper_wait_for_irq … encoder is disabled
  id=33` at t=332 s (dock hotplug, **before** X at t≈866 s) with **no freeze**;
  SMMU 10 boot-handoff faults unchanged.
- Power: 87 % Discharging (dock AV adapter `343c:0000` does not pass PD
  charging), 3.83–3.86 V, 24 °C battery, CPU ≤46 °C. USB NCM to PC is
  unavailable while the dock occupies the port; Wi-Fi SSH works.
- Autostart escape hatches: `touch ~/.xfce-autostart-disabled`, Ctrl+Alt+F2,
  inittab backup + `kill -HUP 1`. Docs: `docs/desktop-autostart.md`.
- No reboot/flash; kernel remains `7.0.0-sm8150-panel`. Monitoring
  (dmesg stream + 5 s heartbeat) still running for GATE E.

## 2026-11-22 16:21 local (11:21Z) — owner confirms desktop works; GATE D closed, GATE E observing

- Owner confirmed visually: XFCE desktop and input work on the external monitor
  and the phone.
- Read-only snapshot: boot `919c2b43…`, uptime 1193 s, kernel
  `7.0.0-sm8150-panel`, Xorg/XFCE up, 0 stopped GUI processes, session
  `c722 pmos seat0 tty1 active`, DSI-1 + DP-1 connected (2560x1080), panic/Oops 0,
  vblank timeouts 0, one known DPU irq error at t=332 s (dock hotplug, before X,
  no freeze), SMMU 10 baseline, battery 85 % Discharging 3.81 V 24 °C, CPU max
  51.1 °C, load 0.30.
- Persistent device changes (all reversible): inittab tty1 agetty autologin
  (backup exists), three user autostart files, restricted pstore helper +
  sudoers drop-in. No packages installed for the desktop; no flash/reboot in the
  autostart step; M2 `boot_a`/slot A and slot B untouched.
- Gates: A PASS, B PASS (owner action), C PASS, D PASS; E (long-run) observing via
  host dmesg stream + 5 s heartbeat. Freeze incident still unexplained; M2 does
  not fix it.

## 2026-11-24 — owner follow-up on XFCE rotation and dock charging

- **OBSERVED (owner report):** the internal display froze while the owner was
  trying to rotate it in XFCE Display settings. The action identifies the
  trigger for the earlier incident. The failure mechanism and the result of
  repeating that transition on M2 remain open.
- **OBSERVED (owner report):** the phone charges slowly through the dock.
  **INFERRED (owner assessment):** the dock's power consumption reduces the
  power available to the phone. Charge rate, hardware identifiers and load
  were not measured in this report. The recorded discharging snapshots
  describe their original test sessions.
- The owner reported no further subsystem tests in this follow-up. The
  targeted rotation and charging checks are in the
  [hardware support roadmap](hardware-support-roadmap.md).

## 2026-11-24 07:56–07:58 local (02:56–02:58Z) — hardware roadmap stage 1 baseline

- **OBSERVED (live, read-only):** verified Wi-Fi and USB NCM SSH to the same
  GM1901, slot A, Nura edge and M2 kernel `7.0.0-sm8150-panel #5`. XFCE and
  Xorg running; DSI enabled at 1080×2340, DP disconnected, battery 92%.
  Saved XFCE dock profile inspected separately from live DRM state.
- **OBSERVED (historical):** a continuous docked heartbeat series from the
  earlier M2 run covers 18 min 37 s with both connectors active by the
  recorded DPMS/status fields and battery 91% → 84%. This records one
  configuration and leaves the owner's later slow-charging setup to verify.
- **OBSERVED (offline):** selected OEM DTBO data describes Synaptics S3706
  on I²C17 at `0x20`; M2 has RMI4 disabled. Driver compatibility remains
  **INFERRED**. No touchscreen trial image was booted.
- **OBSERVED (02:59Z, live, read-only):** the dock enumerated and DP was
  connected/enabled alongside DSI. DP EDID was empty and fallback modes were
  listed. The phone reported USB host / power source, battery 91% Discharging
  and charger offline in three samples. The powered configuration and
  physical picture still need owner confirmation before the rotation test.
  Gate E remains part of final acceptance.
  [Evidence and configuration](evidence/2026-11-24-hardware-stage1.md)

## 2026-11-24 08:01–08:02 local (03:01–03:02Z) — empty EDID reproduced with second dock

- **OBSERVED:** the owner reproduced the missing resolution and refresh
  choices with a second dock (`1a86:809d` hub and `1a86:5394` Ethernet).
  The same M2 boot remained reachable by Wi-Fi. All eight snapshots showed
  connected DP, a zero-byte EDID and fallback modes. The kernel logged
  `msm_dp_bridge_get_modes: failed to get DP sink modes, rc=0` twice on
  attachment. Phone remained USB host / power source with the charger offline.
- Current result establishes a native mode-discovery failure on both dock
  setups. Keep rotation pending while the monitor/HDMI path is isolated.
  Local LG EDID verified offline as a possible runtime workaround.
  [Second-dock evidence](evidence/2026-11-24-hardware-stage1.md#second-dock-03010302-utc)

## 2026-11-24 08:06 local (03:06Z) — Debian impact and live DP configuration checked

- **OBSERVED (owner report):** the same LG works from the PC and previously
  supplied this phone with its supported modes.
- **OBSERVED:** the running pmOS boot is M2 on slot A, started at
  2026-11-23 14:33:10Z. All 130 checked live Type-C/USB/DP device-tree
  properties match the original DP-2p DTB. Offline the Debian XFCE RAM image
  contains that same M2 kernel and DTB. The Debian records show transient
  EDID override and the same DP mode-discovery failure before rotation.
- **INFERRED:** the observed history favors an intermittent EDID failure in
  the shared display path. A persistent change to pmOS DP configuration from
  the Debian trials has no supporting evidence in this comparison. Fresh
  `boot_a` readback was unavailable in the unprivileged session.
  [Comparison evidence](evidence/2026-11-24-hardware-stage1.md#cross-project-comparison-0306-utc)

## 2026-11-24 08:10–08:11 local (03:10–03:11Z) — native LG EDID returns on dock-attached reboot

- **OBSERVED:** after the owner rebooted with the dock attached, the new
  slot-A M2 boot `b56a3630…` returned over Wi-Fi. Five samples showed a
  256-byte EDID. It decodes as LG HDR WFHD with valid checksums and a
  preferred 2560×1080 @ 59.978 Hz timing. DRM listed 37 mode entries.
- Xorg selected 1080×2340 on DSI and 2560×1080 on DP at startup, and XFCE
  was running. **OBSERVED (owner confirmation):** the desktop is visible on
  the LG, and XFCE again offers resolution and refresh-rate choices. The
  active refresh rate was not measured independently.
- **INFERRED:** native mode discovery can succeed on the existing build
  during a dock-attached boot. Hotplug reliability remains open.
  [Reboot evidence](evidence/2026-11-24-hardware-stage1.md#owner-reboot-with-dock-attached-03100311-utc)

## 2026-11-24 08:22 local (03:22Z) — instrumented 90° DSI rotation FAILED

- **OBSERVED:** on M2 boot `67d1b5e2…`, host capture recorded one XFCE profile
  delta, `DSI-1 Rotation 0 → 90`, with DP held at 2560×1080 @ ~59.98 Hz.
  ~0.345 s after Apply arrived on the host, the kernel stream recorded
  display SMMU translation faults with SIDs `0x800` and `0xc20`.
- **OBSERVED:** the owner reports both screens black. All three capture
  streams and a fresh SSH attempt timed out. KMS/atomic debug mask activation
  was not independently confirmed. Host logs were preserved.
- **INFERRED:** the captured signature shifts the investigation toward display
  scanout mappings during the rotation reconfiguration. The precise
  failing buffer/plane remains unknown. Further rotation attempts paused.
  [Evidence and timing](evidence/2026-11-24-dsi-rotation-90.md)
- **OBSERVED (03:25:58Z):** owner reboot restored Wi-Fi SSH and slot-A M2
  (`bec73d54…`). DSI and DP enabled, DP EDID 256 bytes, XFCE up and DSI
  rotation 0° in its active profile. Restricted pstore export verified:
  zero records, zero bytes.

## 2026-11-24 — offline DSI rotation source and upstream route comparison

- **OBSERVED (source):** M2's SM8150 catalogue has no SSPP inline rotation.
  X.Org 21.1.26 modesetting uses a separate rotation BO/FB. The M2 display
  unpin path and actual IOVA teardown are distinct.
- **UPSTREAM (OnePlus 7 Pro / guacamole):** auto-rotation worked in
  Phosh/Phoc. The checked sensor patch changes FastRPC allocation. The
  checked panel patch handles Pro DSC/DSI. Their base 6.17 functions for
  atomic commit, framebuffer lifetime and DPU wait retain the same key
  sequence as M2. The Pro result adds a comparison path for GM1901.
- Tracepoint names checked against M2's System.map. Review separates stale
  scanout, new shadow layout and mapping/context hypotheses. No new device
  trial was undertaken. [Source review](displayport/dsi-rotation-source-review.md)

## 2026-11-24 14:33 local (09:33Z) — owner returned the device to slot A

- **OBSERVED:** device `37d5a1f7` was in recovery on `_b`. In a fresh
  bootloader fastboot session `current-slot=b`, `slot-unbootable:a=yes`,
  `has-slot:boot=yes` and battery voltage was 4195 mV.
- At the owner's explicit request, the owner ran `fastboot -s 37d5a1f7
  set_active a` and reported `OKAY`. Read-only fastboot verification found
  `current-slot=a` and `slot-unbootable:a=no` before the owner rebooted.
  No image was flashed and no partition was erased.
- **OBSERVED at 09:33:59Z:** pinned USB SSH verified Linux
  `7.0.0-sm8150-panel #5`, Nura edge, `androidboot.slot_suffix=_a`,
  boot ID `ce50fa86-dc34-40fb-845f-436706dcaddb`, battery 82%. The owner
  confirmed Linux booted. The reason A had become unbootable remains open.

## 2026-11-24 14:52 local (09:52Z) — Wayland trial prepared, installation pending

- **OBSERVED (read-only):** same M2 slot-A boot with XFCE on tty1 and USB
  and Wi-Fi SSH. Battery 87%, PC cable attached, DP disconnected, tracefs
  mounted. Sway and Foot absent. Exact APK simulation selected 16 added
  packages without a kernel package or an existing package upgrade.
- Prepared a separate Sway/Pixman configuration and an allowlisted
  tracefs collector. Host checks matched eleven tracepoint symbols in
  M2. The phone shell parsed the collector without executing it.
- Package installation and baseline native DRM startup are pending.
  Rotation remains a separate hardware decision.
  [Trial preflight and stages](displayport/wayland-rotation-trial.md)

## 2026-11-24 16:02–16:03 local (11:02–11:03Z) — Sway installation and headless check PASS

- Owner installed the reviewed 16 packages. The running M2 slot-A boot
  `ce50fa86…`, XFCE session and device package remain present. USB and
  Wi-Fi SSH responded, battery 95%, DP disconnected with the PC cable.
- Staged config and trace helper in a private `/tmp` directory and matched
  host hashes. The actual Sway 1.12 binary passed config validation. An
  isolated headless Pixman session accepted a 90° transform and return
  to normal on its virtual output, then exited.
- Pending: owner attaches the dock with LG, verify native EDID and
  independent Wi-Fi SSH, then run the unrotated Sway DRM baseline on tty2.
  [Wayland trial record](displayport/wayland-rotation-trial.md#owner-run-stages)

## 2026-11-24 16:11 local (11:11Z) — Wayland preflight stopped on empty LG EDID

- **OBSERVED:** after dock attach the owner saw the internal display and
  a black external monitor. Wi-Fi SSH remained available, DP was marked
  connected/enabled, EDID was zero bytes and only fallback modes were
  listed. Kernel logged `failed to get DP sink modes`. XFCE remained the
  active graphical session. The Sway DRM trial had not started.
- Archived LG EDID was staged and hash-verified for a possible temporary
  recovery. No override was applied.
  [Wayland trial record](displayport/wayland-rotation-trial.md#owner-run-stages)

## 2026-11-24 16:14 local (11:14Z) — Removing dock power recovered fallback LG video

- **OBSERVED:** the owner reported that the LG disappeared after the
  HDMI reconnect. Disconnecting external power from the dock restored
  a visible low-resolution image. Wi-Fi SSH verified the same M2 slot-A
  boot. `DP-1` was connected/enabled, EDID remained at zero bytes and only
  fallback modes were listed. The active XFCE profile reported 640×480
  at 59.94 Hz, rotation 0. The phone was discharging at 95%.
- A runtime-only test with the verified EDID from this same LG was
  proposed for the owner terminal. The mode list and physical
  2560×1080 at about 59.98 Hz need confirmation before the Sway baseline.
  [Wayland trial record](displayport/wayland-rotation-trial.md#owner-run-stages)

## 2026-11-24 16:35 local (11:35Z) — Runtime EDID loaded and RandR modes refreshed

- **OBSERVED:** the owner applied the archived LG EDID and reported
  the target mode was still absent. Wi-Fi SSH on the same slot-A M2
  boot showed the input's exact 256-byte EDID and SHA-256 in DRM,
  with 2560×1080 listed. The running Xorg returned five fallback modes
  via `XRRGetScreenResourcesCurrent`, including active 640×480 at
  59.94 Hz.
- **OBSERVED:** a single `XRRGetScreenResources` query refreshed DP-1
  to 34 modes, including 2560×1080 at 59.978, 74.991 and 50 Hz. Another
  cached query returned the same list. DSI remained at 1080×2340 and DP
  remained at 640×480. The physical XFCE modeset at 59.978 Hz is pending.
  [Wayland trial record](displayport/wayland-rotation-trial.md#owner-run-stages)

- **OBSERVED, 11:37Z:** RandR CRTC reported DP-1 active at
  2560×1080 at 74.991 Hz and DSI-1 at 1080×2340 at 60 Hz, both with
  normal rotation. Physical visibility and the 59.978 Hz trial condition
  still need owner confirmation.

## 2026-11-24 16:37 local (11:37Z) — XFCE extend caused flicker on both displays

- **FAILED:** the owner applied Extend in XFCE and reported flicker on
  both physical displays. Wi-Fi SSH kept working on the same slot-A M2
  boot `ce50fa86…`. RandR still reported DSI 1080×2340 at 60 Hz and DP
  2560×1080 at 74.991 Hz, both with rotation 0. The override still supplied
  256 EDID bytes. The saved layout placed LG at (0, 0) and DSI at (640, 1080).
- **OBSERVED:** the first visible display SMMU faults in the saved window
  were at uptime 7387.448 s. FSR `0x402`, context bank 9 and stream IDs
  `0x800`/`0xc20` matched the earlier rotation failure. At 7387.676 s
  DPU reported `enc33 frame done timeout`, followed by
  `failed wait_for_idle ... ret:-110`. The kernel log was captured by
  bounded SSH with no atomic trace for this change.
  [Kernel excerpt](../artifacts/displayport/20261124-xfce-extend/drm-dmesg.txt)
  SHA-256 `eeb070d43e837fbe719399e64966b9ba4dce36a538f3117eeb30cf10bc328b20`.
- **INFERRED:** XFCE output reconfiguration can trigger the same display
  translation-fault signature at rotation 0. Which mapping or live plane
  produced the fault remains open. Pause dual-output XFCE changes and the
  Sway DRM trial while establishing a stable display and trace capture.
  [Comparison and capture plan](displayport/dsi-rotation-source-review.md#unrotated-xfce-extend-failure)
- **OBSERVED, 11:39Z:** the owner saw a black phone display with a slow
  moving cursor. Wi-Fi SSH showed the same boot and active tty1. DP had
  been disabled in KMS while the dock was still enumerated. DSI remained
  enabled and emitted repeated `enc33 intf1 ctl start interrupt wait failed`.
  The SM8150 DPU catalogue maps `intf1` to DSI.
- **OBSERVED, 11:40–11:41Z:** unplugging the dock removed DP while
  the same boot remained reachable over Wi-Fi. The owner switched to
  tty2 and confirmed visible text on the phone. DSI command-mode
  timeouts continued on tty2. The active VT then returned to tty1 with
  the dock still disconnected. The owner reported a black XFCE display
  with a cursor. RandR still showed only active DSI at 1080×2340.
- **RECOVERY PROPOSED, 11:42Z:** end only the verified local seat0 tty1
  session `c2` via the owner terminal. The separate SSH session remained
  available. The live tty1 autologin and `startx` path were verified.

## 2026-11-25 — GM1901 input and GPU candidates

- **OBSERVED (offline):** three feature-specific DTBs were generated from
  M2 and passed an independent semantic diff and phandle check. The volume
  and GPU boot images passed the legacy image verifier with the pinned M2
  kernel and Stage A ramdisk. The six GPU firmware files were extracted
  from the GM1901 LineageOS OTA and verified against their manifest.
- **INFERRED:** S3706 can be probed using RMI4 I²C with the OEM wiring.
  The reset patch passed `git apply --check` against the M2 build tree.
  A compiled touchscreen image and matching modules are pending USB
  disconnection for the isolated kernel build. Physical acceptance is
  pending for all three candidates.
  [Candidates and acceptance](gm1901-input-gpu.md)

## 2026-11-25 15:50–16:10 local (10:50–11:10Z) — volume keys PASS on GM1901 hardware

- **FAILED x2 (host transport).** Two `fastboot boot` transfers of the verified
  volume image failed during download on the ASMedia port behind the USB4 host
  router: `Write to device failed in SendBuffer() (no link)` at `10:50:06Z`,
  then `Write to device failed (no link)` at `10:53:09Z` after USB selective
  suspend had been disabled on the host. A `getvar serialno` also failed once
  with `Too many links`. The device stayed in fastboot every time, no
  partition was written and no kernel executed. Hardware execution was
  stopped under the anti-loop rule.
- **OBSERVED (attribution).** The port path was the factor, not the image or
  the ABL. After the owner moved the cable to the AMD USB 3.20 port
  (`VEN_1022:DEV_43FC`, through a Genesys Logic `VID_05E3:PID_0610` hub) the
  identical command transferred 26 944 KB in **0.678 s**, matching the earlier
  successful 26 920 KB transfer in 0.668 s (2026-11-21). All ten `getvar`
  reads then passed and the battery stayed at 4208 mV over four samples.
  Operational rule: use the AMD USB controller port for fastboot transfers.
- **OBSERVED (boot).** `Sending 'boot.img' (26944 KB) OKAY [0.678s]`,
  `Booting OKAY [0.079s]`, exit 0 at `10:55:14.591Z`. USB NCM SSH was up 24 s
  after the command. Kernel `7.0.0-sm8150-panel`, the same release as the
  installed rootfs modules.
- **OBSERVED (binding).** `input: gpio-keys as
  /devices/platform/gpio-keys/input/input1` at 0.572 s; handlers
  `kbd event1`; capability bitmap `c000000000000 0` = bits 114 and 115 only
  (`KEY_VOLUMEDOWN`, `KEY_VOLUMEUP`).
- **OBSERVED (events).** Root capture of `/dev/input/event1` for 60 s:
  2304 B = 96 records; 24 press / 24 release, balanced; `KEY_VOLUMEDOWN`
  15/15, `KEY_VOLUMEUP` 9/9; no autorepeat; 43.158 s of idle with zero events.
- **Outcome:** volume keys accepted on hardware. Next candidates: GPU (stage
  the Adreno firmware, then one temporary boot of `boot-m2-gpu.img`) and touch
  (rebuild under a release matching the installed modules).
  [Result](evidence/2026-11-25-volume-keys-result.md) ·
  [Candidates](gm1901-input-gpu.md)

## 2026-11-25 16:08–16:25 local (11:08–11:25Z) — Adreno 640 acceleration initializes; stability open

- **FAILED (attempt 1, my defect).** The first RAM-only GPU image
  (`3fa2903b…`) supplied the firmware at `lib/firmware/...`. The distribution
  initramfs keeps everything under `/usr` with `/lib` as a **symlink**, so the
  appended archive replaced the symlink with a directory. Userspace inside the
  initramfs could no longer resolve `/lib/ld-musl-aarch64.so.1`; init never
  started and the phone showed a **black screen with no USB device at all**
  (no fastboot, no ADB, no NCM). No partition had been written. Recovery was a
  physical power cycle. The tool now writes `usr/lib/firmware/...` and refuses
  to shadow any existing path.
- **OBSERVED (attempt 2).** `d103aaa1…` booted at `11:14:23Z`
  (`Sending 25224 KB OKAY 0.626s`, `Booting OKAY 0.080s`); Wi-Fi SSH up in 31 s.
  `adreno_request_fw` loaded `qcom/a630_sqe.fw` and `qcom/a640_gmu.bin` **from
  the initramfs** ("from new location") and `[drm] Loaded GMU firmware v2.0.261`.
  `adreno` bound to `2c00000.gpu`; `devfreq` offered 257/345/427/499.2/585 MHz
  with `simple_ondemand` and recorded 61 transitions; `gpu-irq` counted 262
  interrupts; `renderD128` present.
- **OBSERVED (acceleration).** `Xorg.0.log`: `glamor: Using OpenGL 4.6 context`,
  `glamor X acceleration enabled on FD640`, `[DRI2] DRI driver: msm`,
  `AIGLX: Loaded and initialized msm`. The owner saw a working internal image
  and a cursor moving without stutter.
- **OBSERVED (GPU fault).** At `212.851s`:
  `*** gpu fault: iova=0x102e20000 dir=READ type=TRANSLATION source=CCU`,
  then `a6xx_irq gpu fault ring 0 fence 12 status 00800005` and
  `hangcheck recover! offending task: Xorg`. The GPU recovered to 257 MHz /
  suspended and Xorg exited; the rest of the system stayed up and no partition
  changed.
- **OBSERVED (dock).** Attaching the dock switched the port to **host** mode and
  enumerated a Genesys hub plus a WCH `cdc_ether` LAN at `eth0`. `card0-DP-1`
  reached `connected, enabled`, but `edid` = **0 bytes**
  (`failed to get DP sink modes, rc=0`) so only fallback modes were offered.
  The ten `arm-smmu 15000000.iommu` translation faults at `t≈0.945s` are the
  known DPU-init faults; the count did not grow on dock attach.
- **INFERRED.** The fault is not attributed. The strongest candidate is the
  incomplete GPU power/clock model: the GPU node has **no** `vdd`/`vddcx`
  supplies (dummy regulators) and `gcc-sm8150`/`sm8150-gpucc` report
  `sync_state() pending due to 2c6a000.gmu`.
- **Next:** GPU stability follow-up (supplies/clock handover), touchscreen
  rebuild under `7.0.0-sm8150-panel` to match the installed modules, and the
  DP-EDID recovery via a dock-attached boot.
  [Result](evidence/2026-11-25-gpu-adreno640-result.md) ·
  [Candidates](gm1901-input-gpu.md)

## 2026-11-25 16:48–17:05 local (11:48–12:05Z) — touchscreen PASS; GPU accelerated but unstable

- **OBSERVED (combined build).** One kernel carries RMI4 (`CORE/I2C/F11/F12=y`)
  plus the reset patch under the unchanged release `7.0.0-sm8150-panel`, with
  `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y` so the installed rootfs modules keep
  working; the DTB enables GPU+GMU and the S3706 wiring, and the initramfs
  carries the Adreno firmware.
- **FAILED then fixed.** The first combined boot registered **no** I2C bus and
  printed no RMI4 line: `platform c80000.i2c: deferred probe pending:
  geni_i2c: Failed to get tx DMA ch`. `i2c-qcom-geni` requests a TX DMA channel
  unconditionally and `/soc@0/dma-controller@c00000` (`qcom,sm8150-gpi-dma`)
  was `status = "disabled"` in the M2 base DTB. Enabling that one node made the
  bus and the panel appear.
- **OBSERVED (touchscreen).** `rmi4_i2c 1-0020: registering I2C-connected
  sensor`; `rmi4_f01: found RMI device, manufacturer: Synaptics, product:
  S3706B, fw id: 2941235`; functions `fn01, fn12, fn34, fn51, fn54, fn55`;
  input `Synaptics S3706B` on `event1`, `PROP=2`, `EV=b`, ABS multi-touch.
  A 45 s root capture of `event1` (four corners + two-finger pinch) gives
  6692 records, 36 `BTN_TOUCH` presses, 117 contacts, slots 0–4, **X 0–1079 and
  Y 22–2339** — the full 1080×2340 panel. Touchscreen accepted.
- **OBSERVED (GPU, unstable).** Glamor came up again on `FD640`, but the boot
  produced **19 `gpu fault` lines and 2 hangcheck recoveries** (17.3 s and
  339.4 s, both with `offending task: Xorg`). Every fault IOVA sits in one
  narrow window, `0x100000000 … 0x107800000`, i.e. immediately above the 4 GiB
  boundary; the identical `status 00800005 / source=CCU / type=TRANSLATION`
  signature repeats. After the second hang the panel went black while
  `card0-DSI-1 dpms = On`, `enabled`, backlight 1023 and **no** `intf1`,
  `encoder is disabled` or `vblank` errors appeared — so the black screen
  follows the GPU hang, not a DPU freeze. Xorg stayed alive.
- **INFERRED.** The faults look like Adreno cache-unit speculative reads just
  above a 4 GiB IOVA boundary; most are tolerated (2 hangchecks out of 19), but
  the repeated recoveries make an accelerated desktop unusable. Attribute to
  the GPU BO placement / SMMU aperture or a Freedreno command-stream issue, not
  to the display controller.
- **Next:** GPU stability — constrain or inspect the GPU IOVA window, and test
  a frequency cap and Mesa debug knobs; the OnePlus 7 Pro reference tree offers
  no GPU patch to copy (its working DTS even keeps the GPU `disabled`).
  [Touch result](evidence/2026-11-25-touchscreen-s3706-result.md) ·
  [GPU result](evidence/2026-11-25-gpu-adreno640-result.md)

## 2026-11-25 17:20–17:45 local (12:20–12:45Z) — Wayland (sway) works; panel needs the legacy DRM path

- **Reference review.** Four projects were inspected. `emilyastranova/guacamole_nura`
  and `yuweiyuan8/hotdog-linux-bringup` both report a working Adreno 640
  (GMU v2.0.261 + ZAP, GLES 3.2, Vulkan 1.3 through Freedreno/Turnip) on the
  same SoC, both under Wayland; `nura` ships the GPU firmware through the
  initramfs exactly as this project already does, and carries three `drm/msm`
  memory fixes. `TheDankMan94` mirrors those Nura documents without extra GPU
  patches; `regueiroangel`'s GM1903 port is a headless simple-framebuffer
  bring-up with the touchscreen deliberately disabled.
- **FAILED (kernel).** A hand-ported backport of `0051`
  (`drm/msm: Fix vm_bo use-after-free in with_vm_locks()`) was built into the
  combined kernel `769cf7ce…` and **hung the boot before userspace** — black
  screen, no USB/NCM, no Wi-Fi association. The discriminating boot with the
  previous kernel (`c02333ac…`) reached userspace, so the patch is attributable.
  It is retired to `tools/hardware/patches/reference/` and no active build
  applies it.
- **OBSERVED (Wayland).** `sway 1.12` (wlroots 0.20) starts through the tty1
  autostart, renders on Freedreno, and `foot` opens. `swaymsg -t get_inputs`
  reports `1739:0:Synaptics_S3706B` with `"type": "touch"`, confirming the
  panel through libinput.
- **OBSERVED (internal panel).** With the default atomic commit path the panel
  was `connected`, `enabled`, `dpms On`, backlight `1023`, `bl_power 0` — yet
  completely black, while a dock DP output rendered. Atomic re-modesets and
  connector cycles did not help. **`WLR_DRM_NO_ATOMIC=1` (legacy DRM) fixed
  it**: the owner confirmed the image on the phone, `foot` visible, backlight
  at 1023. The panel is a command-mode DSI panel
  (`oneplus,guacamoleb-panel`, `s6e3fc2x01 cmd display`).
- **OBSERVED (dock EDID).** Booting with the dock already attached produced a
  real EDID on DP-1 (`2560x1080`, `3840x2160`), matching the 2026-11-24
  workaround; the empty-EDID fallback did not occur.
- **OBSERVED (GPU faults persist).** Xorg+glamor: 19 faults / 2 hangchecks in
  ~10 min. sway atomic path: 13 / 6 in ~16 min. The signature is unchanged
  (`type=TRANSLATION source=CCU status 00800005`, IOVA just above 4 GiB,
  hangcheck naming `Xorg` or `sway`). Wayland changes the rate, not the
  failure.
- **Session state.** The rootfs now defaults to Wayland: `~/.profile` selects
  sway when `~/.wayland-session` exists (XFCE otherwise, `~/.autostart-disabled`
  drops to a shell), `~/.sway-session` exports `WLR_DRM_NO_ATOMIC=1`, and
  `~/.config/sway/config` includes the packaged default plus `exec foot`. The
  previous profile is kept as `~/.profile.bak-xfce-20261125`.
- **Next:** soak the legacy-path session to see whether faults fall to zero,
  install `Xwayland` if X clients are needed, and continue the IOVA/4 GiB
  investigation for the GPU faults.
  [Wayland result](evidence/2026-11-25-wayland-sway-result.md)

## 2026-11-25 17:46 local (12:46Z) — accidental reboot; baseline falls back to XFCE

- **OBSERVED.** An accidental reboot ended the RAM session and booted the
  installed M2, whose device tree keeps `gpu@2c00000` and `gmu@2c6a000`
  `disabled`. sway therefore could not start, `~/.profile` created
  `~/.autostart-disabled`, and the console remained on tty1 (mirrored to HDMI
  through the dock). This is the designed escape hatch working, not a fault.
- **FIXED.** `~/.profile` now selects Wayland only when the device tree actually
  enables the GPU (`/proc/device-tree/soc@0/gpu@2c00000/status` != `disabled`),
  and otherwise falls through to XFCE. The disable marker was removed and the
  tty1 session restarted with `loginctl terminate-session`, which brought XFCE
  up on the internal panel **without a reboot**
  (`Xorg` 3099, `xfce4-session` 3123, `xfce4-panel` 3213; `card0-DSI-1`
  connected/enabled; `gpu fault` count 0 because the GPU is disabled here).
- **Note.** RAM-only boots never survive a reboot; the installed M2 image is
  the persistent baseline and keeps the conservative session.

## 2026-11-25 19:00–20:45 local (14:00–15:45Z) — Sxmo on sway, flashed to boot_a

- **Owner decision.** Switch the phone to Wayland: Sxmo (sway) for phone use,
  labwc/sway for desktop use, and remove Xorg/XFCE.
- **OBSERVED (packages).** `postmarketos-ui-sxmo-de-sway` pulled 248 packages,
  `labwc 0.20.3` pulled 6 (including Xwayland). XFCE and the X stack were
  removed; `/usr/share/wayland-sessions/` now lists `swmo.desktop`,
  `labwc.desktop`, `sway.desktop`, and `/usr/share/xsessions` is gone.
- **OBSERVED (rollback).** The installed `boot_a` image was **not** in the build
  tree (prefix hash differed from `boot-m2-dp2p.img`), so it was dumped from
  `/dev/disk/by-partlabel/boot_a` into `/home/pmos/boot_a-backup.img` and
  copied to `build/hardware-gm1901/rollback/boot_a-backup-stock.img`
  (100 663 296 B, `dc6d2f90…`, verified against the device hash). The first
  attempt wrote to `/tmp` and was lost to a reboot, hence the persistent path.
- **OBSERVED (flash).** `fastboot flash boot boot-m2-combo2.img`
  (`8141ea03…`) wrote `Sending/Writing 'boot_a' OKAY`, slot stayed `a`. After
  reboot the device tree reported `gpu=okay gmu=okay` and Sxmo started.
- **FAILED then fixed (rendering).** With `WLR_DRM_NO_ATOMIC=1` the panel
  produced frames, but the mouse cursor came out as a full-width stripe
  artifact. `WLR_NO_HARDWARE_CURSORS=1` fixed it — the DPU's cursor plane is
  not usable on this command-mode DSI. (`WLR_DRM_NO_ATOMIC` remains mandatory:
  the atomic path renders nothing on this panel.)
- **FAILED then fixed (screen lost after idle).** After ~10 idle minutes the
  panel went black while `dpms=On`, `enabled`, backlight `1023` and no GPU
  faults. A forced `swaymsg output DSI-1 disable/enable` restored the image;
  the legacy path does not resume scanning after a blanking cycle on its own.
  `~/.cache/sxmo/sxmo.noidle` and `sxmo.nosuspend` are now present so Sxmo
  stops blanking/suspending.
- **OBSERVED (deviceprofile).** Sxmo ships none for `oneplus,guacamoleb`
  (`No deviceprofile found`). A profile placed directly in
  `~/.config/sxmo/hooks/` was **renamed by `sxmo_migrate.sh`** to
  `sxmo_hook_sxmo_deviceprofile_…`; a **symlink** survives migration, so the
  real file now lives at `~/.config/sxmo/deviceprofile.sh` and
  `~/.config/sxmo/hooks/sxmo_deviceprofile_oneplus,guacamoleb.sh` points at it.
  The warning is gone and the session logs no missing profile.
- **OBSERVED (volume keys).** The combined DTB originally dropped `gpio-keys`;
  it now carries `/gpio-keys/volume-up` (KEY_VOLUMEUP 115) and `volume-down`
  (114), and the kernel exposes a `gpio-keys` input device with the same two
  key codes. Rebuilt kernel without the earlier boot-hanging patch
  (`8c60a141…`), image `fe0896ec…`, flashed to `boot_a`; input identifier is
  `1:1:gpio-keys`, matching `SXMO_VOLUME_BUTTON`. In Sxmo these buttons are
  **menu navigation** (`Up`/`Down` in `mode "menu"`), which the owner confirmed
  on hardware — volume itself is changed from the Sxmo audio menu.
- **OBSERVED (touch).** libinput/sway report `Synaptics S3706B` as `type: touch`;
  mapping to `DSI-1` is applied by `sxmo_swayinitconf.sh`. The owner confirmed
  taps close notifications and navigate the Sxmo menu.
- **Session wiring.** `~/.profile` selects the session from `~/.session-mode`
  (`phone` → Sxmo, `desktop-labwc`, `desktop-sway`, `shell`), and refuses to
  start a Wayland session when the device tree disables the GPU.
- **Next:** verify labwc desktop mode, consider a real upstream deviceprofile
  for `oneplus,guacamoleb`, and keep monitoring GPU faults (0 on the current
  boot so far).
  [Wayland result](evidence/2026-11-25-wayland-sway-result.md)

## 2026-11-25 20:50–21:00 local (15:50–16:00Z) — labwc desktop mode

- **OBSERVED.** Switching `~/.session-mode` to `desktop-labwc` and restarting
  the tty1 session starts `labwc` (wlroots) plus `foot`, with both the internal
  panel (`DSI-1 connected/enabled`) and the docked external output
  (`DP-1 connected/enabled`) driven, 0 GPU faults. The owner confirmed a visible
  terminal on the HDMI monitor.
- **FIXED (foot config).** foot 1.28 renamed the colour section: Sxmo's shipped
  `~/.config/foot/foot.ini` still says `[colors]`, so every terminal printed
  `invalid section name: colors`. The packaged foot config uses `[colors-dark]`
  / `[colors-light]`. Renaming the section to `[colors-dark]` and **keeping the
  `configversion` line** fixes the terminal without letting `sxmo_migrate.sh`
  restore the broken default.
- **NOTE (not an error).** `Sxmo is not running` on terminal start comes from
  `/etc/profile.d/sxmo_init.sh` when the login shell cannot detect Sxmo, which is
  expected in the labwc desktop session; it is informational only.
- **Next:** exercise labwc on both outputs (layout/scale), and optionally add
  global volume-key bindings outside the Sxmo menu mode.

## 2026-11-25 21:45–23:05 local — offline subsystem implementation (audio, sensors/brightness, modem, cameras)

- **OFFLINE ONLY.** No device contact, no flash, no slot change; slot A holds
  the authorized DP-2p image and slot B was not touched. All hooks are offline
  artifacts awaiting a separately authorized session.
- **Reference review.** Four reference ports reviewed (`guacamole_nura`,
  `oneplus7pro-postmarketos`, `hotdog-linux-bringup`,
  `oneplus7-postmarketos`). Reused the Nura/hotdog patches still missing from
  7.0; proved that IPA v4.1 (`ipa_data-v4.1.c`) and the QUAT-MI2S half of the
  audio work are already upstream in this tree.
- **Device tree.** `dts/guacamoleb/` now expresses the verified installed DTB
  as source plus four subsystem fragments; the compiled candidate DTB
  (`7d6b1222…`) differs from the installed DTB only inside the declared
  allowlist (`added=104, removed=0, unexpected=0`) and contains all expected
  nodes. This keeps display/touch/UFS/Wi-Fi/DP untouched by construction.
- **Kernel.** 23 patches (audio 2, sensors 1, modem 2, cameras 18) apply
  23/23 in order to pristine 7.0.0; the patched tree builds `Image.gz`
  `95c3c041…`, 832 modules and passes the offline verifier (28/28 config
  symbols, 15/15 required drivers). One camera patch (`0018`) was added during
  integration to adapt the SM8150 tables to the 7.0 CAMSS API
  (`regulator_bulk_data[]`, no `link_entities`).
- **Artifacts.** Candidate boot image `boot-subsystems.img`
  (`e7f528a9…`, 27 599 870 B) assembled from the installed baseline with its
  header/cmdline/initramfs preserved — **not flashed**. Module tarball
  `e9897fe9…`. Firmware `adsp`/`slpi`/`ipa_fws` and the userspace packages
  still have to be installed before any hardware gate.
- **Status.** README rows Audio, Brightness Sensor, Cameras, Modem, Sensors are
  now WIP-offline; every hardware function remains UNTESTED.
  [Evidence hub](bringup/offline-subsystems-2026-11-25.md) ·
  [Audio](../docs/audio/recon.md) · [Sensors](../docs/sensors/recon.md) ·
  [Modem](modem/recon.md) · [Cameras](cameras/recon.md) ·
  [DTS](../dts/guacamoleb/README.md) · [patch series](../patches/kernel/README.md)
- **Next.** Owner decisions only: (1) generate the firmware bundle locally
  (extract adsp/slpi/ipa_fws, hash into the lock), (2) read-only sensor
  inventory on the stock vendor/persist files, (3) build+install the two
  packages, (4) authorize one hardware gate at a time starting with
  `docs/userspace/install-and-test.md` §2.

## 2026-11-25 23:30–00:05 local — firmware bundle generated, both packages built offline

- **OFFLINE ONLY.** No device contact, no flash, no slot change. The local
  LineageOS 24.0 20261115 full-OTA was read read-only inside `pmos-build`; the
  `modem`, `dsp` and `vendor` partitions were rebuilt and dumped without
  mounting anything.
- **Fixed two extractor bugs** found by the first complete run:
  `mcopy` needs the `::image` mtools path prefix (and the basename must come
  from the stripped path, otherwise collection collapsed to the lone `image`
  entry); LineageOS `dsp.img` is ext4 while older OOS images were FAT, so
  `image_tree()` now detects the ext4 superblock and uses `debugfs rdump /sdsp`.
- **Bundle (OBSERVED hashes, UNTESTED boot):** ADSP.HT.5.0.1-00196-SM8150-1
  (13 906 192 B), SLPI.HY.2.2-00121-SM8150AZL-1 (6 166 812 B),
  CDSP.HT.2.0.1-00172-SM8150-2 (3 536 532 B), `ipa_fws.mbn` 41 280 B
  (`492fac95…`), 5 PD `.jsn`, merged with the verified 2026-11-20 Wi-Fi/modem
  set → 92 files, tarball sha256 `197ac65c…`. VERSIONS generated by the new
  `tools/firmware/make-firmware-versions.py`; lock manifest now has 176 file
  entries.
- **Sensor inventory evidence (OEM configs, not hardware):** 65 vendor JSON
  configs + `sns_reg_config` + 17 `sdsp` files extracted (83-file tarball,
  sha256 `9fa7cf29…`). The configs identify LSM6DSM accel/gyro and MMC5603NJ
  magnetometer; for ALS/PS the board-calibration keys are
  `stk3x3x_0/1_platform.ps.fac_cal` plus STK2232/STK2x2x/STK2x3x configs, so the
  earlier TCS3701 assumption (from the 7 Pro) is **not supported** — docs now
  state STK3x3x-family (INFERRED) and require the per-unit `persist` registry
  read to confirm. [Sensors recon §7](../docs/sensors/recon.md)
- **Package builds (pmbootstrap 3.12.1, `--offline --as-root`, privileged
  container with `binfmt_misc` mounted):**
  `firmware-oneplus-guacamoleb-20261125-r0.apk` sha256 `30820824…` (48.33 MiB,
  107 entries; adsp/slpi/ipa/modem/ath10k verified inside) and
  `device-oneplus-guacamoleb-1-r0.apk` sha256 `0c57ea3a…` (3.41 MiB, 152
  entries). Two real packaging bugs were fixed on the way: an unquoted UCM2
  install path containing a space, and the UCM file name — the mainline machine
  driver hardcodes driver `sm8150`/card `snd-sm8150`, so the profile is now
  installed at `conf.d/sm8150/snd-sm8150.conf`.
- **Tooling added:** `tools/firmware/make-firmware-versions.py`,
  `tools/userspace/fill-apkbuild-checksums.py` (offline sha512sums; no network
  `pmbootstrap checksum` needed).
- **Next:** install the two APKs plus the candidate kernel module tree on slot
  A (owner-authorized), then run the gates in order. Everything remains
  **UNTESTED** on hardware.

## 2026-11-26 00:18–00:35 local — hardware session 001 (installs + registry, no boot)

- **Authorization:** owner authorized the on-device work and provided the sudo
  password for this session. Session used the existing Wi-Fi SSH path
  (`10.187.1.109`); **no USB write, no flash, no reboot**; slot A keeps the
  DP-2p image.
- **OBSERVED pre-flight:** running `7.0.0-sm8150-panel #6`; only
  `remoteproc0` = modem; no ADSP/SLPI/CDSP nodes; IIO is only the three PMIC
  ADCs; no ALSA card, no V4L2 nodes, no LED class; battery 99 %.
- **OBSERVED sensor identity (new):** `persist/sensors/registry` was read
  read-only with `debugfs` (never mounted) and archived (442 files,
  `artifacts/evidence/2026-11-26-persist-registry/`). `devinfo.als`/`devinfo.ps`
  point at **STK2232** calibration, `devinfo.gsensor`/`devinfo.gyro` at
  **LSM6DSM**; MMC5603x has a real per-unit mag correction matrix while the
  AK0991x matrix is the identity placeholder. This **refutes the earlier
  TCS3701 assumption** (which came from the 7 Pro reference port). Docs:
  `docs/sensors/recon.md` §8.
- **Installed (OBSERVED):** firmware APK `20261125-r0` (`adsp.mdt`,
  `slpi.mbn`, `ipa_fws.mbn` hashes verified on the device); the 832-module
  `7.0.0-sm8150-subsys` tree (`depmod` clean); device package r3
  (`f5524a9c…`) with repo dependencies (hexagonrpcd, qrtr, msm-modem,
  modemmanager, libcamera-tools, …). `guacamoleb-sensors`/`guacamoleb-radio`
  are enabled for the next boot.
- **Incident, resolved:** the device-package upgrade purged 9 packages that the
  old repo device package had pulled in as dependencies (kernel package,
  `linux-firmware-ath10k`, `soc-qcom`, `bootmac`, `bluez-*`, `swclock-offset`,
  `mkbootimg-osm0sis`). Kernel modules for the running kernel were untouched;
  the needed packages were reinstalled, `mkinitfs`/`boot-deploy` verified, and
  `apk fix` reports a clean state. Also fixed a duplicate
  `10-fastrpc.rules` conflict (now owned by `hexagonrpcd-udev`; device package
  r3 no longer ships it).
- **Boot candidate corrected:** ABL v0 images page-align both kernel and
  ramdisk; the first draft mis-placed the ramdisk. Fixed
  `tools/bringup/build_subsystem_boot_image.py`, re-verified layout and set the
  candidate to `boot-subsystems.img` sha256 `4a497653…` (27 602 944 B).
- **Blocked:** the phone is not attached as a USB device (`adb devices` empty),
  so `fastboot boot` (preferred, writes nothing) cannot run yet.
- Evidence: [hardware session 001](evidence/2026-11-26-hardware-session-001/README.md).
- **Next:** owner attaches USB and enters fastboot; then `fastboot boot
  boot-subsystems.img`, autorotate/brightness/audio/SSC checks per the plans,
  plain power-cycle back to the untouched slot-A image on any failure.

## 2026-11-26 — subsystem hardware session 002 (slot A, flashed candidate)

- **Image:** `7.0.0-sm8150-subsys` (Image.gz `95c3c041...`), DTB
  `0806721b...` 110 218 B, boot image `f9860bb4...` 27 598 848 B. Flashed to
  `boot_a` after RAM-boot validation; `fastboot set_active a` re-enabled slot
  A after ABL had fallen back to slot-B Android recovery (retry counter).
  Slot B was booted by ABL but never written.
- **Display OBSERVED:** the `-subsys` kernel config lacks the guacamoleb panel
  driver (a local Kconfig symbol), so the panel was dark. Built
  `build/panel-module/panel-oneplus-guacamoleb.c` as an out-of-tree module for
  `7.0.0-sm8150-subsys` and installed it to
  `/lib/modules/7.0.0-sm8150-subsys/extra/`; `/etc/modules` loads it at boot.
  `card0-DSI-1 connected/enabled`, backlight `1023/1023`, owner confirmed the
  boot log on screen. Proper fix: carry the driver as a kernel patch and build
  it with the kernel instead of shipping a rootfs module.
- **Cameras OBSERVED (main):** CAMSS failed with `-ENOTCONN` because two
  `ports` endpoints had no `remote-endpoint`
  (`v4l2_async_nf_add_fwnode_remote()`). Removed ports 0/2/3 and the front
  5 MP/IMX471 nodes; CAMSS now probes (`/dev/media0`) and the main IMX586
  binds; `cam --stream role=raw --capture=2` produced two 4000x3000 SRGGB10
  frames (~30 fps). Front IMX471 still fails its chip-ID read (`-EIO`); its
  node is removed until the power sequence is proven. The two exact
  link-frequency fixes (`698395833` / `525262500`) were needed for the
  drivers' HW-config checks.
- **Audio PARTIAL:** card `O7 [OnePlus 7]` (driver `sm8150`), UCM2 file must be
  `conf.d/sm8150/OnePlus 7.conf` (the DT `model` overrides card->name); after
  reloading `snd_soc_sm8150` the `QUAT_MI2S_RX Audio Mixer MultiMedia*`
  controls appear, both TFA9874 report "OxygenOS speaker profile prepared" and
  "unmuted", and a quiet 440 Hz WAV plays. Root fix: probe ordering (speaker
  DAI link missing at first probe) or a boot-time card reload. Physical
  audibility still to be confirmed by the owner.
- **Sensors FAILED:** SSC PD is up (QRTR service 400), hexagonrpcd r17 (nura
  patch set: writable files, fremove, listener 64 KiB, frename) stays alive
  and the DSP writes its registry (`sns_reg_config`, 7 255 B), but libssc
  fails every sensor with `Unable to initialize ... sensor: UNKNOWN`;
  `HasAccelerometer`/`HasAmbientLight` stay false. Older variants die with
  `Unsupported handle` (hotdog patch set) or `Unexpected buffer count`.
  Auto-brightness and auto-rotate stay blocked behind this.
- **Modem PARTIAL:** ModemManager detects the Qualcomm modem over QRTR,
  state `failed: sim-missing` (no SIM fitted); IPA driver loaded, `rmnet_ipa0`
  present. Cellular cannot be tested without a SIM.
- Evidence: [hardware session 002](evidence/2026-11-26-hardware-session-002/README.md).
- **Next:** fix front-camera power sequence; find why libssc gets no sensor
  list (compare hexagonrpcd file-service behaviour against the nura reference);
  kernel-side panel driver patch; boot-time audio card reload fix; confirm
  speaker audibility with the owner; then run permanent deployment checks.

## 2026-11-26 — rollback to the validated M2 SXMO image (owner report: console only)

The owner reported the phone unusable after the subsystem image was left on
`boot_a`: no desktop (console only), many boot errors, and no way to use the
touchscreen, volume keys, Bluetooth or HDMI. Root cause: the subsystem image was
assembled on the **DP-2p minimal DTB** (GPU `disabled`, no RMI4 touchscreen, no
`gpio-keys`), not on the validated M2 DTB used by the SXMO session. That DTB is
correct for the DP-2p bring-up but cannot start a Wayland session, so `~/.profile`
dropped to a console and the input/display peripherals looked dead.

- Recovered by flashing the validated image
  `build/hardware-gm1901/boot-m2-sxmo-vol.img` (sha256 `fe0896ec…`,
  25 853 952 B) back to `boot_a` (dd + read-back hash match) and rebooting.
- Verified after boot: `7.0.0-sm8150-panel`, GPU `okay`, `card0-DSI-1` +
  `card0-DP-1`, backlight 1023, `Synaptics S3706B` and `gpio-keys` input
  devices, SXMO/sway session running on tty1, 3 dmesg error lines.
- Rootfs preparations before the rollback: removed `~/.autostart-disabled`,
  dropped the subsys-only panel module from `/etc/modules`, removed
  `guacamoleb-sensors`/`guacamoleb-radio` from the default runlevel.
- The subsystem image itself is preserved: `build/bringup-kernel/boot-subsystems.img`
  sha256 `f9860bb4…` (kernel `7.0.0-sm8150-subsys`, DTB `0806721b…`).
  Do **not** flash it to `boot_a` again.
- **Lesson / next rule:** subsystem DT work must be rebased on the M2 SXMO DTB
  source (GPU/GMU okay, RMI4 touchscreen, gpio-keys, DP) instead of the DP-2p
  baseline DTB, and validated with `fastboot boot` only until the desktop,
  touchscreen, volume keys, Bluetooth and HDMI are re-verified on that base.

## 2026-11-26 — M2-based subsystem candidate boots with desktop (session 003)

- **No flash:** candidate started with `fastboot boot`; `boot_a` still holds the
  validated M2 SXMO image (`fe0896ec…`).
- **Image:** kernel `7.0.0-sm8150-subsys-m2` (Image.gz `e109f8de…`) built from
  the M2 kernel config `build/hardware-gm1901/config-combined.aarch64` plus the
  subsystem fragment and all 24 patches (the M2 RMI4 I²C reset patch is now
  `patches/kernel/panel/0001-input-rmi4-add-i2c-reset-gpio.patch`); DTB
  `e161f6c7…` built on the **M2 SXMO DTB source** (`base-m2-sxmo.dts`) with the
  subsystem nodes; boot image `6e99ee94…` assembled on the M2 baseline.
- **OBSERVED:** M2-class display/desktop (DSI-1 connected, backlight, SXMO/sway
  running), Synaptics touchscreen + gpio-keys input devices, Bluetooth hci0 up
  with paired devices, DP-1 connector present, IMX586 raw capture
  (4000x3000 SRGGB10), IPA/modem up and ModemManager listing the modem, audio
  card with `QUAT_MI2S_RX` mixer controls and TFA9874 unmuted on a quiet
  playback test.
- **FAILED:** sensors (SSC service 400 up, but hexagonrpcd stops and libssc
  enumerates nothing) — same blocker as session 002.
- **Fixes learned:** the kernel needs `/lib/firmware/qcom/a630_sqe.fw` +
  `a640_gmu.bin` + `a640_zap.*` (M2 image keeps them in its own environment);
  the panel driver must be built for the `-subsys-m2` localversion and listed
  in `/etc/modules`. Move the panel driver into the kernel patch series and
  ship the Adreno firmware in the device package before any permanent flash.
- Evidence: [hardware session 003](evidence/2026-11-26-hardware-session-003/README.md).
- **Next:** owner confirms screen/touch/volume/audio; then fix sensors, fold the
  panel driver and firmware into packages, and only after a full re-validation
  authorise a permanent slot-A image.

## 2026-11-26 — session 003 follow-up: audio confirmed, status bar fixed

- **Audio OBSERVED (owner-confirmed audible):** a 20 s 1 kHz tone at amplitude
  14 000/32 767 on `hw:0,0` is clearly audible through the speakers with the
  `QUAT_MI2S_RX Audio Mixer MultiMedia1` route on and both TFA9874 unmuted.
  Earlier 600-amplitude 440 Hz trials were simply below audibility.
- **Status bar:** at session start `swaybar` showed
  `[error reading from status command]` because its `sxmobar -w -o pango`
  status child died (zombie). `swaymsg reload` respawned `swaybar` + `sxmobar`
  and the bar now shows workspace, battery, Wi-Fi and the clock. Root cause of
  the initial child death is still unknown; a session-start reload hook or a
  fix in the sxmobar invocation is the follow-up.
- **Volume keys:** they are SXMO menu Up/Down keys, not system volume keys
  (deliberate SXMO design), and the current audio route has no software volume
  control (`Master` absent, TFA9874 gain fixed). Adding a softvol/software
  volume path is a separate task.
- Screenshots: `docs/evidence/2026-11-26-hardware-session-003/screen-bar-error.png`
  and `screen-bar-ok.png`.
- **Sensors:** narrowed further offline — `hexagonrpcd` builds the DSP namespace
  itself (`rpcd_builder.c`: `/vendor/etc/sensors/sns_reg_config`,
  `/mnt/vendor/persist/sensors/registry/registry`, `/sys/devices/soc0`, …), so
  the served-root layout is correct; the crash happens while the DSP processes
  the registry. Next probe is a debug build with a backtrace, not another blind
  boot.

## 2026-11-26 — power-key shutdown fix and black-screen recovery

- **Owner report:** a single short power press powered the phone off during a
  session (elogind default `HandlePowerKey=poweroff`), then after power-on the
  phone booted the M2 image but the screen stayed black.
- **Power key:** this rootfs had no `/etc/elogind/logind.conf` at all. Created
  it with `[Login] HandlePowerKey=ignore / HandleSuspendKey=ignore /
  HandleLidSwitch=ignore`, plus the same values in
  `/etc/elogind/logind.conf.d/90-guacamoleb-logind.conf`, then restarted
  elogind. The device package now ships the drop-in
  (`90-guacamoleb-logind.conf`), so a rebuild/upgrade keeps the behaviour, and
  the openrc post-install also patches the main config as a fallback.
- **Black screen:** the panel was fine (`DSI-1 connected/enabled`, backlight
  1023) but fbcon had blanked the framebuffer (`/sys/class/graphics/fb0/blank`
  = 4), and the session was stale after the elogind restart (no Wayland socket,
  dead `sxmobar` child in the bar). Unblanking fb0 and restarting tinydm
  brought the SXMO lock screen back (screenshot
  `docs/evidence/2026-11-26-hardware-session-003/screen-m2-session-ok.png`).
- **Permanent helper:** new OpenRC oneshot `guacamoleb-session-fix` waits for
  the session's sway IPC socket, writes 0 to `fb0/blank` and runs
  `swaymsg reload`, which also respawns a dead `sxmobar` status child. Added to
  the device package (`guacamoleb-session-fix.initd`, enabled in the default
  runlevel by the openrc post-install).
- **Observed after the fix:** M2 image, battery 99 %, backlight 1023,
  `fb0/blank` 0, sway + `sxmobar -w -o pango` alive, `HandlePowerKey=ignore`
  in effect.
- **Next:** re-enter fastboot to RAM-boot the saved M2-based subsystem
  candidate (`build/bringup-kernel-m2/boot-subsystems-m2.img`, sha256
  `6e99ee94…`) with the new rootfs fixes in place; sensors remain the only
  failed subsystem (hexagonrpcd crash during registry processing).

## 2026-11-26 — working M2 baseline snapshot (short test)

- **Marked working, short test only (~30 min uptime).** Owner asked for a
  backup of the current state as the present known-good fallback.
- **Snapshot:** 2026-11-26T05:39:39Z, kernel `7.0.0-sm8150-panel` #6, slot A,
  battery 99 %, SXMO on sway with a live status bar, DSI-1 connected, backlight
  1023, `fb0/blank` 0.
- **boot_a content** saved as `boot_a-m2-working.img`
  (sha256 `fe0896ecb7be3067122f448b9a47d30584816fa8b4685f5d6d297d482bdd9244`,
  25 853 952 B; whole 96 MiB partition hash `60d98243…`).
- **Rootfs config snapshot** `rootfs-config-snapshot.tar.gz`
  (sha256 `9ca9384c…`, 54 442 610 B) contains `~/.profile`, `~/.sxmo-session`,
  `~/.session-mode`, `~/.config/sxmo`, `/etc/elogind`, the guacamoleb
  OpenRC services/helpers, the served `/usr/share/qcom` SSC tree,
  `/usr/share/hexagonrpcd`, `/etc/modules`, GPU firmware and the
  `-subsys-m2` panel module. `apk-list.txt` records all 824 packages.
- **Where:** `artifacts/backups/2026-11-26-working-m2/` with a `README.md`
  describing restore steps; summary page
  [evidence/2026-11-26-working-snapshot](evidence/2026-11-26-working-snapshot/README.md).
- **Known caveats at snapshot time:** SXMO state file could get stuck empty
  (watchdog now repairs it); a session restart must kill the stale sway that
  holds `/dev/dri/card0`; the subsystem stack is *not* in this baseline (its
  candidate image stays `build/bringup-kernel-m2/boot-subsystems-m2.img`,
  `6e99ee94…`, for `fastboot boot` only).

## 2026-11-26 — subsystem candidate on M2 base boots with SXMO (session 004)

- **No flash:** `fastboot boot build/bringup-kernel-m2/boot-subsystems-m2.img`
  (sha256 `6e99ee94…`, kernel `7.0.0-sm8150-subsys-m2`, DTB `e161f6c7…`).
- **OBSERVED working on this RAM boot:** panel driver loaded (DI-1 connected,
  backlight 1023), SXMO/sway with a live status bar and lock screen, touch and
  power/volume keys, IMX586 raw capture (4000x3000, 15 024 000 B), audio card
  `O7` with 8 `QUAT_MI2S_RX` mixer controls and a 1 kHz tone played, SLPI/ADSP/
  modem remoteprocs running and ModemManager listing the modem
  (`[QUALCOMM INCORPORATED] 0`). Screenshots:
  `docs/evidence/2026-11-26-hardware-session-004/screen-final.png`.
- **Session bugs fixed on rootfs:** stale sway holding `/dev/dri/card0` made new
  sessions fail `Resource busy` (old session must be killed before restarting
  tinydm); `~/.profile` no longer latches `~/.autostart-disabled` automatically;
  `guacamoleb-session-fix` now reloads sway whenever `sxmobar` dies (bar
  respawn) and repairs an empty `sxmo.state` to `unlock`.
- **Sensors still FAILED:** `hexagonrpcd 0.4.0-r17` survives briefly and then
  segfaults while the DSP processes the registry; adding the missing
  `sns_reg_ctrl` metadata file and symlink did not change the failure
  (`Could not read file: Is a directory`, missing `/proc/oppoVersion/modemType`,
  then `Segmentation fault`). The 0005 namespace patch was dropped: the nura
  0001 patch already maps `/persist/sensors/registry` to the writable
  `/usr/share/qcom/.../sensors` directory, so our extra mapping was redundant
  and did not apply cleanly on top of it.
- **Next:** run the installed `gdb` on hexagonrpcd (`tools/bringup/debug-hexagonrpcd-backtrace.sh`)
  during a candidate boot to get the crashing function/line; keep the device on
  the M2 baseline otherwise.

## 2026-11-26 — Phosh desktop installed (owner request); first attempt interrupted by a reboot

- **Owner request:** install Phosh with all components for comfortable work.
  Plan, result table and rollback: [docs/phosh-install-plan.md](phosh-install-plan.md).
- **OBSERVED (final state):** 1274 packages (from 843), rootfs 6.2 GiB used;
  `~/.session-mode=phosh`, tinydm default session `phosh.desktop`;
  `phoc`, `phosh`, `gnome-session-binary`, `phosh-osk-stevia` and the GNOME
  app set running; internal DSI-1 enabled and the 1080×2340 Phosh lock screen
  rendered (screenshot:
  [evidence/2026-11-26-phosh-install/phosh-1.png](evidence/2026-11-26-phosh-install/phosh-1.png)).
  bluez 5.87→5.88, dbus 1.16.4-r0→r1, `polkit`→`polkit-elogind`. SXMO on sway
  stays installed as the fallback session.
- **OBSERVED (first attempt, INTERRUPTED):** on the RAM-booted
  `7.0.0-sm8150-subsys-m2` kernel the device rebooted at ~08:43 during
  `apk add` (~step 353/440). apk rolled back (db stayed at 843 packages);
  partial files remained and `greetd` had been added to the default runlevel
  (removed manually). `boot_a` fingerprint unchanged (`0e064b96…aa20c6`);
  pstore console buffer had no panic/Oops line, so the reboot cause is
  UNTESTED. The install was redone on the validated M2 `boot_a` kernel
  `7.0.0-sm8150-panel #6`.
- **OBSERVED (solver):** plain install is blocked by stale bluez 5.87 world
  pins (`gnome-bluetooth` → `obexd-enhanced` → `bluez~5.88`); fixed by pinning
  bluez 5.88 in the same transaction. The real transaction then hit a file
  conflict on `usr/share/applications/mimeapps.list` (owned by `sxmo-utils`),
  repaired with `--force-overwrite` + `apk fix --force-overwrite
  postmarketos-ui-phosh`.
- **OBSERVED (runtime):** the lock screen blanked the panel ~65 s after session
  start (DPMS off, connector disabled, backlight 1023). Agent set
  `gsettings set org.gnome.desktop.session idle-delay 0`; the screen then stayed
  on (>75 s verified). gnome-session logs benign non-systemd fallback warnings;
  phoc logs a 3 s layout-transaction timeout at startup but renders correctly.
- **OBSERVED (subsystems on the M2 kernel, not a Phosh regression):** no modem
  (`mmcli -L` → "No modems were found") and no ALSA card (`/proc/asound/cards`
  empty) — PipeWire/WirePlumber/pipewire-pulse and callaudiod run without
  hardware, so Calls/Chatty have no backend and phosh logs Gvc-CRITICALs;
  Bluetooth `hci0` and Wi-Fi work. Audio/telephony require the subsystem
  candidate kernel (`build/bringup-kernel-m2/boot-subsystems-m2.img`, RAM-boot
  only) under its own authorization.
- **OBSERVED (safety):** `boot_a` 64 MiB fingerprint identical before/after all
  runs (`0e064b96d44dc9c9856f13fd6c9a6f55a0dab26776d5c1fb0022ea8589aa20c6`);
  `/boot/boot.img` unchanged (`f45f8b2a…`). No partition write.
- **Scripts:** [tools/userspace/install-phosh.sh](../tools/userspace/install-phosh.sh),
  [tools/userspace/phosh-rollback.sh](../tools/userspace/phosh-rollback.sh);
  both staged on the device at `/home/pmos/`.
- **NEXT:** owner unlocks the lock screen and checks touch, keyboard, audio,
  Calls/SMS and the browser; decide the idle/blank policy; test the SXMO
  rollback (UNTESTED); decide whether the SXMO-only OpenRC helpers
  (`guacamoleb-session-fix`, `guacamoleb-powerkey`) should be retuned for Phosh.

## 2026-11-26 — Phosh lockscreen keyboard defect; numeric PIN workaround

- **Owner report:** after swiping up, the Phosh lock screen shows only the
  numeric "Enter Passcode" keypad; its keyboard button does nothing, so the
  alphanumeric account password could not be entered.
- **OBSERVED:** the OSK stack is healthy outside the lock screen. phoc provides
  `zwp_input_method_v2`; Stevia owns `sm.puri.OSK0`; `SetVisible(true)` flips
  its `Visible` property. With `gnome-text-editor` focused, Stevia presented the
  full keyboard (evidence:
  [evidence/2026-11-26-phosh-install/osk4.png](evidence/2026-11-26-phosh-install/osk4.png)).
  The lockscreen button (`btn_keyboard`, bottom row left of `0`) only resets the
  PIN entry's `im-module` and focuses it (`src/lockscreen.c`,
  `osk_button_clicked_cb` → `focus_pin_entry`), and in Phosh 0.59.0-r1 + Stevia
  0.59.0 that does not raise the OSK. Remaining defect is specific to the
  lockscreen path; needs upstream investigation.
- **Workaround applied:** `pmos` password set to a temporary 6-digit PIN
  **`123456`** (`chpasswd`, verified via `sudo`); `require-unlock=true`,
  `idle-delay=0`. The numeric keypad now unlocks, and the on-screen keyboard
  works inside applications. Change the PIN with `passwd` (old PIN `123456`).
- **OBSERVED side effect (own goal):** installing `py3-atspi` for remote
  AT-SPI diagnostics re-solved the world and upgraded ~50 packages —
  openrc 0.63.2→0.64.1, apk-tools 3.0.10→3.0.11, `postmarketos-base-ui` 66→67,
  `sxmo-utils` r5→r6, glib, dbus-libs, gstreamer, ffmpeg libs, yt-dlp — 1274 →
  1279 packages. `py3-atspi` was removed afterwards; the running Phosh session
  stayed up. `apk fix --simulate` only wants to reinstall `sxmo-utils` (the
  known `mimeapps.list` ownership conflict with `postmarketos-ui-phosh`). A
  cold boot after this upgrade is UNTESTED.
- **SAFETY:** `boot_a` 64 MiB fingerprint still
  `0e064b96d44dc9c9856f13fd6c9a6f55a0dab26776d5c1fb0022ea8589aa20c6`; the
  mkinitfs/boot-deploy triggers rebuilt only `/boot` (`/boot/boot.img`
  `37f53566…`), no partition was written.
- **NEXT:** investigate the lockscreen OSK issue upstream; decide the final
  PIN/password; test cold reboot and the SXMO rollback under their own
  authorization.

## 2026-11-26 — Power button blanked Phosh and could not be woken; blanking disabled

- **Owner report:** keyboard worked once and the system was unlocked with the
  password, then pressing the power button locked the screen and the phone
  stopped reacting (black panel).
- **OBSERVED:** the running session was locked with `DPMS Off` /
  `card0-DSI-1 enabled=disabled` while phosh/phoc were alive; gsd-power's
  `power-button-action` was `suspend`, so the power button blanked and locked
  the session. Wake did not work because the session is launched by tinydm
  autologin, which does not create a logind session (gnome-session:
  "Could not get session path for session"), so Phosh/gsd-power idle handling
  cannot turn the output back on.
- **Recovery OBSERVED:** `rc-service tinydm restart` alone is not enough — the
  old phoc keeps the DRM master and the respawned session fails ("can't access
  tty", phosh exits); tinydm then hits its respawn limit and stops. The working
  sequence is: `rc-service tinydm stop`, kill the leftover
  phosh/phoc/stevia/phosh-session/autologin processes, `rc-service tinydm
  start`; the fresh session comes up unlocked with the panel on.
- **Mitigation applied (persistent):** gsd-power `power-button-action='nothing'`,
  `idle-dim=false`, `sleep-inactive-{ac,battery}-type='nothing'` and timeouts
  0, `org.gnome.desktop.session idle-delay=0`; the SXMO-only
  `guacamoleb-powerkey` daemon was stopped and removed from the default
  runlevel. The panel no longer blanks by itself and the power button no longer
  locks/suspends.
- **Proper fix (follow-up):** start Phosh through greetd+Phrog (PAM/logind
  session) instead of tinydm, so systemd-logind idle/blank/wake works as
  designed; requires its own test window.
- Evidence: [evidence/2026-11-26-phosh-install/desk-now.png](evidence/2026-11-26-phosh-install/desk-now.png)
  (lockscreen keypad with the new numeric PIN being entered, touch responsive
  again).

## 2026-11-26 — Second spontaneous reboot; post-reboot Phosh blocked by a lingering plymouthd

- **OBSERVED:** the phone rebooted by itself while in use at ~10:00 UTC. The
  previous shutdown was unclean (pmsg: ext4 `recovering journal`, orphaned
  inodes); the boot after it logs 10 `arm-smmu … Unhandled context fault`
  entries (~1.38 s) and a `[dpu error] … frame done timeout` (~8.9 s); the
  pre-reboot session log ends with Firefox's GPU `Detect DeviceReset`. This is
  the known kernel/GPU/display instability, not a Phosh defect.
- **OBSERVED (post-reboot session failure):** `plymouthd` (boot splash, pid
  174) stayed alive and kept `/dev/dri/card0` + DRM master. phoc then logged
  `connector DSI-1: Failed to set DPMS property: Permission denied` and
  gnome-session/phosh never came up; one attempt also failed with
  `No backend was able to open a seat` (seatd not ready).
- **FIXED:** killed the lingering `plymouthd`; added OpenRC service
  `guacamoleb-phosh-prep` ([tools/userspace/guacamoleb-phosh-prep.initd](../tools/userspace/guacamoleb-phosh-prep.initd))
  that kills a leftover plymouthd before tinydm (in the default runlevel), and
  `rc_need=seatd` in `/etc/conf.d/tinydm`. Session recovered with the usual
  clean sequence: stop tinydm, kill leftover phosh/phoc/stevia/autologin,
  start tinydm. phosh/phoc/stevia/gnome-session up, panel on, lock screen
  showing.
- **SAFETY:** `boot_a` fingerprint still `0e064b96…aa20c6`; no flash, no
  partition writes.
- **NEXT:** if the spontaneous reboot repeats, capture the panic with a
  non-quiet console or a persistent pstore dmesg record; consider software
  rendering for Firefox to reduce GPU resets. Evidence:
  [docs/evidence/2026-11-26-reboot-2](evidence/2026-11-26-reboot-2/README.md).

## 2026-11-26 — Power key blanked the panel; power turned into a wake-only button

- **Owner report:** screen black, phone does not react to power/V+/V-/touch.
  **OBSERVED:** the phone was alive (uptime unchanged, phosh/phoc/stevia
  running) with `DPMS Off` / `card0-DSI-1 enabled=disabled`; the only way to
  get the panel back was `org.gnome.ScreenSaver.SetActive(false)`
  (`tools/userspace/phosh-wake.sh`).
- **Root cause (OBSERVED/INFERRED):** a short power press makes Phosh lock the
  screen; 26–30 s later phoc logs `connector DSI-1: Turning off`. Touch, the
  volume keys and further power presses do not unblank it — the tinydm session
  has no logind session, so Phosh/gsd-power cannot run idle/wake handling.
  `/sys/class/drm/card0-DSI-1/dpms` is read-only (0444) for root, so the panel
  cannot be forced on from userspace either.
- **Fix applied:** new OpenRC service `guacamoleb-wake-key`
  ([tools/userspace/guacamoleb-wake-key.py](../tools/userspace/guacamoleb-wake-key.py),
  [initd](../tools/userspace/guacamoleb-wake-key.initd)) grabs
  `/dev/input/event0` (pm8941_pwrkey) with `EVIOCGRAB`, so Phosh never sees the
  power key; on a press it runs `/home/pmos/phosh-wake.sh` if the panel is off.
  The power button is now wake-only (pressing it with the panel on does
  nothing). A long power hold still resets the phone at the PMIC level.
- **Limitation:** the wake call uses Phosh's screen-saver interface which also
  dismisses the lock without a PAM prompt; proper fix is a real logind session
  (greetd+Phrog). Remote wake: `sh /home/pmos/phosh-wake.sh` over SSH.
- Evidence: [docs/evidence/2026-11-26-phosh-install/wake-test.png](evidence/2026-11-26-phosh-install/wake-test.png)
  (panel back on after the remote wake).

## 2026-11-26 — Settings Bluetooth fixed (truncated autostart files); Firefox on software rendering

- **OBSERVED:** BlueZ 5.88 was running, the controller was powered and paired
  devices worked, but Settings → Bluetooth showed "No Bluetooth Found" and no
  device list. `gnome-bluetooth`/the BT panel need
  `org.gnome.SettingsDaemon.Rfkill`, which was not running.
- **Cause (OBSERVED):** **20 files under `/etc/xdg/autostart` were 0 bytes**
  (all `org.gnome.SettingsDaemon.*` plus `gcr-ssh-agent`, `udiskie`,
  `user-dirs-update-gtk`, `localsearch-3`). The interrupted install left the old
  files truncated and the correct content in adjacent `.apk-new` files, so
  gnome-session logged "could not be parsed or references a missing TryExec
  binary" and started none of the gsd components.
- **FIXED:** new
  [tools/userspace/repair-broken-autostart.sh](../tools/userspace/repair-broken-autostart.sh)
  restores every 0-byte `.desktop` from its `.apk-new` copy (20 files). After a
  session restart all 18 gsd components start and Settings → Bluetooth shows
  the adapter and the paired devices
  ([before](evidence/2026-11-26-phosh-install/cc-bt2.png),
  [after](evidence/2026-11-26-phosh-install/cc-bt5.png)); the gnome-session
  warnings are gone.
- **Firefox:** no profile existed. Created `user.js` with software-rendering
  prefs in `~/.mozilla/firefox/hkjf1hs2.default-release/` (copy also in
  `software.default`; template in
  [tools/userspace/firefox-software-user.js](../tools/userspace/firefox-software-user.js)):
  `gfx.webrender.software=true`, `gfx.canvas.accelerated=false`,
  `layers.acceleration.disabled=true`, `webgl.disabled=true`, hardware video
  decoding off. Verified: `prefs.js` contains those prefs after a headless
  start. Slower, but keeps Firefox off the unstable GPU; delete `user.js` to
  revert.
- The Phosh session was restarted to pick up the restored gsd components; PIN,
  the power-wake helper and the other fixes stayed in place.

## 2026-11-26 — OSK is a manual toggle in Phosh 0.59; power key now locks/wakes

- **Owner report:** in the Console app the on-screen keyboard could not be
  invoked, and the power button did not react.
- **OBSERVED:** Phosh 0.59 does **not** pop the OSK up by itself; the only
  callers of `phosh_osk_manager_set_visible()` are the home-bar **powerbar
  pill** (tap toggles the OSK, `src/home.c:on_powerbar_pressed` in phosh
  v0.59.0), the lock screen (hides it) and the overview (hides it). The
  keyboard itself works: `gdbus … sm.puri.OSK0.SetVisible true` shows it and it
  stays visible while a focused app (foot, Text Editor) is in front
  ([osk-focus1.png](evidence/2026-11-26-phosh-install/osk-focus1.png)).
  Also set `mobi.phosh.osk ignore-hw-keyboards=true`: the paired "BT5.2 Mouse"
  exposes a keyboard interface and a hardware keyboard normally suppresses the
  OSK.
- **Power button:** the helper now gives it a deterministic action instead of
  the broken blank/wake path: panel off → wake (`phosh-wake.sh`), unlocked →
  lock (`phosh-lock.sh`, verified: `ScreenSaver.GetActive=true`, DPMS off),
  locked → nothing. A long power hold still resets the phone at the PMIC level.
  Limitation: waking goes through `ScreenSaver.SetActive(false)`, which also
  dismisses the lock without a PAM prompt.
- New/changed files:
  [tools/userspace/phosh-lock.sh](../tools/userspace/phosh-lock.sh),
  [tools/userspace/guacamoleb-wake-key.py](../tools/userspace/guacamoleb-wake-key.py).

## 2026-11-26 — No sound: the running M2 kernel has no audio subsystem; BT audio is the only software workaround

- **Owner report:** volume keys work (Phosh shows the volume slider) but there is
  no sound; a video in Firefox is silent.
- **OBSERVED (current boot, kernel `7.0.0-sm8150-panel`):**
  `/proc/asound/cards` = `--- no soundcards ---`; `/dev/snd` has only `timer`;
  dmesg has no WCD934x/SLIMbus/ADSP probes; ALSA/PipeWire/WirePlumber run fine
  (wireplumber, pipewire-pulse, Firefox are PipeWire clients) but there are no
  sinks. In the M2 device tree the audio nodes are **disabled**:
  `/sys/firmware/devicetree/base/soc@0/slim-ngd@171c0000/status` = `disabled`,
  the ADSP remoteproc nodes are `disabled`, and `/sound` has no
  `compatible`/`status`. Loading `snd-soc-sm8150` cannot help because the codec
  (WCD934x) and SLIMbus/ADSP nodes are not enabled.
- **UPSTREAM/OBSERVED (previous hardware session):** audio works only on the
  test kernel `7.0.0-sm8150-subsys-m2` (RAM-booted image
  `build/bringup-kernel-m2/boot-subsystems-m2.img`, 25 862 144 B,
  sha256 `6e99ee94…`): a 20 s 1 kHz tone was owner-confirmed audible through the
  speakers (`QUAT_MI2S_RX Audio Mixer MultiMedia1` + both TFA9874 unmuted).
  Restoring built-in sound therefore means another `fastboot boot` hardware
  session with the subsystem image (RAM boot only, no flash, explicit owner
  authorization required) — and that test kernel/config still needs work before
  it can be a permanent boot image.
- **Workaround available now:** PipeWire's `bluez5` SPA plugin and WirePlumber
  are installed and running, so Bluetooth headphones/speakers can provide the
  audio sink without any kernel change (A2DP). Not yet tried on this unit.
