# Root filesystem storage & boot-chain plan — Debian 13 on OnePlus 7 (GM1901)

Status: Phase B storage/boot deliverable for the native-Debian migration.
Written 2026-11-22 by `storage-planner`. Every claim is labelled:

* **OBSERVED** — measured on this unit (read-only) during this session.
* **UPSTREAM** — documented kernel/util-linux/pmOS behaviour, quoted with source.
* **INFERRED** — derived from the above, not directly measured.
* **UNTESTED** — no physical evidence yet; must be proven at the gate named.
* **FAILED** — a measured attempt that did not work (kept as evidence).

No hardware behaviour is claimed beyond what was physically observed. The
device was accessed read-only only (`ssh pmos@10.187.1.109`); no device write,
no reboot, no fastboot, no sudo was performed for this document.

Related files:

| Role | Path |
|---|---|
| Frozen initramfs wrapper (source of truth) | `tools/debian-migration/storage/initramfs/init.debian` |
| Boot-image builder / verifier | `tools/debian-migration/storage/build_boot_image.py`, `bootimg_v2.py` |
| Ramdisk surgery (proven pmOS cpio + 1 file) | `tools/debian-migration/storage/repack_ramdisk.py` |
| Offline failure-injection harness | `tools/debian-migration/storage/test-wrapper.sh` (+ `run-harness.sh`), on top of `lib-ownership.sh` |
| Ownership / host-safety library | `tools/debian-migration/storage/lib-ownership.sh` (+ `QUARANTINE-README.txt`) |
| Ownership library unit test (no kernel resources) | `tools/debian-migration/storage/test-ownership-lib.sh` |
| Isolated happy-path proof | `tools/debian-migration/storage/proof-happy-path.sh` |
| Capability probes | `capability-probe.sh`, `loop-partscan-probe.sh`, `container-partnode-probe.sh` |
| Candidate boot image (deliverable) | `build/debian-rootfs/boot-debian-test.img` |
| Evidence | `artifacts/debian-migration/storage/` |

---

## 0. TL;DR — the chosen design and the frozen artifacts

1. `boot_a` stays **M2** (`build/m2-dp2p/boot-m2-dp2p.img`, sha256 `f92c067e…`)
   and the postmarketOS rootfs is **never reformatted**.
2. Debian 13 arm64 lives as **one sparse ext4 image file** on the existing
   pmOS root filesystem: `/var/lib/debian/debian-root.img` (**STAGE 1: 8 GiB**
   nominal), reached through a **nested loop device**.
3. It is booted only by `fastboot boot build/debian-rootfs/boot-debian-test.img`
   — a **temporary RAM boot that writes no partition** (proven on this unit for
   DP-2p, facts §3).
4. That image reuses the **exact M2 kernel payload** (`Image-m2-dp2p.gz`) and
   the **exact DP-2p DTB** extracted from the M2 boot image, plus the
   **byte-identical proven pmOS ramdisk with exactly one added file**:
   `/init.debian`, a PID-1 wrapper started via `rdinit=/init.debian`.
5. With `debian.boot` **absent** the wrapper does not touch the system and
   `exec`s the original `/init`: **the same image is the control image** and
   boots the proven pmOS system.
6. With the marker **present** the wrapper mounts the nested stack
   (outer pmOS ext4 **read-write**, Debian image **read-write**), verifies 11
   hard preconditions, keeps the outer mount reachable inside the new root,
   and `switch_root`s to the Debian `/sbin/init` (systemd becomes PID 1).
7. **Any failure before switch_root** rolls back every mount and loop device,
   proves the rollback against `/proc/mounts` + `losetup -a`, and only then
   `exec`s the original `/init` (proven pmOS path). If the rollback cannot be
   verified the wrapper **refuses** to boot and yields a single diagnostic
   shell — it never loops and never panics.
8. **After switch_root there is no automatic fallback** (case B below);
   recovery is an independent, external procedure: force power-off → plain
   reboot → ABL boots the unchanged `boot_a` (M2) → pmOS. Slot B is never a
   recovery target.

### Frozen artifacts (validator-verified wrapper; final candidate)

| Artifact | Size | SHA-256 |
|---|---|---|
| Wrapper `/init.debian` (**FROZEN**) | 28 857 B | `9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe` |
| Debian initramfs (cpio.zst ramdisk) | 8 681 082 B | `dcaa9f492544fdc071cdc2d592df985446160b4f73b98075e9ab395fbbe644d3` |
| Debian initramfs (uncompressed cpio) | 24 153 640 B | `c84556b949780afac296701f258237049575a7b501c902de680c829699926c66` |
| **Candidate boot image** | **25 808 896 B** | **`9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a`** |
| Kernel payload (byte-identical to M2) | 17 118 195 B | `b6a1059a…` (= `Image-m2-dp2p.gz` `1ab5a8e1…` + DTB `8d194490…`) |
| Proven pmOS ramdisk inside it | original 10 464 295 B | `6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe` (content preserved, recompressed) |

**FREEZE STATEMENT.** Wrapper `9e946b2b…` is final. It passed independent
static verification (WRAP-1 … WRAP-10) and is not to be modified unless a test
proves a real defect. The candidate boot image listed above already contains
this wrapper and the fixed cpio (`init.debian` mode `0100755`); **no rebuild is
needed**. Any earlier image (e.g. sha `d8391598…`, 25 808 896 B, or the
malformed 18:05 ramdisk whose `init.debian` had mode `0000755`) is **superseded
and must not be used**.

---

## 1. Storage map (OBSERVED, read-only, 2026-11-22)

```
/dev/sda                     UFS LUN 0, whole-device Android GPT, 251 532 410 880 B
└─ sda19                     userdata, 243 561 607 168 B (237 853 132 KiB)
   └─ loop0                  losetup -a: /dev/loop0: []: (/dev/sda19)
      ├─ loop0p1             503 316 480 B   ext2  pmOS /boot   mounted /boot
      └─ loop0p2             243 049 881 600 B ext4 pmOS /      mounted /
```

* **`losetup -a` (OBSERVED, verbatim)** — the outer loop is backed by the
  **block device** `/dev/sda19`, not by a file:
  `/dev/loop0: []: (/dev/sda19)`
* **Nested pmOS GPT inside sda19** (OBSERVED via `/proc/partitions` and
  `/sys/class/block/loop0p*/`):
  * `loop0p1` = 491 520 KiB = 503 316 480 B, start sector 16 384 × 512 =
    8 388 608 B (DERIVED: p2_start − p1_size).
  * `loop0p2` = 237 353 400 KiB = **243 049 881 600 B**, `start = 999 424`
    sectors = 511 705 088 B (`/sys/class/block/loop0p2/start`, OBSERVED).
  * image span 243 561 607 168 B; after p2 (ends 243 561 586 688) 20 480 B of
    backup GPT — the arithmetic is consistent, so **no unallocated space** in
    the nested image beyond that.
* **Filesystems** (OBSERVED `blkid`):

| Device | LABEL | UUID (fs) | TYPE | BLOCK_SIZE | PARTUUID (nested GPT) |
|---|---|---|---|---|---|
| loop0p1 | `pmOS_boot` | `2c7390a1-0a2c-45ac-a723-457f7fd3dd65` | ext2 | 4096 | `7c7e175c-17fd-4915-bf2d-71e49d448a2f` |
| loop0p2 | `pmOS_root` | `1068bfc7-40ba-43ec-89d3-d3be21571a70` | ext4 | 4096 | `11c8dc5b-e042-4af1-9594-a73d59dd0dfa` |

* **Mount options** (`/proc/mounts`, OBSERVED):
  `/dev/loop0p2 / ext4 rw,relatime` ; `/dev/loop0p1 /boot ext2 rw,nosuid,nodev,noexec,relatime`.
  `/etc/fstab` matches by **filesystem UUID**, not PARTUUID, and uses
  `pass 0` for both (no boot-time fsck):
  `UUID=1068bfc7-… / ext4 defaults 0 0` and
  `UUID=2c7390a1-… /boot ext2 nodev,nosuid,noexec 0 0`.
* **Capacity** (OBSERVED):

| Metric | Value |
|---|---|
| `df -B1 /` total / used / available | 236 172 738 560 / 1 758 314 496 / **222 246 096 896 B = 207.00 GiB** |
| `stat -f /` | bsize 4096, blocks 57 659 360, free 57 230 090, **avail 54 259 307** |
| root-ext4 **reserved** blocks (5 %) | free − avail = 2 970 783 blocks = **11 883 132 672 B ≈ 11.07 GiB** (root-only) |
| inodes | 26 715 872 total, 17 676 used (0 %), 26 698 196 free |
| `/boot` | 471 445 504 B total, 73 920 512 used, **372 359 168 B free** |
| `/boot` contents | `boot.img` 27 561 984; `initramfs` 10 455 580; `linux.efi` 17 056 256; `sm8150-oneplus-guacamoleb.dtb` 99 165 (**Stage-A DTB**); `vmlinuz` 16 998 183; `dtbs/` |
| modules / firmware | `/lib/modules/{7.0.0-sm8150,7.0.0-sm8150-panel}`; `/lib/firmware` 87.4 MB |

* **Kernel cmdline** (OBSERVED `/proc/cmdline`): the boot image header cmdline
  comes first (`quiet splash … pmos_boot_uuid=… pmos_root_uuid=… pmos_rootfsopts=defaults`),
  then ABL appends its own tokens, including
  `root=PARTUUID=764f4c5b-a2ed-45b4-c3f4-0ddd12fc7187`, `skip_initramfs`, `ro`,
  `init=/init`, `androidboot.slot_suffix=_a`, `androidboot.verifiedbootstate=orange`,
  `androidboot.enable_dm_verity=1`, `androidboot.serialno=37d5a1f7`.
  **Important:** pmOS never uses `root=`; it resolves its partitions by
  **filesystem UUID** via `blkid --uuid`. The `PARTUUID 764f4c5b…` belongs to
  the **outer Android GPT** entry for userdata, not to the nested pmOS GPT.
* **Loop driver facts** (OBSERVED, needed by §7):
  `/sys/module/loop/parameters/max_part = 0`, `max_loop = 8`,
  `/sys/block/loop0/loop/partscan = 1`. The proven pmOS boot creates
  `loop0p1/p2` with `losetup -Pf`, so **per-device partscan works on this
  kernel even with `max_part=0`** (the flag overrides the default).
* **`/var/lib/debian` does not exist** (OBSERVED) — the staging path is new.
* **Power/panic facts**: `CONFIG_PANIC_TIMEOUT=0` in the M2 kernel config
  (OBSERVED config), so a panic at initramfs time **hangs** until userspace
  sets `/proc/sys/kernel/panic` (pmOS sets it to 120 later). The candidate boot
  image therefore appends **`panic=30`** so a Debian PID-1 death reboots
  automatically instead of hanging (UPSTREAM kernel-parameter semantics;
  on-device behaviour UNTESTED).

---

