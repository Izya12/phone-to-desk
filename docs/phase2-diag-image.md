# Phase 2 — diagnostic RAM boot image

Date: 2026-11-20. Build host: the Docker-based Debian container from Phase 1
(see [phase1-build.md](phase1-build.md)). Nothing has been run on the phone yet.

## Purpose and safety constraints

Phase 2 of the plan asks for a **separate, self-contained boot image** that:

- contains its own initramfs (no dependency on the Phase 1 root filesystem),
- provides USB networking, a shell and SSH,
- leaves internal partitions **unmounted or read-only**,
- is booted with `fastboot boot` (RAM only, no partition writes) to observe how
  the stock bootloader and hardware react.

The image below implements that: its init mounts only `proc`, `sys`,
`devtmpfs`, `devpts`, `tmpfs` and `configfs`; it never calls `fsck`, `blkid`,
`swapon`, `mkfs` or mounts a block device. All logs live in tmpfs and die on
reset by design. The bootloader overlay (DTBO) is left untouched — the plan
records that booting GM1901 with the intact overlay is **UNTESTED**, and that
is exactly what the first temporary boot will measure.

## Image identity

| Item | Value |
|---|---|
| Image | `artifacts/pmos/2026-11-20-diag/oneplus7-gm1901-test-ram.img` |
| Size | 18 636 800 B (fits the 100 663 296 B `boot` partition and the 805 306 368 B fastboot download limit) |
| SHA-256 | `6e242a24ff1160992c4e3f0d275516338ebf3b62e8a68f057ee0be265c9c11a4` |
| Android boot header | v0, page size 4096, kernel addr `0x00008000`, ramdisk addr `0x01000000`, tags `0x00000100` |
| Kernel blob | 17 096 278 B = `Image.gz` 16 998 250 B (kernel 7.0.0-sm8150, sha256 `367414e3…`) + appended `sm8150-oneplus-guacamoleb.dtb` 98 028 B (sha256 `8bcbe47d…`, `msm-id <339 0x20000>`, `board-id <0 0>`) |
| Ramdisk | 1 533 219 B gzip newc cpio, sha256 `240f247e7a5ee6b7dee11c0c5acd44aa2907cecc67406c4f024ddb1a6a3297f7` |
| Cmdline | `console=tty0 loglevel=7 rdinit=/init panic=10 diag=1` |

Packer: `tools/mk_android_bootimg.py` (reproduces the `postmarketos-installkernel`
`append_dtb=true` layout; the same layout was verified in the Phase 1 exported
boot image).

## Initramfs contents

Built by `tools/diag/build-initramfs.sh` from an Alpine aarch64 mini rootfs
(`busybox-static` 1.38.0, `dropbear` 2026.94 + musl/utmps/zlib/skarnet libs):

- `/init` — the diagnostic init (see `tools/diag/init`):
  - mounts `proc`, `sys`, `devtmpfs`, `devpts`, tmpfs `/tmp`, `configfs`;
  - RNDIS USB gadget via configfs (`usb_gadget/g1`, `rndis.usb0`, UDC from
    `/sys/class/udc`), then `usb0` = `172.16.42.1/24` (PC side `172.16.42.2`);
  - QEMU test mode (`diag.qemu=1` on the cmdline) uses `eth0` + DHCP instead;
  - starts `dropbear -R -F -E -s` (host keys generated in RAM, password logins
    disabled, key-only) with the build test key in `/root/.ssh/authorized_keys`;
  - starts `/bin/collect.sh` and keeps PID 1 alive (RAM logs survive SSH
    disconnects; lost on reset).
- `/bin/collect.sh` — bounded collector in `/tmp/collect`: `/dev/kmsg` stream
  (`kmsg.log`) and 5-second snapshots (`snapshots.log`) of mount table, block
  device *listing*, network, USB, power supply, thermal, DRM connector status
  and modes, UDC state; 4 MB rotation per file.