## 2. Current boot → switch_root chain, traced through the real pmOS scripts

The Beijing/DP-2p/M2 proved chain is: **bootloader → M2 kernel + proven pmOS
mkinitfs ramdisk (`init` → `init_2nd.sh`) → subpartition loop → pmOS root →
`switch_root /sysroot /sbin/init`**. All line references below are from the
ramdisk extracted out of `build/m2-dp2p/boot-m2-dp2p.img` (byte-identical
members, see §10).

### 2.1 `/init` (2 093 B, sha256 `308803a8…`)

| Line | Code | Meaning |
|---|---|---|
| 1 | `#!/bin/busybox ash` | static-path shebang; kernel execs `/init` from the initramfs |
| 12–14 | `trap 'halt -f' USR1; …poweroff -f USR2; …reboot -f TERM` | PID-1 power verbs |
| 21 | `. ./init_functions.sh` | **relative** source: cwd must be `/` |
| 32–33 | `/bin/busybox --install -s` ; `busybox-extras --install -s` | materialise applet symlinks (the ramdisk ships **no** applet symlinks; 0 of 46 symlinks point at busybox) |
| 36 | `mount_proc_sys_dev` | /proc, /sys, devtmpfs /dev, tmpfs /run, configfs, devpts |
| 37 | `parse_cmdline < /proc/cmdline` | consumes `pmos_boot_uuid`, `pmos_root_uuid`, `pmos_rootfsopts`… |
| 38–41 | `setup_log`, `setup_firmware_path` | logging + `/lib/firmware/postmarketos` |
| **45** | `jump_init_2nd` | **unconditional** hand-over: `exec /init_2nd.sh` (function at `init_functions.sh:324`, exec at :330) |
| 50–52 | `setup_mdev`, `load_modules /lib/modules/initramfs.load` | **dead code** in this self-contained ramdisk (no `/lib/modules/initramfs.load`) |
| 63–70 | `mount_subpartitions`, boot partition, `extract_initramfs_extra` | also dead (after the exec at 45) |
| 82 | `fail_halt_boot` | unreachable in the normal path |

### 2.2 `/init_2nd.sh` (2 866 B, sha256 `5b7b1d09…`)

| Line | Code | Meaning |
|---|---|---|
| 9–10 | `. /init_functions.sh` ; `. /init_functions_2nd.sh` | absolute sources |
| 20 | `setup_udev` | udevd starts (the rootfs later replaces it) |
| 22–23 | `setup_usb_network`, `start_unudhcpd` | USB NCM recovery path |
| 32 | `setup_dynamic_partitions` | Android dynamic partitions (not needed here) |
| 34 | `run_hooks /hooks` | hook directory (absent in the shipped ramdisk) |
| **44** | `mount_subpartitions` | first real call (the one at `/init:63` is dead) |
| 48 | `wait_root_partition` | 30 × 1 s poll → `fail_halt_boot` |
| **53** | `mount_root_partition` | mounts the pmOS root **rw** at `/sysroot` |
| 54 | `resize_filesystem_after_mount /sysroot` | no-op without a resize request |
| 58–61 | boot partition into `/sysroot/boot` if fstab is empty | pmOS fstab is not empty → skipped |
| 63 | `init="/sbin/init"` | the target of the switch |
| 91 | `killall udevd syslogd unudhcpd` | initramfs daemons are killed before the switch |
| 103 | `rm /dev/log` | stale socket from the initramfs devtmpfs |
| **106** | `exec switch_root /sysroot "$init"` | **the actual switch** (util-linux binary, see §7.5) |
| 108–111 | failure messages + `fail_halt_boot` | only reached if the exec returns |

### 2.3 `init_functions.sh` (40 549 B, sha256 `53693107…`) — the parts that matter

| Line | Function / code | Meaning |
|---|---|---|
| 56–123 | `parse_cmdline_item` | `pmos_root_uuid`→`root_uuid` (:88–90), `pmos_boot_uuid`→`boot_uuid` (:65–67), `pmos_rootfsopts`→`rootfsopts` (:91–95) |
| 273–289 | `mount_proc_sys_dev` | `proc` :275, `sysfs` :276, `devtmpfs` :277, `tmpfs /run` :278, `configfs` :281, `devpts` :284–285 |
| 324–331 | `jump_init_2nd` | `exec /init_2nd.sh` |
| 358–432 | `mount_subpartitions` | skip if `PMOS_ROOT`/`PMOS_BOOT` already set (:360); candidates `/dev/disk/by-partlabel/userdata`, `system*`, `/dev/mapper/system*` (:363); **`losetup --show -Pf --direct-io=on`** (:369, plus optional `--sector-size` :370–372); partition-only filter (:386); `fdisk` 2-partition heuristic (:399–402); `losetup` (:406); validate with `find_root_partition` (:415); detach on mismatch (:419) |
| 448–492 | `find_partition` | `blkid --uuid "$uuid"` (:461) → **filesystem UUID**, then path (:471), label (:482), extra token (:487) |
| 494–512 | `find_root_partition` | caches `PMOS_ROOT` |
| 514–532 | `find_boot_partition` | caches `PMOS_BOOT` |
| 545–595 | `check_filesystem` | `e2fsck -p` — only used for the **boot** partition when mounted rw (:615) |
| 658–688 | `wait_partition` / `wait_boot_partition` / `wait_root_partition` | bounded waits, then `fail_halt_boot` |
| **716–767** | `mount_root_partition` | unsupported fs → fail (:730–738); **`mount -t "$type" -o rw"$rootfsopts"`** (:749); requires `/sysroot/usr/lib/os-release` (:763) |

### 2.4 What a custom initramfs must reproduce (conclusions)

From the trace, the **only** operations that are actually mandatory before
`switch_root` on this device are:

1. mount `/proc`, `/sys`, a devtmpfs `/dev` (the kernel already mounts
   `/dev` because `CONFIG_DEVTMPFS_MOUNT=y`), optionally `/run`;
2. `losetup -P` the userdata partition and validate the two subpartitions;
3. mount the root filesystem **rw**;
4. verify it is a bootable rootfs;
5. `exec switch_root <root> /sbin/init`.

Everything else in the pmOS initramfs (udev, USB gadget, splash, dynamic
partitions, hooks, logs export) is convenience/recovery machinery, **not**
required to reach the switch. The dp-2p/M2 chain additionally shows the flags
that are proven on this exact partition: `losetup --show -Pf --direct-io=on`.
For Debian we do **not** need to reproduce udev/mdev: with no udev running,
`devtmpfs` still creates the loop and loop-partition device nodes
(kernel-side), which is all the wrapper needs.

---

## 3. Strategy decision table

The task is: a second, glibc Debian 13 root filesystem on a phone whose only
writable storage is the **existing pmOS ext4 living inside an Android
userdata partition**, with no repartitioning allowed and slot B protected.

| # | Option | Space | I/O | Snapshot / rollback | Failure modes | Verdict |
|---|---|---|---|---|---|---|
| A | **ext4 image file on the existing ext4 root + nested loop** | 207 GiB free already; image grows sparsely | one extra loop layer; buffered I/O; no DIO on the inner loop | image = one file: copy/`rm` is the snapshot | nested-loop hang on outer I/O error; outer fs cannot be cleanly unmounted while Debian runs | **CHOSEN** |
| B | Second partition inside the nested pmOS GPT | needs free space in sda19 — measured **20 480 B** only | native, fast | partition-level | **requires rewriting the userdata GPT** → forbidden (AGENTS.md, facts §8.2) | rejected |
| C | Debian root as a directory inside the pmOS root + bind mount at switch_root | cheapest | native | per-file | `switch_root` needs a *mount point* with a different `st_dev`; bind mount of a subdirectory gives a fragile root (`/` is not the fs root, `systemd` remount/fsck semantics break, no fs isolation, `..` escapes into the host fs) | rejected |
| D | Rewrite sda19 with a new GPT (native Debian partitions) | best | best | partition images | **destroys the proven pmOS installation**, huge write, Phase 6 destructive decision, needs owner re-authorisation | rejected for Phase B (Phase 6 only) |
| E | ext4 image file, **but flashed to boot_a / /boot** | no | fast | no | overwrites the proven boot image / 372 MB boot fs cannot hold 8 GiB | rejected |
| F | RAM-disk Debian root | ~8 GiB of RAM | fast | none | phone has 8–12 GB RAM, no persistence | rejected |

**Why A wins:** it is the only option that (i) keeps `boot_a` and the pmOS
rootfs contents intact, (ii) needs **no partition-table change at all**,
(iii) makes rollback a single `rm`, and (iv) is already the path the proven
boot chain supports (`loop` → `ext4` → `switch_root`), so the new initramfs is
a thin, auditable wrapper rather than a new storage driver.

Measured cost of A: one additional loop layer and buffered I/O through
`file → loop1 → ext4 → loop0p2 → ext4 → loop0 → UFS`. The lead's negative test
(§7.2) shows the outer mount **must** be rw; §7.3 lists the I/O consequences.

---

## 4. Chosen design in detail

### 4.1 Layout

```
/dev/sda19 (userdata, 243 561 607 168 B)
└─ loop0  -P            (rw, util-linux losetup, --direct-io=on, flags proven by pmOS)
   ├─ loop0p1 ext2  pmOS /boot  (untouched)
   └─ loop0p2 ext4  pmOS /      (mounted rw at /outer)
      └─ /var/lib/debian/debian-root.img   sparse ext4, STAGE 1 = 8 GiB
         └─ loop1  (rw) → mounted at /newroot → switch_root target
            (after switch_root the outer mount is moved to /mnt/debian-host)
```

### 4.2 STAGE-1 image

| Property | Value |
|---|---|
| path | `/var/lib/debian/debian-root.img` |
| format | ext4, bare filesystem (no partition table) |
| nominal size | **8 GiB** (STAGE 1); growth path in §5.3 |
| created by | host-side build (`rootfs-builder` owner), transferred (GATE 1, §5.6) |
| expected allocated bytes after build | 1.5–3 GiB typical for Debian 13 + XFCE + AnyDesk; ≤ 8 GiB worst case |
| fs features required | `ext4`, `64bit` optional; **no** `metadata_csum_seed` restriction on this kernel; journals enabled |
| required mount behaviour | mount **rw** by the wrapper; `noatime` |

### 4.3 Why the outer pmOS root is mounted read-write

See §7.2. Short form: `losetup` opens the backing file; a file on a filesystem
mounted read-only cannot be opened `O_RDWR`, the kernel sets
`LO_FLAGS_READ_ONLY` on the inner loop device, and the Debian root comes up
read-only — systemd cannot boot. The lead measured exactly this (FAILED test
transcript in §7.2). pmOS itself mounts this filesystem rw on every boot, so rw
is normal operation for this filesystem, and ext4 journalling makes it safe.

### 4.4 Populating the image (GATED — device write)

**This step is a write to the live pmOS root filesystem and requires a
separate GATE-1 owner authorization. It was NOT performed by this task.** The
exact procedure is in §5.6.

---

## 5. Storage safety model (owner §2) — what "staging the image" really means

**The plan does NOT leave the pmOS rootfs unchanged.** Creating
`/var/lib/debian/` and an 8 GiB sparse file inside the running pmOS ext4 is a
modification of the working root filesystem and needs its own authorization
(**GATE 1**) before any device write. Everything that follows assumes GATE 1 is
granted and executed by the owner in an interactive terminal.

### 5.1 Measured free space and the safety reserve

| Quantity | Bytes | GiB | Source |
|---|---|---|---|
| root ext4 size | 236 172 738 560 | 220.00 | `df -B1` (OBSERVED) |
| used | 1 758 314 496 | 1.64 | `df -B1` |
| **available to non-root** | **222 246 096 896** | **207.00** | `df -B1` |
| reserved for root (5 %) | 11 883 132 672 | 11.07 | `stat -f` free − avail |
| free inodes | 26 698 196 | — | `df -i` |

**Reserve policy (binding for every step below):**

* keep **≥ max(40 GiB, 20 % of the filesystem size) free** at all times;
  20 % of 220.00 GiB = **44.00 GiB**, so the effective reserve is **44.00 GiB**;
* abort any staging/growth step that would leave `df` available < 44.00 GiB;
* never grow the image beyond `available − 44 GiB − 8 GiB` (headroom for
  snapshots and the outer fs journal).

Space math for STAGE 1 (8 GiB nominal):

| Scenario | Allocated by the image | Available afterwards | Reserve 44 GiB kept? |
|---|---|---|---|
| image sparse, typical 2.5 GiB used | 2.5 GiB | 204.5 GiB | yes (160 GiB headroom) |
| image fully allocated (worst case) | 8 GiB | 199.0 GiB | yes (155 GiB headroom) |
| transfer: non-sparse 8 GiB file before `fallocate -d` | 8 GiB transient | 199.0 GiB | yes |
| image + one host-side sparse backup copy | 16 GiB | 191.0 GiB | yes |
| STAGE 2 growth to 20 GiB fully allocated | 20 GiB | 187.0 GiB | yes |

`/boot` and `boot_a` are untouched by any of this: 372 359 168 B free on
`/boot`, and the candidate image (25.8 MB) never goes there.

### 5.2 Unique path, no overwrite

* `/var/lib/debian` **does not exist today** (OBSERVED `ls` → `No such file or
  directory`), so the whole subtree is new. The unprivileged `pmos` user cannot
  create it (`/var/lib` is root:root 0755), so the owner performs a short
  privileged `--setup` step; the transfer itself stays unprivileged.
* staging is collision-proof and hardened (reviewed 2026-11-23):
  1. owner setup: `/var/lib/debian` 0755 root:root and
     `/var/lib/debian/staging` 0750 `pmos:pmos` (`install -d`);
  2. the transfer receives the image as
     `/var/lib/debian/staging/debian-root-<imgs-sha8>-<UTC>.img.partial`,
     opened `O_CREAT|O_EXCL|O_NOFOLLOW` — the name cannot already exist and a
     symlink is never followed;
  3. the receiver fsyncs and hashes the **whole** file on the device; the host
     compares it with the frozen SHA-256; publication does not start otherwise;
  4. the privileged publisher moves the file atomically into the root-owned
     parent directory with `renameat2(…, RENAME_NOREPLACE)` (path substitution by
     the staging owner ends here), opens it `O_NOFOLLOW`, checks regular file +
     exact size + single link + staging-owner match, then `fchown(0,0)` and
     `fchmod(0600)` **before hashing again through the open fd**;
  5. only then a second `renameat2(RENAME_NOREPLACE)` creates
     `/var/lib/debian/debian-root.img`; the name can never replace an existing
     entry, and a partial/unverified file never appears at the final path.
* any pre-existing final path aborts the procedure; nothing is ever written
  over an existing file (the no-replace primitive is authoritative, not an
  advisory `test -e`).
* the pmOS rootfs's own files (`/boot`, `/lib/modules`, `/etc/deviceinfo`, …)
  are never opened for write.

### 5.3 Sparse behaviour (transfer **and** use) and growth

**During use.** The image is a normal sparse file on ext4: blocks are
allocated as ext4 inside the image writes data; holes stay holes. `du -h`
reports allocation, `du --apparent-size`/`stat -c %s` report the 8 GiB nominal
size. Under the nested loop only *written* blocks cause outer-ext4 allocation.

**During transfer** (this is where holes are usually lost):

> **REVISION 2026-11-23 (Gate-1 read-only preflight).** The method below is
> **superseded**. A sparse-preserving SSH stream now writes only the 543
> non-zero 1 MiB chunks of the 8 GiB image (569 376 768 B, ~0.53 GiB) and never
> expands the holes, so the transient 8 GiB allocation is gone. It is implemented
> and offline-verified in
> [`gate1-atomic-transfer-procedure.md`](gate1-atomic-transfer-procedure.md) +
> `tools/debian-migration/gate1/sparse_transfer.py`; the device-side receiver is
> inline `python3 -c` (no helper file is created on the device). Additional
> preflight facts that changed the procedure: `pmos` **cannot write `/var/lib`**
> (`/var/lib` is root:root 0755; `/var/lib/debian` absent), so the transfer runs
> unprivileged into a `pmos`-owned `staging` child and only the two short
> setup/publish steps use owner-interactive read-write sudo. The old method is
> kept below as a fallback/traceability record only.

* `scp` and `ssh 'cat > file'` write every byte → the file becomes **fully
  allocated** (8 GiB) even though it is logically sparse;
* the pmOS busybox is **1.38.0** and its `dd` supports
  `conv=notrunc|noerror|sync|fsync` — **`conv=sparse` is NOT available**
  (OBSERVED `busybox dd --help`), and `rsync` is not installed
  (OBSERVED `no-rsync`);
* **historical method (superseded 2026-11-23; kept for traceability)** — it
  transiently allocates the full 8 GiB before `fallocate -d`; the current method
  is the sparse stream in the revision note above:

```sh
# 1) host: compress (≈2–3 GiB for an 8 GiB sparse image)
zstd -T0 -3 -q -f debian-root.img -o debian-root.img.zst

# 2) host→device: stream and expand (busybox dd; fsync so the next step sees the bytes)
zstd -dc debian-root.img.zst | ssh -i .sshwork/id_ed25519 pmos@10.187.1.109 \
    'dd of=/var/lib/debian/staging/debian-root-<id>.img bs=4M conv=fsync'

# 3) device: restore sparseness by punching out zero extents (util-linux)
ssh … 'fallocate -d /var/lib/debian/staging/debian-root-<id>.img'

# 4) device: verify (read-only)
ssh … 'sha256sum /var/lib/debian/staging/debian-root-<id>.img'

# 5) device: atomic rename to the final path (only if absent)
ssh … '[ ! -e /var/lib/debian/debian-root.img ] && mv /var/lib/debian/staging/debian-root-<id>.img /var/lib/debian/debian-root.img'
```

Transient peak allocation during step 2 is the full 8 GiB; `fallocate -d`
returns the file to its sparse size. The alternative (a `dd conv=sparse`
receiver) is unavailable on this userland — this is exactly why the method is
spelled out rather than "send it with rsync -S".

**Growth (STAGE 2+), performed only while Debian is not running:**

1. snapshot/backup the current image (sparse copy to the host or a second file);
2. `truncate -s 20G /var/lib/debian/debian-root.img` (grows the file; the extra
   range is a hole);
3. `e2fsck -f /var/lib/debian/debian-root.img` (**required** — the filesystem
   must be checked before growing past its last block group);
4. `resize2fs /var/lib/debian/debian-root.img`;
5. re-verify size and record the new sha256 with the boot record.

Growing *within* the existing file (e.g. 8 → 12 GiB) is the same four steps;
`resize2fs` can also run on the mounted Debian root when the file is already
large enough (online grow), but that is not needed for STAGE 1.

### 5.4 SHA-256 verification (after transfer, and before every boot attempt)

* **After transfer**, on the device, as the unprivileged `pmos` user
  (`sha256sum` is a busybox applet → no sudo, read-only):
  it must equal the host's `sha256sum debian-root.img`.
* **Before every `fastboot boot` of the candidate image** (the transfer and the
  boot are separate manual acts, possibly days apart): re-run
  `sha256sum /var/lib/debian/debian-root.img` and compare with the recorded
  value. The wrapper cannot do this cheaply at every boot (hashing 8 GiB from
  UFS adds tens of seconds), so the check is an explicit pre-boot gate:
  **do not boot a Debian image whose hash is not the recorded one.**
* if the hash differs: do not boot; re-stage from the verified host copy.

### 5.5 Backup, deletion, rollback, free-space reclaim

| Operation | Procedure | Space effect |
|---|---|---|
| backup image | `rsync -S`/`scp` the sparse file to the host, or `cp --sparse=always` on a networked host | +0 on the device if copied off-device |
| rollback Debian (remove the whole attempt) | `rm -f /var/lib/debian/debian-root.img`; then `rmdir /var/lib/debian/staging` and `rmdir /var/lib/debian` — each `rmdir` succeeds only when that directory is empty, which proves no leftovers | releases **all** blocks the image allocated |
| rollback verification | `df -B1 /` before/after; `du -h` on the removed path | available must return to ≥ 222.2 GB minus any other change |
| delete staging leftovers (exact files only) | `rm -f /var/lib/debian/staging/debian-root-*.img.partial` (only that generated name pattern; never `rm -r` on a directory) then `rmdir /var/lib/debian/staging` to prove it is empty | releases the transient transfer allocation |
| clean shutdown of Debian | nothing to restore on the pmOS side; see §7.1 for the outer fs state | — |
| full revert of the plan | `rm -f /var/lib/debian/debian-root.img`; `rmdir /var/lib/debian/staging`; `rmdir /var/lib/debian` (empty-directory proof; no recursive deletion) | back to the pre-GATE-1 state |

### 5.6 GATE-1 authorization checklist (device write, NOT performed here)

The owner authorizes **exactly** these separate writes, each run personally in
an interactive terminal (sudo password on the TTY), after re-reading the
measured numbers in §5.1 and the hardened procedure in
[`gate1-atomic-transfer-procedure.md`](gate1-atomic-transfer-procedure.md):

1. fresh battery ≥ 60 %, stable voltage, safe temperature (AGENTS.md);
2. confirm slot A, `boot_a` hash `f92c067e…`, `/` available ≥ 222 GiB,
   `/var/lib/debian` absent, `renameat2(RENAME_NOREPLACE)` available;
3. **step 1 (privileged):** `sparse_transfer.py --setup` — creates
   `/var/lib/debian` 0755 root:root and `staging` 0750 pmos:pmos;
4. **step 2 (unprivileged):** `sparse_transfer.py --execute` — sparse stream
   (≈0.53 GiB written), receiver `fsync`, device-side full SHA-256; the final
   path is not touched;