Offline safety audit (part of the build, non-comment lines only): no `fsck`,
`blkid`, `swapon`, `mkswap`, `mkfs`, `partprobe`, `tune2fs`, `e2fsck`, no
`mount -t ext*/f2fs/btrfs/xfs`, no `/dev/block/*` or `/dev/sd*` access. Result:
`safety audit OK`. Shell syntax checked with the target busybox (`ash -n`).

## Isolated VM test (QEMU `virt`, aarch64)

The kernel and initramfs were booted in **QEMU aarch64 virt** (cortex-a53,
1 GiB, virtio-net) with `diag.qemu=1`; this exercises real kernel boot, init,
SSH, logger and tmpfs behaviour (not the sm8150 hardware or USB gadget).

Observed (raw evidence: `artifacts/pmos/2026-11-20-diag/qemu-serial.log`,
`qemu-ssh-output.txt`):

- `Run /init as init process`; banner printed; `QEMU mode`; `udhcpc` got
  `eth0 10.0.2.15/24 gw 10.0.2.2`; `dropbear started pid=98`; `collector started pid=101`.
- SSH pubkey login as `root` succeeded (`Pubkey auth succeeded … ssh-ed25519`).
- Mount table inside the guest: `rootfs`, `proc`, `sysfs`, `devtmpfs`,
  `devpts`, `tmpfs /tmp`, `configfs` — **no block device mounted**.
- `/tmp/collect/kmsg.log` and `snapshots.log` created and growing; after the
  SSH session was closed for 15 s and reconnected, uptime advanced
  (29.8 → 45.1 s) and `snapshots.log` grew (162 → 243 lines) — the collector
  keeps running across disconnects.
- `uname -a`: `Linux gm1901-diag 7.0.0-sm8150 #4-postmarketos-qcom-sm8150 SMP PREEMPT … aarch64`.

Not testable in this VM: sm8150 clock/regulator/display drivers, the USB DWC3
device-mode controller, the RNDIS gadget and the stock ABL/DTBO behaviour —
these are the hardware observations the temporary boot is for.

## Hardware step (needs the owner)

Preconditions: phone in Android, screen unlocked, USB debugging authorized,
USB connected, battery 100 % (observed), recovery path known (force reboot by
holding Power, or `fastboot reboot` back to Android). The image is booted, not
flashed: no partition writes, DTBO untouched, Android remains intact.

Commands prepared (to run in an owner-controlled interactive terminal):

```powershell
adb -s 37d5a1f7 reboot bootloader
fastboot -s 37d5a1f7 getvar current-slot
fastboot -s 37d5a1f7 boot .\artifacts\pmos\2026-11-20-diag\oneplus7-gm1901-test-ram.img
```

Expected: ABL accepts the image and the kernel starts; the phone may show a
blank/`tty0` console; on the PC a new USB network adapter ("RNDIS") should
appear, then `ssh -i artifacts/pmos/2026-11-20/ssh/id_ed25519 root@172.16.42.1`.
Possible failure modes (no writes): ABL rejects the image (fastboot error stays
in the transcript), kernel hangs before USB (phone reboots or stays black) —
recover with Power long-press / `fastboot reboot`.

Evidence to capture around the test (Gate 2): fastboot transcript, `getvar`
values, battery, image SHA-256, original DTBO digest (`9ddc90cf…` slot b,
`4e03b331…` slot a) and boot partition digests re-read after the test to prove
nothing changed, mount table from the RAM system, collector logs exported
before reboot, and the return-to-Android result.

## Open items

- Wi-Fi firmware: **bundle prepared and validated offline** — see
  [phase2-wifi-firmware.md](phase2-wifi-firmware.md). A separate Wi-Fi-enabled
  variant of this image exists
  (`oneplus7-gm1901-test-ram-wifi.img`, sha256 `fdaa998e…`, 59 150 336 B,
  cmdline adds `diag.wifi=1`); this USB-only image and its hash are unchanged.
  Wi-Fi itself remains UNTESTED on hardware.
- The USB gadget path (RNDIS, `usb0` 172.16.42.1) is exercised only on the
  phone; the VM test used `eth0`.
- ADB was showing `unauthorized` at preparation time, so the owner must
  authorize USB debugging before the bootloader step (it was authorized again
  later during the firmware work).