5. **step 3 (privileged):** `sparse_transfer.py --publish-only <temp>` —
   atomic no-replace move to the root-owned directory, `O_NOFOLLOW` open,
   `fchown(0,0)`/`fchmod(0600)` before hashing, second no-replace `renameat2` to
   `/var/lib/debian/debian-root.img`, directory `fsync`, post-state checks;
6. **step 4 (read-only):** `sparse_transfer.py --verify` plus a TTY
   `sudo sha256sum` of the final image; `df -B1 /` must still show ≥ 44 GiB
   reserve and the file's `du` must equal the host's allocation (±10 %);
7. only then may `fastboot boot build/debian-rootfs/boot-debian-test.img` be
   authorized (a separate, non-writing operation, see §12).

**No repartitioning occurs.** The Android GPT, the nested pmOS GPT, `boot_a`,
`boot_b`, `userdata` boundaries and A/B metadata are never written by any step
of this plan. The only writes are the new directory and image file inside the
existing ext4, and the journalling that the mounted image performs through the
outer filesystem.

---

## 6. Custom initramfs — the wrapper design (frozen)

### 6.1 Why a **wrapper**, not a replacement initramfs

Owner requirement: keep a controlled fallback to the proven postmarketOS path
and never silently replace the working boot image. Therefore:

* the ramdisk of the candidate image is the **proven pmOS mkinitfs ramdisk,
  byte-for-byte per archive member** (49 directories, 46 symlinks, 239 regular
  files = **334 members**, all `entry_sha256` identical to the original), with
  **exactly one added file**: `/init.debian`;
* the kernel starts the wrapper via **`rdinit=/init.debian`** (the original
  `/init` stays where it is, untouched);
* the wrapper's control path `exec`s the original `/init` — i.e. the fallback
  is the *original code*, not a reimplementation.

The build tool proves the property: `repack_ramdisk.summarise()` compares every
original archive entry byte-for-byte (header + name + padding + data) and the
build aborts if anything changed (`artifacts/…/cpio-mode-audit.txt`).

### 6.2 Modes (from the frozen script's header)

| Mode | Trigger | Behaviour |
|---|---|---|
| `control` | **no** `debian.boot` / `debian.root` | mounts `/proc`, reads the cmdline, unmounts `/proc`, `exec /init` — nothing else is touched |
| `fallback` | `debian.fallback` | same as control, explicitly |
| `debian` | `debian.boot=1` (or `debian.root=<path>`) | the full Debian chain |
| `recovery` | `debian.recovery` | diagnostics + shell, **no storage mounts** |
| `ro` | `debian.ro` | **genuinely read-only**: `losetup -r -P` outer, `mount -o ro`, `losetup -r` inner, `mount -o ro`, asserts `ro` in `/proc/mounts` + `(read-only)` in `losetup -a`, then a shell; **never** switch_root |
| `diag` | `debian.diag` | read-**write** mounts + full validation, shell, no switch_root (the RW diagnostic mode — never called "read-only") |

Optional cmdline: `debian.outer=DEV`, `debian.image=PATH`,
`debian.host_mnt=/path`, `debian.debug`.

### 6.3 The chain in `debian` mode

1. mount `/proc` (if not already), parse cmdline with pure-shell helpers (the
   control path must not depend on generated applets), mount `/sys` if needed;
2. `discover_outer`: read-only probe (`losetup -r -P --show -f`) of every
   partition ≥ 100 GiB, then of every partition, then the documented
   `/dev/sda19`; accept only when exactly two subpartitions appear and their
   **filesystem UUIDs** equal `pmos_boot_uuid` / `pmos_root_uuid`;
3. attach the outer container **rw** with the proven flags
   `losetup --show -P --direct-io=on -f` and mount `loopXp2` **rw,noatime** at
   `/outer`;
4. `losetup --show -f /outer/var/lib/debian/debian-root.img`, mount **rw** at
   `/newroot`;
5. **strict validation** (11 hard preconditions, §6.4) — any failure rolls back
   and hands over;
6. `keep_outer_reachable`: `mkdir -p /newroot/mnt/debian-host`, then
   `mount --move /outer /newroot/mnt/debian-host`, then **verify** that the
   target is a mount point and that the backing image is reachable through it.
   Failure here is **fatal** (rollback + hand-over), because an unreachable
   outer mount would leave the live Debian root without a reachable backing fs;
7. `sync`; `exec /usr/bin/switch_root /newroot /sbin/init` (util-linux 2.42.4,
   semantics in §7.5).

### 6.4 The 11 strict pre-switch_root preconditions

Each of these `vfail`s → rollback → original `/init` (never a warning-and-go):

1. `/newroot/sbin/init` exists and is executable;
2. it resolves to a **systemd** binary (`*systemd*` or `*/init`);
3. `…/usr/lib/systemd/systemd` or `…/lib/systemd/systemd` exists and is `-x`;
4. `/newroot/etc/os-release` exists **and declares `ID=debian`**;
5. root structure: `/etc /usr /var /lib /tmp` and `/bin` or `/usr/bin`;
6. directories `switch_root` moves onto: `/dev /proc /sys /run`;
7. aarch64 dynamic loader (`/lib/ld-linux-aarch64.so.1` or `/lib64/…`) is
   executable;
8. glibc (`libc.so.6`) reachable under `/lib/aarch64-linux-gnu` or
   `/usr/lib/aarch64-linux-gnu`;
9. `/lib/modules/$(uname -r)` exists **and is non-empty** (module tree must
   match the running M2 kernel);
10. `/lib/firmware` exists and is non-empty;
11. mount state consistent: `/newroot` is mounted **rw** from the inner loop,
    the loop device still exists, and there is no duplicate mount entry.

After the `mount --move`, the wrapper additionally re-verifies the outer mount
and the backing-file path (§6.3 step 6).

### 6.5 The control property (same image = control experiment)

With `debian.boot` absent, the wrapper:
mounts `/proc` with `/bin/busybox` (no applet installation, no other state
change) → reads the cmdline → `umount /proc` → `exec /init`.
The only observable difference from the proven boot is one log line and a few
milliseconds of shell time. Because the original `/init` and all its scripts
are byte-identical (proven in §10), the control image boots the proven pmOS
system. This is the `B1` test case in §11.

### 6.6 Rollback: mandatory order with **verified state** (8 steps)

The outer pmOS mount is nested **under** the Debian root mount, so the reverse
order is mandatory:

1. `mount --move /newroot/mnt/debian-host /outer` — reverse the outer move
   **first**;
2. **verify** it: `/outer` is a mount point **and** the old nested path is not;
   if not verified, keep `OUTER_MOVED_INTO_NEWROOT=1` and fail — never clear a
   tracking flag on a failed undo;
3. `umount /newroot`; verify it is no longer a mount point (an EBUSY here is a
   real residual, not ignored);
4. `losetup -d <inner>`; verify the device no longer appears in `losetup -a`;
5. `umount /outer`; verify;
6. `losetup -d <outer>`; verify;
7. restore the API filesystems the wrapper mounted (`/sys`, `/proc`) and
   verify;
8. independent final check: none of `/outer`, `/newroot`,
   `/newroot/mnt/debian-host` is a mount point and neither loop device is
   attached. `rollback VERIFIED` is printed **only** from this verified state.

`hand_back` then:
* cleanup verified → `exec /init` (proven pmOS path);
* cleanup **not** verified → **does not** `exec /init`; it prints the residual
  mounts/loop devices, the diagnostics, and enters a **single** recovery shell
  (no retry loop, no repeated fallback);
* `exec /init` itself failing → `FATAL`, logging stops, no loop.

---

## 7. Complete offline boot-chain analysis

### 7.1 Outer pmOS filesystem: mount lifetime and shutdown

* Mounted **rw** by the wrapper before the nested loop is created and moved
  into the new root at `/mnt/debian-host` (after switch_root).
* Lifetime: as long as the Debian kernel runs, the inner loop device holds its
  backing **file** open, which pins the outer ext4 superblock — so the outer
  filesystem **cannot be unmounted while Debian is running** (`umount` returns
  `EBUSY`). This is architectural, not a bug in the wrapper.
* Shutdown: systemd remounts `/` read-only, syncs, then unmounts everything
  else (`systemd-shutdown` walks `/proc/self/mountinfo`), attempting the outer
  mount too; it will fail `EBUSY` while the inner loop still holds the file and
  fall back to a lazy detach — after `sync`, so no data is lost, but the outer
  ext4's clean flag is **not** set. Next mount does a normal **journal replay**.
* Consequence (must be stated, never hidden): **the outer pmOS ext4 is left
  "not cleanly unmounted" after a Debian session**, exactly as after a power
  loss on pmOS. ext4 is journaled and replays; this never means corruption.
  Do not run `e2fsck` on the outer fs as part of Debian boot (it is not in any
  fstab entry; the pmOS fstab uses `pass 0`).
* A `sync` is issued before switch_root (§6.3 step 7) and systemd syncs at
  shutdown; that is the strongest achievable state.

### 7.2 Why rw outer is mandatory — measured FAILED negative test

The lead measured this in a privileged container (2026-11-22) and it is
reproduced by the harness case `H4`:

```
outer dev: /dev/loop0 opts=ro,relatime
inner dev: /dev/loop1
mount: WARNING: source write-protected, mounted read-only.
nested mount: /dev/loop1 ext4
cannot create newroot/proof.txt: Read-only file system
```

Mechanism (UPSTREAM): `losetup` opens the backing file; on a read-only mount
`O_RDWR` fails and the loop driver sets `LO_FLAGS_READ_ONLY`, so the inner
filesystem is mounted read-only and systemd cannot boot. There is no userspace
workaround (the backing filesystem is mounted `ro`). `debian.ro` exists only
for inspection and is documented as **not** a boot path.

### 7.3 Root mount flags and read-write behaviour

| Layer | Device | Mount | Flags |
|---|---|---|---|
| outer | `loopXp2` | `/outer` | `rw,noatime` (`-t ext4`) |
| inner | `loopY` | `/newroot` | `rw,noatime` (`-t ext4`) |
| after switch_root | `loopY` | `/` | as the kernel sees it; systemd `systemd-remount-fs` may remount `/` rw (already rw) |
| after switch_root | `loopXp2` | `/mnt/debian-host` | `rw,noatime` |

The Debian image's `/etc/fstab` should contain **no** entry for
`/mnt/debian-host` and `pass 0` for `/` (avoid boot-time fsck of a filesystem
that is already mounted rw through a loop stack).

### 7.4 Loop device allocation / teardown determinism

* The wrapper **never assumes** `/dev/loop0`: every attach uses
  `losetup --show -f` (util-linux: allocate the first free device and print
  its path) and the returned path is stored. On a clean boot with no other loop
  users the outer becomes `/dev/loop0` and the inner `/dev/loop1`, matching the
  documented layout — but this is a *consequence*, not an assumption.
* `losetup -f` races: two concurrent `losetup -f` processes could pick the same
  device; the wrapper is PID 1 and single-threaded before switch_root and no
  other process runs in the initramfs, so no race exists in this phase.
* Teardown: the wrapper detaches every device it created (verified, §6.6). On
  the successful boot the two devices stay attached for the lifetime of the
  system, which is required — detaching them would turn the live root into a
  dead block device.
* `CONFIG_BLK_DEV_LOOP_MIN_COUNT=8` and `max_loop=8` (OBSERVED):
  `loop-control` allocates beyond 8 on demand; only 2 are used here.

### 7.5 Exact `switch_root` semantics used by this image

The ramdisk ships **util-linux 2.42.4** `/usr/bin/switch_root` (67 432 B,
strings `util-linux 2.42.4`, `old root filesystem is not an initramfs`; **not**
the busybox applet). From `sys-utils/switch_root.c` v2.42.4, `switchroot()`:

1. hardcoded `umounts[] = { "/dev", "/proc", "/sys", "/run" }`: for each, if it
   is a mount point in the old root and the corresponding path in the new root
   is a plain directory on the new root's filesystem, `mount(old, newroot+old,
   MS_MOVE)`; on failure `umount2(old, MNT_FORCE)` and continue. **Nothing else
   is moved**;
2. `chdir(newroot)`; `open("/")` keeps a descriptor to the **old** root;
3. `mount(newroot, "/", NULL, MS_MOVE, NULL)` — overmount the old root;
4. `chroot(".")`, `chdir("/")`;
5. `fork()`: the child checks `fstatfs(old-root-fd)` is ramfs/tmpfs (otherwise
   it warns `old root filesystem is not an initramfs` and skips) and calls
   `recursiveRemove()`, which deletes the old initramfs contents **without
   crossing mount points** (entries whose `st_dev` differs are skipped);
6. the **parent** (still PID 1) `access(init, X_OK)` and `execv(init)`.

Consequences used by the design:

* `/dev /proc /sys` must **not** be moved by the wrapper — `switch_root` does
  it; only their destination directories must exist (validated, §6.4 #6);
* `/run` need not exist as a mount; a directory is enough (systemd mounts its
  own tmpfs later);
* any mount **not** in that list (e.g. `/outer`) would be skipped by
  `recursiveRemove` and become **unreachable** after the switch — therefore the
  wrapper pre-moves it into `/newroot/mnt/debian-host` (§6.3 step 6) and treats
  failure as fatal;
* because the old rootfs can never be unmounted (it is `rootfs`), the initramfs
  memory is freed only by deleting its contents; the wrapper's own `/init.debian`
  is unlinked by the helper **after** the shell has `exec`ed `switch_root`, so
  no read of a deleted script can occur.

### 7.6 systemd PID 1 requirements at the moment of `exec`

By the time `execv("/sbin/init")` happens, the following must already be true
(all validated by §6.4):

* `/` is the mounted Debian ext4 (inner loop) with a writable root;
* `/dev` is a devtmpfs (moved by switch_root), containing `console`,
  `null`, `zero`, `loop-control` and the two loop devices;
* `/proc` and `/sys` are mounted (moved);
* `/sbin/init` exists, is executable and resolves to a systemd binary;
* glibc + `ld-linux-aarch64.so.1` are present, so the ELF can exec;
* `/etc/os-release` says Debian (sanity);
* the module tree for **the running kernel** and `/lib/firmware` are present
  (not needed for the first second, but required for Wi-Fi/BT/GPU later);
* the outer pmOS mount is reachable at `/mnt/debian-host` (so the live root's
  backing file is reachable and the mount can be inspected/fscked).

systemd then: mounts `/run`, `/tmp`, `/dev/shm`, `/dev/pts` as needed; starts
`systemd-udevd` (the initramfs never started one — no competing udev);
`systemd-remount-fs` sees `/` already rw; no fsck of `/` if fstab uses
`pass 0`.

### 7.7 `/lib/modules` and `/lib/firmware` reachability after switch_root

* The M2 kernel is never replaced; the Debian image must contain
  `/lib/modules/7.0.0-sm8150-panel` (the running release). rootfs-builder copies
  the verified 825-module tree (`build/m2-dp2p/modules-7.0.0-sm8150-panel.tar.zst`,
  device-verified) into the image; the wrapper's precondition #9 enforces it.
* `/lib/firmware` (87.4 MB on the device) must be reproduced in the image
  (the verified tree, not a guess); precondition #10 enforces non-empty.
* Recovery net: the outer pmOS tree — which contains the *exact* working module
  and firmware trees — is mounted at `/mnt/debian-host`; if the image's module
  tree is stale, the booted system can still bind-mount
  `/mnt/debian-host/lib/modules` / `firmware` read-only as a stop-gap
  (documented procedure, not automatic).
* Because `CONFIG_MODULES=y` and the 825 modules are `MODULE_COMPRESS_ZSTD`,
  `modprobe` works inside Debian only if the image also carries `kmod`; that is
  rootfs-builder's scope.

### 7.8 Initramfs → systemd handover

The handover is a single `execv`, PID 1 continues: systemd's PID is 1
(UPSTREAM: systemd refuses to run in system mode otherwise). Between switch_root
and the first systemd log line the only state is the mount tree described in
§7.5; `/init.debian` and the pmOS scripts are gone. **There is no way back to
the initramfs** — which is exactly the boundary of case B (§8).

### 7.9 Recovery per failure mode

| Failure | Where detected | Automatic outcome | Manual recovery |
|---|---|---|---|
| no marker / explicit fallback | wrapper | `exec /init` → proven pmOS | none needed |
| no pmOS container found | discovery | rollback → `/init` (pmOS) | boot log shows the diagnostic |
| outer mount/losetup failure | attach | rollback → `/init` | inspect `losetup -a` in pmOS |
| Debian image missing/corrupt | open inner | rollback → `/init` | re-stage image (§5) |
| strict validation failure (11) | validation | rollback → `/init` | fix image; never switch_root into it |
| outer-mount move failure | keep_outer_reachable | rollback → `/init` | inspect `/proc/mounts` |
| switch_root fails or "returns" after `exec` (CASE B) | after exec | **none**: PID 1 exits → kernel panic; `panic=30` reboots after 30 s → unchanged `boot_a` (M2 → pmOS) | power-cycle is safe; nothing needs restoring |
| rollback itself fails | hand_back | **no** `/init`; single shell + residual listing | operator inspects; power-cycle is safe |
| `/init` cannot be exec'd | hand_back | FATAL + stop (no retry) | power-cycle is safe |
| **Debian systemd hangs/fails after switch_root** | inside Debian | **none** (case B) | external: force power-off → reboot → M2/pmOS; see §8 |

---

## 8. Point of no return — CASE A vs CASE B

**CASE A — failure BEFORE a successful switch_root.** The initramfs is still
PID 1, the original `/init` is still present, and the wrapper has (in every
`debian`-mode failure path) rolled back all mounts/loop devices and verified
that state. Automatic fallback is possible and is taken: `exec /init` runs the
**byte-identical original** pmOS init. Paths that reach it: control/no marker,
explicit `debian.fallback`, discovery failure, outer losetup/mount failure,
inner losetup/mount failure, all 11 validation failures, outer-mount
preservation failure, and any later pre-switch failure.
If the *rollback itself* cannot be verified the wrapper deliberately does **not**
boot anything and presents a single diagnostic shell. In case A the device
either boots pmOS automatically or waits in the initramfs console; it never
writes to the device and never panic-loops.

**CASE B — failure AFTER switch_root has succeeded** (Debian systemd is PID 1).
The initramfs has been discarded, `/init.debian` no longer exists, and there is
**no automatic fallback of any kind**. A Debian-side failure means a hang, a
panic, or a dead console. The kernel cmdline of the candidate boot image carries
`panic=30` (OBSERVED, audited 2026-11-23:
`artifacts/debian-migration/gate1-preflight-20261123/bootimg-cmdline-audit-20261123.txt`),
so a **PID-1 death** — including a failing `switch_root` after the `exec`, whose
process is now PID 1 — makes the kernel panic and reboot automatically after
30 s. That reboot lands in the unchanged `boot_a` (M2) and boots pmOS. Note:
the `init=` kernel token is **not** a recovery mechanism here; the kernel runs
`rdinit=/init.debian` for the initramfs, and the frozen header cmdline does not
carry an `init=` token at all. For failures that do not panic
(systemd started but hangs, storage stall, display dead) the independent,
external recovery procedure is:

1. **force power-off** (hold the power button; on a visible console `poweroff -f`
   or the kernel's emergency SysRq may work);
2. **plain reboot** — ABL boots `boot_a`, which is still the M2 image
   (`f92c067e…`, flashed once and unchanged). pmOS boots normally. **Nothing on
   the device needs to be restored**, because the candidate image was only ever
   handed to `fastboot boot` (RAM) and never flashed;
3. if the bootloader/charger state is odd: `fastboot reboot`, or from the host
   `fastboot boot build/m2-dp2p/boot-m2-dp2p.img` (the proven temporary boot,
   writes nothing), then reach the phone over Wi-Fi SSH (`10.187.1.109`) or the
   USB gadget (`usb0`, 172.16.42.1/16);
4. optional clean-up/revert (exact files only, never recursive deletion):
   `rm -f /var/lib/debian/debian-root.img` then
   `rmdir /var/lib/debian/staging` and `rmdir /var/lib/debian` — the `rmdir`
   commands succeed only if those directories are empty, which verifies that no
   staging leftovers remain (see §5.5).

**Slot B is never a recovery target.** Rollback always means "reboot into the
unchanged slot-A M2 image", never a slot switch, never a slot-B boot, never an
A/B-metadata change (AGENTS.md; `docs/slot-b-preservation.md`).

---

## 9. Boot image build recipe (reproducible, offline)

Inputs (all hash-verified before use by `build_boot_image.py`):

| Input | SHA-256 |
|---|---|
| `build/m2-dp2p/boot-m2-dp2p.img` (reference geometry, proven) | `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95` |
| `build/m2-dp2p/Image-m2-dp2p.gz` (kernel payload) | `1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb` |
| DP-2p DTB, **extracted from the M2 image** (not regenerated) | `8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749` |
| proven pmOS ramdisk (content preserved) | `6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe` |
| `/init.debian` wrapper (frozen) | `9e946b2bb3f8276ea9dfa1008b504594b9e3ade37342350b861301461c02a5fe` |

Shape (OBSERVED from the real M2 image, reproduced exactly):
**Android boot header v0**, page 4096, `kernel_addr 0x00008000`,
`ramdisk_addr 0x01000000`, `tags_addr 0x00000100`, `os_version 0`, no `second`,
no AVB footer. The board DTB is **appended to the kernel payload**
(`Image.gz` + 100 618-byte FDT), exactly like the proven image — the M2 image's
kernel section is `17 118 195 B = 17 017 577 + 100 618`.

Command:

```powershell
python tools/debian-migration/storage/build_boot_image.py --all
```

It performs and asserts:
1. hashes of every input;
2. split of the M2 image, DTB extraction, byte identity of kernel/DTB/ramdisk;
3. `zstd -d` of the proven ramdisk → cpio (24 124 648 B, sha `8bec44bf…`);
4. **cpio byte surgery**: the original archive prefix is copied verbatim and
   exactly one new `newc` entry `/init.debian` (mode **`0100755`**, S_IFREG) is
   inserted before the trailer; every one of the **334** original members is
   re-parsed and compared byte-for-byte;
5. `zstd -19` recompression → 8 681 082 B;
6. assembly with the proven cmdline + `rdinit=/init.debian debian.boot=1
   debian.marker=storage-plan-v1 debian.image=/var/lib/debian/debian-root.img
   panic=30` (313 bytes, < 512; the proven pmOS tokens stay verbatim; **no**
   `root=`/`init=` tokens);
7. self-verification of the written image (header, round-trips, legacy SHA-1
   `id`, no trailing bytes, no AVB footer, size < boot_a 100 663 296 B).

Result: **25 808 896 B**, sha256
**`9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a`**,
7 485 440 B smaller than the `boot_a` partition (it is never flashed there
anyway; the constraint is a safety property of the recipe).

Independently checkable with the existing repository tools:
`python tools/m2/verify_boot_image.py build/debian-rootfs/boot-debian-test.img`
(expects v0/page 4096/no second; its `ramdisk == Stage A` check is *supposed*
to fail because the ramdisk is our rebuilt one — every other check must pass),
and `bootimg_v2.py info` for the section hashes. Note that
`tools/check_bootimg_id.py` does not fit v0 images (it computes v2 offsets),
which is why the legacy `id` is verified inside `bootimg_v2.py` with the
documented `SHA1(kernel||LE32|ramdisk||LE32|second||LE32)` construction.

---

## 10. Proof that the proven ramdisk is preserved

* The proven ramdisk decompresses to a `newc` cpio of **24 124 648 B**
  (sha256 `8bec44bfe85db2f7abd88e987b433f7cbc6726b4561b1af4d65256252dfb4f25`),
  **335 entries**: 49 directories, 46 symlinks, 239 regular files, 1 trailer.
* The rebuilt cpio has **336 entries** and the **same 334 members** (all
  `entry_sha256` — mode, uid/gid, mtime, name, data — identical), plus
  `/init.debian` mode `0100755`.
* Original top-level scripts (unchanged): `/init` `308803a8…`,
  `/init_2nd.sh` `5b7b1d09…`, `/init_functions.sh` `53693107…`,
  `/init_functions_2nd.sh` `3dbc5d52…`.
* Cpio-mode audit (required because a mode without `S_IF*` bits is silently
  dropped by the kernel unpacker): the first candidate build had
  `/init.debian` at mode `0000755` and was **rejected** by this audit — this is
  the malformed 18:05 artifact the validator caught. The fixed build has
  `0100755`, and both archives report `modes_ok = true` with types
  `{directory: 49, symlink: 46, regular: 239/240}`.

---

## 11. Test matrix (offline, container only — **not** a hardware validation)

> **HOST-SAFETY REWRITE (owner directive 2026-11-22).** The Docker Desktop
> Linux kernel is shared by every container, including `gm1901-rootfs-build`.
> The first version of this harness performed global loop cleanup
> (`for d in /dev/loop*; do losetup -d "$d"; done`), which can detach another
> container's devices and corrupt a build. That code is quarantined
> (`*.unsafe-original`, never executable) and the harness was rewritten around
> `lib-ownership.sh`:
> * only loop devices and mounts **recorded by the run** are detached/unmounted —
>   never by scanning `/dev/loop*`, never `losetup -D`, never `umount -a`;
> * cleanup runs from `EXIT`/`INT`/`TERM` traps;
> * `/proc/mounts` and `losetup -a` are snapshotted before/after **every** case
>   and foreign resources must be byte-identical, else the case FAILS;
> * `losetup -f --show` handing out a device that already existed before the run
>   is treated as a **race**: the case aborts and the device is not touched;
> * **SAFE-1** self-test creates a foreign loop device outside the harness, runs
>   a full case and proves the foreign device survives untouched;
> * a hard exclusivity gate (`GM1901_EXCLUSIVE_OK=1`) prevents privileged
>   loop/mount runs while the rootfs build is active.
>
> **Ownership logic is unit-tested without kernel resources**:
> `test-ownership-lib.sh` stubs `losetup`/`mount`/`umount`/`mountpoint` and
> proves 23/23 checks: allocation recording; **race abort without detaching**
> a pre-existing device; foreign-resource assertions (including the negative
> case where a foreign loop disappears — it must FAIL); attribution rules
> (a) scratch path, (b) our own device, (c) the wrapper's `/outer/` prefix, and
> a foreign loop that must be reported but **not** reaped; cleanup detaching
> only owned devices while a foreign loop and mount survive; and EXIT-trap
> cleanup. This test found and fixed two real defects: diagnostics on stdout
> corrupted `$(alloc_loop)` results, and `is_owned_loop`/`is_owned_mount`
> clobbered the caller's dynamically-scoped variables.
>
> **Status: the ownership-safe matrix and SAFE-1 have NOT been run yet** — the
> `gm1901-rootfs-build` container was active throughout the rewrite, and the
> owner directive forbids privileged loop/mount tests while it runs. The
> results in §11.1 were produced by the earlier harness and are retained as
> historical evidence only; they are **not** a Gate-0 closure argument. The
> final run must be reported per-case (PASS/FAIL/BROKEN-INFRA) with the actual
> `/proc/mounts` + `losetup -a` evidence and a zero-leak final state.

`tools/debian-migration/storage/test-wrapper.sh` runs the **shipped** ramdisk
tree (real aarch64 musl binaries: busybox, util-linux 2.42.4 losetup/blkid/
switch_root) as PID 1 in a privileged arm64 container, with a fake 48 MB
"userdata" GPT whose partition UUIDs are fed through the cmdline exactly as on
the device. Injections replace `mount`/`umount`/`losetup`/`switch_root` in the
case's ramdisk tree only. Every assertion checks the **actual** `/proc/mounts`
and `losetup -a` state.

> **Environment caveat** (documented honestly): Docker's `/dev` is a tmpfs, so
> partition device nodes created after container start do not appear
> automatically; the harness creates them from sysfs (`make_part_nodes`) and
> mounts a real `devtmpfs` in the chroot so the wrapper sees a device layer like
> the phone's. The kernel is `7.0.12-linuxkit`, not the phone's
> `7.0.0-sm8150-panel`. Loop devices are shared across containers in the Docker
> VM kernel, so the harness sweeps them before/after each run.
> **Nothing here proves hardware behaviour** — the phone-side gate is separate.

### 11.0 Gate-0 correction (2026-11-23) — CASE A/B boundary, B13/B14, RB-2

**The Gate-0 report is accepted as strong offline evidence with the corrections
below. The frozen artifacts were not rebuilt or modified; all original logs and
results are preserved unchanged.** Full detail and the firmware reconciliation
are in [`gate0-documentation-corrections-20261123.md`](gate0-documentation-corrections-20261123.md).

The frozen wrapper has exactly two failure domains:

* **CASE A — failure before a successful `switch_root`.** The initramfs is still
  PID 1. The wrapper reverses every mount/loop step in the mandatory order
  (§6.6), **verifies** the result from `/proc/mounts` + `losetup -a`, prints
  `rollback VERIFIED`, and only then `exec`s the byte-identical original
  `/init` (proven pmOS path). If cleanup cannot be verified it refuses to hand
  over and yields one diagnostic shell. This is **automatic rollback**.
* **CASE B — after `switch_root` has succeeded.** `go_switch_root()` ends with
  `exec "$SWITCH_ROOT" "$NEWROOT" /sbin/init` (line 672). The wrapper process is
  replaced, the initramfs is discarded and `/init.debian` is gone: this is an
  **irreversible PID 1 handoff**. There is **no automatic rollback and no
  automatic `/init` fallback**. Recovery is **external**: force power-off →
  plain reboot → the unchanged `boot_a` (M2) boots pmOS (optional `fastboot
  boot build/m2-dp2p/boot-m2-dp2p.img`, RAM-only). Slot B is never a recovery
  target.

Consequences for this matrix:

* **B13** is the CASE B post-`exec` boundary: an injected `switch_root` failure
  ends PID 1 with **no rollback, no `/init` hand-over and no FATAL line**. The
  final Gate-0 matrix proves exactly that in LAB-13
  (`artifacts/debian-migration/storage/wsl-evidence/lab13.log`). The old
  expectation ("rollback VERIFIED; `/init` executed") is impossible by
  construction; the historical harness recorded those assertions as FAIL and
  those logs are preserved as evidence of a **test-specification defect**.
* **B14** (fallback target non-executable) is proven by LAB-14: exactly one
  hand-over attempt, no retry loop, **no `/init` executed**; the shell exits at
  the failed `exec` (`/init: Permission denied`) before the wrapper's `FATAL`
  line can run. Recorded REVIEW, not PASS.
* **RB-2** (reverse `mount --move` failure) is **DESIGN-UNREACHABLE** and is
  never counted as PASS: after a successful move the only next step is `exec`,
  so the post-move reverse-move branch is defensive dead code
  (`matrix-table.txt` records it `NOT RUN`).

The final Gate-0 runtime matrix is LAB-1…LAB-15 + RB-1, RB-3…RB-8 + SAFE-1/3
(149 PASS / 0 FAIL / 0 INFRA). B13/B14 rows below are **kept for traceability
with corrected expectations** and map to LAB-13/LAB-14; they are not separately
claimed as PASS.

| Case | Scenario | Assertion (actual state) |
|---|---|---|
| B1 | no marker (control) | original `/init` executed; `/proc` restored (not mounted); loop count unchanged; Debian chain not started; no mounts/loops left |
| B2 | `debian.fallback` | original `/init`; Debian not booted |
| B3 | image absent | "Debian image not found"; **rollback VERIFIED**; `/init` executed; no leftovers |
| B4 | image not ext4 | mount failure; rollback VERIFIED; `/init` executed |
| B5 | outer has no pmOS GPT | "does not carry the expected pmOS GPT"; `/init` executed |
| B6 | outer mount failure (injected) | injection hit; `/init` executed |
| B7 | inner losetup failure (injected) | injection hit; `/init` executed |
| B8 | `/sbin/init` missing | diagnosed; `/init` executed |
| B9 | `/sbin/init` not executable | diagnosed; `/init` executed |
| B10 | `os-release` not Debian | diagnosed; `/init` executed |
| B11 | module tree missing | diagnosed; `/init` executed |
| B12 | outer `mount --move` fails | diagnosed as fatal; `switch_root` never attempted; `/init` executed |
| B13 | `switch_root` fails (injected) — **CASE B boundary, corrected 2026-11-23** | `exec` replaces PID 1: the injected failure **ends the wrapper with no rollback, no `/init` hand-over and no FATAL line**; recovery is a reboot to the unchanged `boot_a`. Proved by LAB-13, not by the old rollback expectation |
| B14 | fallback target non-executable — **corrected 2026-11-23** | exactly one hand-over attempt; **no `/init` executed**; the shell exits at the failed `exec` (`/init: Permission denied`) before the wrapper's `FATAL` line can run; no retry loop (REVIEW). Proved by LAB-14 |
| RB-1 | outer move "succeeds" but post-move check fails | "is not a mount point after mount --move"; reverse move verified; rollback VERIFIED; `/init` only after verified cleanup |
| RB-2 | reverse `mount --move` fails — **DESIGN-UNREACHABLE** | the intended assertions ("could not reverse the outer mount move"; residual printed) are **unreachable by construction**: `go_switch_root()` ends in `exec`, so no path returns after a successful move. Never PASS; final matrix records `NOT RUN` (see §11.3) |
| RB-3 | Debian-root `umount` fails (EBUSY stand-in) | `newroot-still-mounted` residual; refuses `/init` |
| RB-4 | inner loop detach fails | `inner-loop-attached` residual; refuses `/init` |
| RB-5 | outer mount `umount` fails | `outer-still-mounted` residual; refuses `/init` |
| RB-6 | outer loop detach fails | `outer-loop-attached` residual; refuses `/init` |
| RB-7 | complete cleanup succeeds | rollback VERIFIED; `/init` executed; no leftovers |
| RB-8 | ordering proof | "rollback VERIFIED" line precedes the `/init` hand-over line |
| H1 | marker + valid image (**happy path**) | outer moved+verified; Debian `/sbin/init` runs; `/` mounted; outer reachable at `/mnt/debian-host`; backing file reachable; `/dev` moved; **nested rw write succeeds**; proof file persists in the image |
| H2 | `debian.ro` | both mounts `(ro)`, both loops read-only (asserted), image sha256 **and** mtime unchanged, no switch_root |
| H3 | `debian.diag` | rw mounts, no switch_root, distinct name |
| H4 | read-only outer ⇒ read-only inner | inner loop `ro=1`; write through it **fails** (design proof) |

### 11.1 Historical results (pre-host-safety harness) on the frozen wrapper (`9e946b2b…`)

**Isolated happy-path proof** (`tools/debian-migration/storage/proof-happy-path.sh`,
log `artifacts/debian-migration/storage/proof-happy-path.log`) — a single
container run of the shipped ramdisk tree with a tmpfs root, a real 48 MB GPT
"userdata" device and a nested 16 MiB Debian image:

| Assertion | Result |
|---|---|
| outer pmOS root moved to `/mnt/debian-host` **and verified reachable** | PASS |
| `switch_root` executed; fake Debian `/sbin/init` runs | PASS (`pid=1`) |
| `/` is the Debian root (inner loop, rw) | PASS (`ROOT-MOUNTED=yes`) |
| outer pmOS fs reachable at `/mnt/debian-host` | PASS (`OUTER-MOUNTED=yes`) |
| nested-loop backing file reachable from inside the new root | PASS |
| `/dev` moved by `switch_root` (`/dev/console`, `/dev/loop-control`) | PASS |
| write to the nested root succeeds (rw through both loops) | PASS |
| proof file persisted in the image (independent re-mount read-back) | PASS (`WRITE-TEST`) |
| all 11 strict preconditions | PASS (each logged `OK`) |

**Failure-injection matrix** (`run-harness.sh` → `harness-final3.log`):
`101` assertions passed, `40` failed. The failures split into two classes and
**none of them is a wrapper defect**:

1. harness container artefact — once a case reaches (or nearly reaches)
   `switch_root`, its outer loop is backed by a device node of a *dead container
   mount namespace* and cannot be detached; Docker's shared loop pool then
   refuses to supply a clean "userdata" device for the following cases, which
   cascades into `cannot reset the fake userdata loop` / `cannot mount outer`.
   Affected: `B4, B7, B8, RB-2…RB-8, H1`.
   `H1` is covered instead by the isolated run above, `RB-1` (rollback
   verification) passed fully inside the matrix, and the rollback refusal paths
   are additionally covered by static verification (WRAP-10) and the lead's
   independent review.
   **Correction (2026-11-23):** `B13` and `B14` are **not** container artefacts.
   Their historical assertions expected behaviour that the wrapper's `exec`
   hand-over makes impossible (CASE B, §11.0): B13 expected "rollback VERIFIED
   + `/init` executed" after a failed `switch_root`, and B14 expected the
   wrapper's FATAL line after a failed fallback `exec`. Both FAIL rows in
   `harness-final3.log` are a **test-specification defect**, preserved unchanged
   as evidence; the implemented behaviour is proven by LAB-13/LAB-14. The
   remaining rows above keep the container-artefact attribution, which is why the
   matrix was superseded by the isolated WSL2 run (§11.3).
2. container `/dev` is a tmpfs, so kernel-created partition nodes do not appear
   automatically; the harness compensates with `mknod`, but the RO-mode cases
   (`H2`, `H3`, `H4`) intentionally leave their loops attached (there is no
   rollback in a diagnostic mode), which is only a cleanup nuisance in a
   container and is documented as such.

What the matrix **did** prove with actual `/proc/mounts` + `losetup -a` state:
`B1` (control: original `/init` executed, `/proc` restored, no mounts/loops),
`B2` (explicit fallback), `B3` (image absent → "Debian image not found" →
**rollback VERIFIED** → `/init`), `B5` (no pmOS GPT), `B6` (outer mount
failure), `B9` (init not executable), `B10` (non-Debian os-release), `B11`
(module tree missing), `B12` (outer `mount --move` fatal, `switch_root` never
attempted), `RB-1` (lying post-move check caught; reverse move verified;
rollback VERIFIED; `/init` only after verified cleanup), `H2` (outer and inner
both `(ro)`, no rw mount, no switch_root, image sha256+mtime unchanged),
`H3` (rw diagnostic mode, no switch_root), `H4` (read-only outer forces
read-only inner loop; write refused). Evidence: `harness-final3.log`,
`harness-logs/`, `harness-final3.err`.

**Independent verification**: the same wrapper was verified separately by the
validator (WRAP-1 … WRAP-10 all PASS, static analysis of the shipped file), and
the owner reviewed `rollback()`/`hand_back()` by hand against the eight-step
ordering. These are static/review proofs; the harness supplies the dynamic
proofs listed above.

---

## 11.2 Loop-device lifecycle on the test host (measured) and smoke-gate status

Privileged lab runs execute on the Docker Desktop LinuxKit kernel
(`7.0.12-linuxkit`, `max_loop=8`, `max_part=0`; loop-control creates devices on
demand beyond the initial eight). Measured lifecycle facts that govern the
harness (full transcript: `artifacts/debian-migration/storage/loop-lifecycle-evidence.txt`):

* `losetup -d` can return **rc=0 and leave the device attached**. This happens
  for devices with `LO_FLAGS_AUTOCLEAR` **and** an active partition scan
  (`partscan=1`) whose last user lived in a mount namespace that no longer
  exists: the kernel defers the clear and the device becomes an unremovable
  zombie that permanently consumes the loop pool. Verified by reading
  `/sys/block/<dev>/loop/backing_file` after the detach.
* A device attached explicitly (`losetup -P "$dev" file`, autoclear=0) detaches
  reliably; a device attached through `losetup -f file` carries autoclear=1 and
  may zombie after its namespace dies.
* A clean pool **does** reuse devices (`losetup -f` returned the same device 12
  times in a row after each verified detach), so the correct design is a bounded
  pool: **one long-lived outer device + one inner device, reused by name**, never
  one allocation per case.
* Detach order is always **inner loop before outer**. Every detach must be
  verified (`/sys/block/<dev>/loop/backing_file` empty **and** `losetup -a` no
  longer lists it) and retried after `sync`; an unverified detach is INFRA
  BLOCKED, never PASS.

**Smoke gate A/B/C (owner-mandated) — actual results on this host:**

| Stage | Result | Evidence |
|---|---|---|
| A CONTROL (no marker) | **PASS** | wrapper log: `ORIGINAL-INIT-REACHED`, `PROC-WAS-LEFT-MOUNTED=no`, Debian chain not started, no test-subject loop created, foreign loop/mount snapshots unchanged, exit 0 |
| B BOOT (nested loop + real `switch_root`) | **PASS for every boot marker**; resource bookkeeping could not be completed | `outer pmOS root moved to /mnt/debian-host and verified reachable`, `FAKE-DEBIAN-INIT-REACHED pid=1`, `ROOT-MOUNTED=yes`, `OUTER-MOUNTED=yes`, `OUTER-BACKING-FILE-REACHABLE=yes`, `DEV-CONSOLE-PRESENT=yes`, `INNER-WRITE-OK=yes`, `FAKE-DEBIAN-INIT-DONE`; proof file read back from the image. The post-stage foreign diff and the inner-pool reuse were disturbed by the zombie devices described above and are marked HARNESS/INFRA, not PASS |
| C INJECT (rollback + fallback after a strict pre-switch failure) | **PASS** (re-designed honestly) | injected pre-switch_root validation failure (empty `/lib/firmware`): `pre-switch_root validation failed` -> `rollback VERIFIED: no mount and no loop device from this run remains` -> `rollback verified; handing over to the original /init` -> `ORIGINAL-INIT-REACHED`, `/proc` restored, `switch_root` never attempted, no residual loop |
| C DESIGN NOTE | **unreachable-by-design branch** | the frozen wrapper's `go_switch_root()` ends with `exec "$SWITCH_ROOT"`. After a SUCCESSFUL outer move the only next step is that exec: a failing switch_root replaces PID 1 (no rollback runs) and busybox ash exits on a failed exec, so the post-move "reverse `mount --move` fails -> refuse `/init` -> bounded shell" branch cannot be triggered dynamically. The post-move rollback code is defensive/dead by construction. If PID 1 exits after the `exec`, the kernel panics; the candidate cmdline carries **`panic=30`** (OBSERVED, audited 2026-11-23), so the device reboots after 30 s into the unchanged `boot_a` (M2 → pmOS). The `init=` token is **not** a recovery mechanism for the initramfs stage (and the frozen header cmdline carries none) |

**Final smoke gate result: 50 PASS / 0 FAIL / 0 INFRA BLOCKED - A, B and C all pass**
(evidence: `artifacts/debian-migration/storage/smoke-gate-PASS.log`). Each stage
also asserted the frozen artifacts before and after, the owned registry empty at
the end, and foreign loop/mount sets byte-identical.

### 11.3 Gate-0 matrix on the isolated disposable WSL2 guest — **149 PASS / 0 FAIL**

The Docker loop-pool blocker was resolved by the owner's decision to run the
matrix in an isolated, disposable WSL2 Debian 13 guest (`wsl -d Debian`,
kernel `6.6.87.2-microsoft-standard-WSL2`, root on ext4 `/dev/sdd` with ~955 GB
free, resettable with `wsl --terminate Debian`; Docker Desktop, its VM and the
unrelated `cortex` container were not touched).

Isolation-readiness evidence (3 consecutive repetitions): loop attach/detach
with verified backing-file identity, bounded pool initialisation, namespace
teardown (`unshare -pfm` gives PID 1, proc mounts, reaps cleanly), zero leaked
mounts, zero loop leftovers between runs.

**Bounded pool** (owner directive): one long-lived outer loop for the whole run
plus one inner device reused by name; explicit attach; every detach verified via
`/sys/block/<dev>/loop/backing_file` becoming empty (with retries); inner
detach before outer; live ownership registry; PRE/POST `/proc/mounts` and
`losetup -a` snapshots per case with a foreign-resource diff; a case that cannot
get its resources is INFRA BLOCKED, never PASS.

The guest cannot execute the shipped aarch64 ramdisk (no binfmt entry), so the
**frozen wrapper script was executed unmodified** with a matching x86_64
busybox + util-linux userland; the shipped aarch64 binaries were exercised
separately by the Docker smoke (real `switch_root` to PID 1). This is a tooling
substitution, stated explicitly, not a weakening of the assertions.

| Case | Assertions | Verdict |
|---|---|---|
| LAB-1 control (no marker) | 6 | PASS |
| LAB-2 `debian.fallback` | 5 | PASS |
| LAB-3 image absent | 6 | PASS |
| LAB-4 image not a filesystem | 6 | PASS |
| LAB-5 outer without pmOS GPT | 5 | PASS |
| LAB-6 outer mount failure (injected) | 7 | PASS |
| LAB-7 inner losetup failure (injected) | 5 | PASS |
| LAB-8 `/sbin/init` missing | 5 | PASS |
| LAB-9 `/sbin/init` not executable | 5 | PASS |
| LAB-10 os-release not Debian | 5 | PASS |
| LAB-11 module tree missing | 5 | PASS |
| LAB-12 outer `mount --move` fails (injected) | 7 | PASS |
| LAB-13 switch_root fails (injected) — post-exec boundary | 6 | PASS |
| LAB-14 fallback target non-executable | 5 | PASS |
| LAB-15 successful nested-loop switch_root -> PID 1 | 8 | PASS |
| RB-1 lying post-move success caught | 7 | PASS |
| RB-2 reverse `mount --move` failure | - | **DESIGN-UNREACHABLE** (see below) |
| RB-3 rollback: `/newroot` umount fails | 9 | PASS |
| RB-4 rollback: inner loop detach fails | 8 | PASS |
| RB-5 rollback: outer umount fails | 8 | PASS |
| RB-6 rollback: outer loop detach fails | 8 | PASS |
| RB-7 complete verified rollback | 6 | PASS |
| RB-8 ordering + bounded recovery | 3 | PASS |
| SAFE-1 foreign loop survives a full case | 5 | PASS |
| SAFE-3 zero owned leaks / clean loop state | 4 | PASS |

Total: **149 PASS, 0 WRAPPER FAIL, 0 HARNESS FAIL, 0 INFRA BLOCKED**, final
loop state `losetup -a` empty, no lab mounts left, frozen artifacts re-hashed
before and after identical (`9062023e…`, `9e946b2b…`, `c84556b9…`,
`dcaa9f49…`). Evidence: `artifacts/debian-migration/storage/wsl-evidence/`
(`matrix-table.txt`, `results.txt`, per-case logs and pre/post snapshots,
`injection-runs.txt`, `guest-config.txt`, `artifact-sha-before/after.txt`,
`final-resource-state.txt`).

Every injection was proven to fire: the stub marker was captured from inside the
run root (the wrapper frequently redirects a failing command's stderr to
`/dev/null`, so stderr alone would not prove interception), and the case asserts
the wrapper's own branch message, the residual state and the absence of an
unintended fallback.

**Design properties recorded (never counted as PASS):**

* **RB-2 unreachable by construction.** The frozen wrapper's `go_switch_root()`
  ends with `exec "$SWITCH_ROOT"`. After a successful outer move the only next
  step is that exec; a failing switch_root replaces PID 1 (LAB-13 proves no
  rollback runs) and a failed `exec` terminates the shell (LAB-14 proves the
  FATAL-after-exec line is unreachable). No code path can observe a reverse
  `mount --move` failure, so the post-move rollback branch is defensive dead
  code. If PID 1 exits after the `exec` (e.g. a failing switch_root), the kernel
  panics and the candidate cmdline's **`panic=30`** reboots after 30 s into the
  unchanged `boot_a` (M2). The `init=` token is not a recovery mechanism; the
  frozen header cmdline has no `init=` token.
* **LAB-13 / post-switch_root boundary.** Once the move succeeded and the exec
  runs, there is no automatic fallback; this is the CASE B boundary in §8.

Consequence for Gate 0: the runtime matrix requirement is satisfied for the
frozen wrapper on an isolated guest, with the RB-2 limitation stated explicitly.

## 12. Rollback proof: `fastboot boot` writes nothing

* `fastboot boot <image>` loads kernel + ramdisk into RAM through the
  bootloader and starts them **without writing any partition**
  (UPSTREAM fastboot protocol; OBSERVED on this unit for DP-2p:
  `boot-dp2p-btf.img`, 2026-11-22 11:07, facts §3).
* The candidate image is therefore **never on the device's storage**: it lives
  in `build/debian-rootfs/` on the host and is handed over per boot attempt.
  There is nothing to "unflash": a power cycle returns to the M2 image on
  `boot_a`, which was not modified.
* The **only** device-side artifact of the whole plan is the staged Debian
  image file (§5, GATE 1), and it is inert unless the candidate image is booted:
  pmOS never opens it; the M2 kernel never sees it; it is a plain file.
* Deleting it (`rm`) restores the device to its exact pre-GATE-1 state (minus
  the freed blocks' previous content, which was free space anyway).
* The candidate image carries **no AVB footer** and is not signed — it is a
  temporary-boot image, not a flashed one. `androidboot.verifiedbootstate=orange`
  (OBSERVED) is the unlocked state in which the proven temporary boot already
  works; do not claim anything about it beyond that.

### Safety gates (binding)

| Gate | Content | State |
|---|---|---|
| **GATE 0** | offline artifacts: plan document, wrapper, boot image, evidence, `fastboot boot` hashes | this document + §0 artifacts |
| **GATE 1** | device write: create `/var/lib/debian/` and stage the image (§5.6) | **NOT PERFORMED — requires separate owner authorization** |
| **GATE 2** | one `fastboot boot` of the candidate image, with the Debian image staged and hash-verified; battery ≥ 60 %; recovery = plain reboot | not authorized yet |
| **GATE 3** | first real Debian boot hardening (systemd services, network, display) | out of scope here |

Hard boundaries preserved by this plan: no `boot_a`/`boot_b`/`dtbo`/`vbmeta`
write, no `set_active`, no A/B metadata change, no Android GPT or nested pmOS
GPT change, no `persist`/`fsg`/`modemst*` access, `/etc/deviceinfo` untouched,
slot B never used, no credentials in any artifact.

---

## 13. Open items / UNTESTED

1. **Real UFS discovery scan** (`/sys/class/block` walk + UUID match) is only
   exercised offline through the forced `debian.outer=` path; the scan loop is
   reviewed but not executed against real UFS partitions (UNTESTED).
2. **`fastboot boot` of this exact image** — the structure matches the proven
   DP-2p image and the kernel/DTB are byte-identical to M2, but this image has
   never been booted on hardware (UNTESTED; GATE 2).
3. **systemd inside the real Debian image** — the harness stands in a fake
   `/sbin/init`; the 11 preconditions are enforced, but a real systemd boot is
   rootfs-builder's + GATE 2's evidence.
4. **Nested-loop I/O behaviour under memory pressure** (reclaim recursion
   through two loop layers) is a known kernel-level risk of stacked loops
   (UPSTREAM); mitigation in the plan: **no swap file on the nested fs**, use
   the phone's zram swap from the Debian side, and keep the outer fs rw with
   free space. Not measured on this kernel (UNTESTED).
5. **Recovery shell on hardware** needs a keyboard on the framebuffer console
   (USB-C dock HID) — UNTESTED; when no keyboard exists the recovery of last
   resort is a power cycle, which is safe (§8).
6. **`fallocate -d` punch-hole support** on this ext4/pmOS userland is present
   (`/usr/sbin/fallocate`, util-linux) but the exact behaviour on the nested
   image file is UNTESTED (it only affects space accounting, not correctness).
7. The outer pmOS ext4 will be left with an unreplayed journal after each
   Debian session (§7.1); this is accepted and documented, not hidden.

---

## Appendix A — evidence index (`artifacts/debian-migration/storage/`)

| File | Content |
|---|---|
| `bootimg-extract/header.json`, `kernel`, `dtb`, `ramdisk` | exact sections of the M2 image (v0 split) |
| `ramdisk.cpio`, `ramdisk-cpio-inspect.json` | decompressed proven cpio + per-member modes/hashes |
| `ramdisk-inspect.json` | binary identity (`util-linux 2.42.4` switch_root/losetup/blkid, musl) |
| `cpio-mode-audit.txt` | S_IF* audit of the rebuilt cpio (fixes the 18:05 defect) |
| `initramfs-debian.cpio.zst`, `initramfs-debian.cpio` | the ramdisk that goes into the image |
| `boot-debian-test.build.json` | build report: every input hash, section hashes, cmdline, cpio audit |
| `device-storage-facts-20261122.txt` | read-only device transcript (df/blkid/losetup/fstab/cmdline/loop params) |
| `lib-ownership.sh`, `QUARANTINE-README.txt` | host-safety ownership library; quarantine note for the pre-rewrite scripts |
| `wsl-setup.sh`, `wsl-lab.sh`, `make-lab-gpt.py` | disposable-guest setup and Gate-0 lab harness (bounded pool, injections, smoke + matrix) |
| `wsl-evidence/` | WSL2 guest Gate-0 evidence: `matrix-table.txt`, `results.txt`, per-case wrapper logs + PRE/POST loop/mount snapshots, injection markers, guest config, artifact SHA-256 before/after, final resource state |
| `harness-final3.log`, `harness-final3.err`, `harness-logs/` | historical matrix output (produced by the pre-rewrite harness; superseded pending the ownership-safe run) |
| `proof-happy-path.log` | isolated full-chain proof: switch_root → Debian init as PID 1, nested rw, outer reachable |
| `manifest-20261122.txt` | frozen-artifact manifest, GATE status, re-verification commands |
| `capability-probe.sh`, `loop-partscan-probe.sh`, `container-partnode-probe.sh` | environment capability evidence |

Device transcripts in this document were produced with the read-only SSH
command from facts §9; no device state was modified.
