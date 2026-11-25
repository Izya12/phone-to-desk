# Staged reversible test plan — OnePlus 7 GM1901 native Debian 13

Status: **offline planning document** (written 2026-11-22, no device action taken
while writing it). Companion deliverables:
[`_established-facts.md`](_established-facts.md),
[`kernel-systemd-audit.md`](kernel-systemd-audit.md),
[`rootfs-storage-plan.md`](rootfs-storage-plan.md),
[`qualcomm-services.md`](qualcomm-services.md),
[`desktop-anydesk.md`](desktop-anydesk.md) and the GATE 0 harness
[`tools/debian-migration/validation/`](../../tools/debian-migration/validation/README.md).

Evidence labels used in this plan: **OBSERVED** (this unit / this build),
**UPSTREAM** (source + board), **INFERRED** (basis stated), **UNTESTED**,
**FAILED** (attempted and did not pass).

> **No Debian boot is claimed until it is observed on the device.** GATE 0 only
> proves offline artifacts; the first real evidence is GATE 2. The postmarketOS
> installation (`boot_a` + the pmOS rootfs inside `sda19`) must remain
> recoverable at every step, and every recovery path below ends by returning to
> it. Slot B is never used, never touched, never a rollback target.

---

## 0. Mission, non-goals and hard boundaries

Mission: run **native Debian 13 arm64 with systemd as PID 1** on this OnePlus 7
GM1901 (`guacamoleb`), on the proven M2 kernel (`7.0.0-sm8150-panel`, unchanged),
with the verified 825-module tree, the verified device firmware, working
storage + USB/Wi-Fi SSH recovery, then hardware services, desktop, and finally
AnyDesk. Reversibility comes from never writing `boot_a` and never touching
partitions: the only device change is one inert image file inside the existing
pmOS root filesystem.

Non-goals / never in this plan:

* no `fastboot flash` of anything (no `boot_a`, no `_b`, no partition);
* no `set_active`, no slot switch, no A/B metadata edit;
* no `erase`, `format`, repartition or userdata-layout change;
* no write to `persist`, `fsg`, `modemst*` or any other shared/NV partition;
* no installation of a Debian kernel, `flash-kernel`, boot-deploy
  regeneration, or any hook that writes boot partitions;
* no claim about Android slot-B bootability (it was never verified; Android
  against the shared `/data` would be unsafe);
* no credentials, SSH keys or personal logs inside any document or artifact.

Owner policy that overrides convenience: every hardware interaction below is
**separately authorized**, one gate at a time, in an interactive terminal after
the owner has seen the exact command, its target, slot, hashes, fresh battery
reading and the recovery path. Approval for one gate never extends to the next.

---

## 1. Proven baseline this plan relies on (condensed; details in facts file)

| Item | Value | Label |
|---|---|---|
| Device | OnePlus 7 GM1901 `guacamoleb`, serial `37d5a1f7`, SM8150 | OBSERVED |
| Active slot | `a`; slot B protected | OBSERVED |
| `boot_a` | M2 image `build/m2-dp2p/boot-m2-dp2p.img`, SHA-256 `f92c067e…4b95`, 27 590 656 B; partition 100 663 296 B | OBSERVED |
| Kernel | `7.0.0-sm8150-panel`, #5 SMP PREEMPT, aarch64 | OBSERVED |
| pmOS root | nested GPT inside `sda19`=`userdata`; `loop0p2` ext4 mounted `/`, 207 GB free; `loop0p1` ext2 `/boot` | OBSERVED |
| M2 modules | 825 × `.ko.zst`, `/lib/modules/7.0.0-sm8150-panel`, 17.9 MB, vermagic `7.0.0-sm8150-panel SMP preempt mod_unload aarch64` | OBSERVED |
| DP-2p DTB | `8d194490…7749`, 100 618 B (HDMI 2560×1080 + XFCE validated on DP-2p boot) | OBSERVED |
| pmOS initramfs | mkinitfs zstd-newc, 10 464 295 B, SHA-256 `6559c500…7efe` | OBSERVED |
| Firmware | `/lib/firmware` 83 files, 91 273 817 B (87.4 MiB); full path+sha256 manifest captured read-only | OBSERVED |
| Battery/thermal node | `/sys/class/power_supply/qcom-battery/{capacity,voltage_now,temp,status}` (`temp` in 0.1 °C) | OBSERVED |
| Temporary boot | `fastboot boot` of DP-2p image already proven on this unit (no partition write) | OBSERVED |

The GATE 0 harness re-verifies these hashes from the workspace artifacts; it does
not trust this table.

---

## 2. Acceptance model — four independently pass/fail stages (owner §6)

Each stage has its own entry criteria, evidence and stop decision. **A stage is
only accepted on hardware evidence**; documents, builds and simulations never
close a stage. Nothing from a later stage may be required to boot or accept the
earlier one.

> **STAGE 1 is deliberately minimal-only.** The first Debian boot has **no Xorg,
> no XFCE, no AnyDesk, no desktop session** — the default target may even stay
> `multi-user.target` until S3 is authorized. A missing graphical session is
> **not** a STAGE 1 or GATE 2 failure. The first boot exists to prove: native
> Debian arm64 rootfs, systemd as PID 1, read-write root filesystem, correct
> initramfs handoff, USB-NCM + SSH recovery, the matched M2 module set, basic
> networking and journal/dmesg logging. Everything else comes later.

| Stage | Scope | Entry criteria | Pass evidence (hardware) | Not required / explicitly deferred |
|---|---|---|---|---|
| **S1 — Native system foundation** | Debian 13 arm64 boots on M2; **systemd is PID 1**; root filesystem read-write; initramfs hands off correctly; **USB-NCM recovery + SSH**; M2 matched modules load; basic networking; journal/dmesg logging | GATE 0 PASS (artifacts), GATE 1 verified (image on phone), GATE 2 auth | §7 STAGE 1 table S1-1…S1-8 all PASS in one boot; no stop criterion tripped | window manager/X11, Wi-Fi, BT, DRM/HDMI, audio, AnyDesk |
| **S2 — Hardware services** | Qualcomm firmware services boot (rmtfs/tqftpserv/PD mapper/remoteproc), **Wi-Fi**, **Bluetooth + HID**, **DSI/DRM panel**, **DisplayPort/HDMI 2560×1080**, charging/thermal monitoring | S1 accepted (same or new authorized boot) | §7 STAGE 2 items S2-1…S2-5 PASS | Xorg/XFCE required for xrandr? (connector/mode checked at kernel level first; X confirmation in S3), apps |
| **S3 — Desktop** | Xorg + XFCE session on tty1, keyboard/mouse, internal + external display, audio where supported | S2 not required for X to start, but S3 is only attempted after S1 accepted; S2 failures are recorded and do not block S3 unless input/display impossible | §7 STAGE 3 items S3-1…S3-3 PASS | AnyDesk |
| **S4 — Applications** | AnyDesk starts, gets an ID, an incoming session works (owner decision on remote access); other desktop apps | S3 accepted; **owner explicitly accepts the remote-access security posture** | §7 STAGE 4 items S4-1…S4-3 PASS | permanent deployment |

Independence rule: a S2 failure (e.g. no Wi-Fi) must not invalidate S1. A S3
failure must not invalidate S1/S2. Any stage that trips a stop criterion (§11)
ends the experiment; recovery returns the phone to pmOS.

---

## 3. Gate model GATE 0 … GATE 5 — separate authorizations (owner §8)

**Gates are not steps of one approval.** Each row needs its own fresh owner
authorization; this document authorizes nothing by itself.

| Gate | Name | What it authorizes | What it must NOT do | Evidence the owner reads afterwards |
|---|---|---|---|---|
| **GATE 0** | Offline artifact validation | Nothing on the device. Run the harness, read the plan/documents. | no SSH writes, no mount of the phone, no reboot | `artifacts/debian-migration/validation/run-<UTC>/summary.txt` PASS/FAIL table, exit code 0, `cost-impact.txt`, review rows closed |
| **GATE 1** | Place the Debian image on the phone | **DEVICE WRITE**: create `/var/lib/debian/` and copy `debian-root.img` into the **existing pmOS ext4 root** on `sda19` (a real rootfs modification; consumes space; inert until GATE 2). Then read-only verify. | no `boot_a`/`_b` write, no partition change, no format, no slot change, no reboot required | `scp`/`sha256sum`/`stat`/`df` transcripts; harness `-TransferVerify` PASS; `cost-impact.txt` numbers |
| **GATE 2** | **ONE** temporary Debian boot | `adb reboot bootloader` + ONE `fastboot boot build/debian-rootfs/boot-debian-test.img` (loads into RAM; **no partition write**) and observing that boot until the next reboot | no flash, no erase, no slot change, no second boot without a new authorization, no attempt to "fix" by flashing | fastboot transcript with image hash; the boot itself (display/USB appearance); captured logs |
| **GATE 3** | Validate native systemd / storage / SSH recovery (S1 acceptance) | Read-only validation commands inside the running Debian session from GATE 2 (read-only + config inspection; no persistent changes) | no package installs/upgrades that mutate the staged image beyond what is explicitly authorized, no boot-partition writes, no boot without new GATE 2 auth | §7 STAGE 1 evidence pack: `ps -p1`, `systemctl is-system-running`, `findmnt`, `uname -r`, `dmesg`, `journalctl -b`, USB + Wi-Fi SSH transcripts, battery/thermal samples |
| **GATE 4** | Validate hardware / desktop / applications (S2, S3, S4) | Continuing read-only validation in an authorized boot session; S2/S3/S4 sub-gates 4A/4B/4C each independently accepted/stopped | no permanent install (AnyDesk/desktop packages must already be in the staged image; installing them on the live Debian boot is a separate scope), no boot-partition writes | per-sub-gate evidence packs from §7 |
| **GATE 5** | Consider permanent deployment | A **separate future decision**: making Debian the default boot target (flashing a partition, rewriting the pmOS installation, changing the boot chain). **Not designed, not authorized, not in this plan.** | anything at all in this plan | a new plan with its own rollback |

The physical flow this plan actually describes ends at GATE 4. GATE 5 exists only
to make clear that nothing here proposes permanence.

### GATE 2 fallback rehearsal (optional, separately authorized)

The storage design is a *wrapped* initramfs: the same boot image, **without the
Debian cmdline marker**, must still mount the original pmOS root and boot pmOS.
That is proven statically at GATE 0 (`INIT-9`, `INIT-10`) and can optionally be
proven on hardware as a separate tiny experiment:

* build/choose a boot image whose cmdline **omits** the Debian marker (the
  storage plan must provide the exact marker/command — do not invent it);
* one separately authorized `fastboot boot <no-marker image>`; success = the
  phone boots the **original pmOS** (`uname -r` M2, pmOS userland, same Wi-Fi);
* this is mentor/optional: it costs one experiment. If not executed, the fallback
  remains proven only statically and must be labelled **UNTESTED on hardware**.

Owning the real risk: if the no-marker fallback is *not* demonstrated on
hardware, a bug in the wrapper could in theory prevent pmOS from booting from
`boot_a`. Recovery still exists (force reboot ⇒ M2 `boot_a` runs; the wrapper is
only in the RAM boot image, not on any partition), so the residual risk is low —
but the owner must see it stated plainly.

---

## 4. GATE 0 — offline artifact validation

### 4.1 How to run it

```powershell
# Full GATE 0 run (builds the arm64 validator image once; cached afterwards)
# This ONE command also runs the storage-wrapper runtime lab (LAB-* rows).
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1

# Include the read-only device preflight (kernel/slot/battery/module-count/free space)
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -DevicePreflight

# Fast iteration while the build is still moving (NEVER accept GATE 0 with fsck skipped)
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -SkipFsck

# Storage-wrapper runtime lab alone (tiny privileged arm64 alpine container)
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\wrapper-lab.ps1
```

The wrapper lab is a *tiny* container (alpine arm64, loop-device fixtures only;
no phone, no real disk). If Docker cannot run it, the LAB rows are reported
`NOT AVAILABLE` and GATE 0 cannot be closed — the wrapper proof is mandatory.

Outputs: `artifacts/debian-migration/validation/run-<UTC>/summary.txt`,
`results.tsv`, `summary.json`, `validate.log`, `checks/*.json`,
`cost-impact.txt`, `transfer-checksums.txt`; `LATEST_RUN.txt` points at the
newest run. Exit codes: `0` PASS, `1` FAIL, `2` INCOMPLETE (NOT AVAILABLE rows),
`3` harness error.

### 4.2 Automatable checks (run by the harness)

| Check group | What is proven | Status must be |
|---|---|---|
| `IMG-*` | image exists/size; **logical vs allocated (sparse)**; SHA-256; `e2fsck -fn` clean; ext4 superblock/UUID/block size; free space ≥ 2 GiB; single-filesystem (no partition table) | PASS |
| `META-*` | metadata **read directly from the generated image** with `debugfs` (no mount): top-level layout; merged-/usr symlinks (`/bin,/sbin,/lib`); `/sbin/init`→systemd; uid/gid of critical files; modes + setuid (`passwd/su/sudo/chsh/newgrp`); file-capability xattr (ping); symlink chain (`/usr/bin/awk`→alternatives); hardlink groups; `/dev` hygiene; dpkg status database parse; accounts; **NTFS/bind-mount metadata-destruction verdict** | PASS (REVIEW rows read by owner) |
| `SEC-*` | security posture read from the image: `pmos` uid/gid **10000**; sshd **public-key only**; **no baked SSH host keys**; no tty1/serial **autologin**; no **NOPASSWD** sudo; default target **multi-user.target** (STAGE 1 minimal-only) | PASS |
| `RB-*` (runtime) | rollback fault injection for the storage wrapper: reverse-move first, EBUSY/detach-failure branches, no `exec /init` without verified cleanup (`RB-1…RB-8`); asserted from actual `/proc/mounts` + `losetup -a` | PASS (RB-1…RB-6 require the wrapper fault-injection hook; NOT AVAILABLE until provided) |
| `RFS-*` | rootfs sanity: `/sbin/init` target; `/etc/fstab` loop-root entry (`/dev/loop1` ext4 `/`); empty/absent `/etc/machine-id`; **no `linux-image-*`**; no `/boot` kernel artifacts; **no `flash-kernel`**; no kernel/initramfs hook touching boot; `dpkg --audit`; `dpkg --root` DB consistency; `apt-get check`; `ldconfig` contains `libc.so.6`, `ld-linux-aarch64.so.1`, `libsystemd.so.0` (AnyDesk); glibc ≥ 2.38; Debian 13 identity; only the M2 modules dir; sshd enabled; graphical target; contract user | PASS |
| `FW-*` | transplanted `/lib/firmware` compared **file by file** (path+size+sha256) with the verified 83-file device tree; required radio/regulatory blobs present | PASS or explicit PENDING (see §4.6) |
| `MOD-*` | 825 modules; SHA-256 vs `m2-module-hashes.txt`; all vermagic exact; `modules.dep` integrity; required mission-module dependency closure; depmod metadata | PASS |
| `UNT-*` | every produced unit parses (`systemd-analyze verify`), install symlinks exist, every `Exec*` binary exists in the image, units visible to `systemctl --root`, ordering graph acyclic | PASS (PENDING acceptable only if the plan says units are installed in a later GATE-0 step — then re-run) |
| `BOOT-*` | boot image header valid; kernel payload = M2 `Image.gz` (`1ab5a8e1…`, 17 017 577 B); DTB = DP-2p (`8d194490…`, 100 618 B); ramdisk is the **new** custom initramfs (not the old pmOS one); cmdline contract; layout/padding; size < `boot_a` 100 663 296 B; no AVB footer | PASS |
| `INIT-*` | wrapped initramfs static simulation: corpus (`/init`, `init_2nd.sh`, `init_functions*.sh`, hooks) referenced paths exist; Debian image path + outer-device marker; `switch_root`; **boot marker is conditionally tested**; **original pmOS fallback branch preserved**; change list vs reference pmOS ramdisk reviewed | PASS (INIT-11 is REVIEW by design) |
| `SPACE-*`, `COST-*` | sparse/allocated accounting, host-drive reserve (5 GiB), GATE 1 cost/impact statement, image-internal free space | PASS |
| `XFER-0` | checksum manifest for the post-GATE-1 read-only verification | PASS |
| `WRAP-*` (independent) | storage wrapper `/init.debian`: marker/control contract, RO/RW code paths, outer-mount preservation branch, strict pre-switch validation matrix, cleanup completeness, shipped-ramdisk byte-identity, cmdline contract, tool-matrix coverage, CASE A/B docs | PASS |
| `LAB-*` (independent, runtime) | tiny privileged arm64 container executing the shipped wrapper: RO mount flags + failed-write proof (`LAB-1`), RW mode (`LAB-2`), outer-`mount --move`-failure fallback branch (`LAB-3`), one negative fixture per strict precondition (`LAB-4…LAB-14`), repeated-fallback cleanup (`LAB-15`) | PASS |
| `NEG-2`, `NEG-2b` | chroot userland smoke test (`sh/ldd/dpkg/apt-get/systemd/systemctl` execute) and systemd binary is aarch64 | PASS |
| `DP-*` (optional) | device read-only preflight: kernel release, slot `_a`, battery ≥ 60 %, battery temp ≤ 45 °C, module count, free space | PASS |
| `NEG-3` | systemd-as-PID-1 / QEMU rehearsal | **NOT AVAILABLE by design** (see §4.7) — honest, not a failure of GATE 0 |

### 4.3 Human-review checklist (not automatable — owner reads before GATE 1)

1. Read [`kernel-systemd-audit.md`](kernel-systemd-audit.md) verdict; confirm no
   kernel rebuild is required and the listed gaps are cosmetic/acceptable.
2. Read [`rootfs-storage-plan.md`](rootfs-storage-plan.md): confirm the exact
   boot marker/cmdline contract and that the wrapped initramfs keeps the pmOS
   fallback; copy the final marker into `expected.env`
   (`EXPECT_BOOT_MARKER`, `EXPECT_CMDLINE_REQUIRED`) and re-run GATE 0.
3. Confirm the firmware transplant step is done **inside the image** and `FW-*`
   PASSes against the 83-file manifest.
4. Confirm the delivered boot image header version and any deviation from the
   "Android v2" expectation is understood (the proven M2 baseline is legacy v0;
   if the delivered image is v0 by reuse of the M2 geometry, record it, update
   `EXPECT_BOOT_HEADER_VERSION=0` and say why in the report).
5. Review every `REVIEW`/`WARN` row in `summary.txt`; no unexplained row.
6. Read `cost-impact.txt`: image size on the phone, free space after GATE 1, and
   the statement that this is a live-rootfs modification.
7. Confirm `transfer-checksums.txt` contains the host SHA-256 you will verify on
   the phone after GATE 1.
8. Confirm the anti-loop budget: how many hardware experiments remain (§12).

### 4.4 Why metadata is checked from the image, not the staging tree

> **A sparse 8 GB image, a successful `apt` run, or a clean-looking staging
> directory is NOT a validated rootfs.** Validation means: the **finished ext4
> image** passed `e2fsck`, its metadata was inspected inside the image
> (`META-*`), its package database and systemd units were checked, and its
> firmware/module trees were compared hash-by-hash. The validator inspects the
> finished image; it does not infer anything from the build log.

The rootfs may be assembled on a Windows host. A Docker bind mount backed by
NTFS is **not** a POSIX filesystem: symlinks can become regular files, ownership
collapses, setuid/xattrs/capabilities are lost, hardlinks duplicate. Checking the
staging directory therefore proves nothing. The harness inspects the **final
ext4 image** with `debugfs` and fails on the fingerprint of that damage
(`META-13`): merged-/usr not symlinks, non-root ownership of `/etc/passwd`,
missing setuid on `passwd/su`, regular files under `/dev`, malformed dpkg
database. If such a fingerprint appears, the image must be rebuilt from a
Linux-native staging tree (`tar -p` in the container, `mke2fs -d`, or
loop+mount inside Linux), never patched by hand.

### 4.5 Space, sparse and reserve assertions

* image logical size, allocated size and percentage allocated are recorded
  (`SPACE-1`); the design is a **sparse** image, but a Docker/NTFS round-trip can
  make it fully allocated — the harness says which is true instead of assuming;
* the host drive must keep ≥ 5 GiB free after writing the artifact (`SPACE-2`);
* the image must keep ≥ 2 GiB free inside itself (`IMG-6`);
* GATE 1 must keep ≥ 10 GiB free on the phone root (`DEVICE_MIN_FREE_AFTER_BYTES`)
  and is verified with `df` after the transfer (`XFER-3`).

### 4.6 Firmware transplant rule

The verified 87.4 MiB `/lib/firmware` tree (83 files, full sha256 manifest in
`artifacts/debian-migration/validation/reference/device-firmware-manifest.txt`)
must be **inside the Debian image**. Debian firmware packages are not a
substitute. If the image is built without it, `FW-*` must show a deliberate
`PENDING`/`FAIL` — not a PASS — and GATE 0 is not closed until the transplant is
done and re-validated. The transplant procedure is owned by
[`qualcomm-services.md`](qualcomm-services.md); this plan only requires that the
result matches the manifest file by file.

### 4.7 Storage-wrapper independent verification (mandatory)

Owner directive 2026-11-22: the storage wrapper
([`tools/debian-migration/storage/initramfs/init.debian`](../../tools/debian-migration/storage/initramfs/init.debian))
must be **independently** verified by this harness, not by the storage agent's
own test script. Two layers:

* **`checks/wrapper_check.py`** — static/source and artifact checks (`WRAP-*`);
* **`wrapper-lab.ps1` + `wrapper-lab-container.sh`** — a tiny privileged arm64
  alpine container that runs the **shipped** initramfs files against loop-device
  fixtures and asserts real `/proc/mounts` and `losetup -a` state (`LAB-*`).

| ID | Owner requirement | How it is asserted |
|---|---|---|
| `WRAP-1` | wrapper contract | marker `debian.boot` selects the Debian chain; without it the wrapper `exec /init` (original pmOS) before changing anything |
| `WRAP-2` | RO diagnostic mode (code) | `MODE=ro` branch must use read-only loop setup (`losetup -r`) and `mount -o ro` for **both** outer and inner; fails if the code claims "already mounted read-write" |
| `LAB-1` | RO diagnostic mode (runtime) | wrapper ran with `debian.ro`; parsed `/proc/mounts` shows `/outer` and `/newroot` with `ro`; `losetup -a` shows every loop `(read-only)`; a write to `/newroot` fails and changes nothing |
| `WRAP-3` / `LAB-2` | RW boot mode | code attaches the outer loop rw and mounts outer+inner `rw`; runtime diagnostics show `rw` for both |
| `WRAP-4` / `LAB-3` | **outer-mount preservation** | if `mount --move` of the outer mount fails, the wrapper must **not** switch_root: `LAB-3a` original `/init` reached, `LAB-3b` no `switch_root` line, `LAB-3c` no leftover mounts/loops |
| `WRAP-5` / `LAB-4…LAB-14` | **strict pre-switch validation** | each precondition is a hard failure with hand-back + cleanup: missing/non-exec Debian init, non-Debian `/etc/os-release`, missing `/dev`, `/proc`, `/sys`, `/run` target dirs, missing dynamic loader/libc, missing matching `/lib/modules/7.0.0-sm8150-panel`, missing `/lib/firmware`, unreachable outer device — one negative fixture per check |
| `WRAP-6` | cleanup completeness | rollback unmounts inner, detaches inner loop, moves the outer mount back, unmounts it, detaches the outer loop, restores proc/sys; `hand_back` always runs rollback before `exec /init` |
| `WRAP-7` | original pmOS initramfs untouched | shipped initramfs == proven pmOS ramdisk **byte-identical**, with exactly one added file (`init.debian`) |
| `WRAP-8` | cmdline contract | `rdinit=/init.debian` + `debian.boot=1` + preserved pmOS UUID tokens; exactly one `root=`/`init=` (no contradiction); no `debian.fallback` in the production image |
| `WRAP-9` | test-matrix coverage | the storage agent's matrix covers: no-marker/control, `debian.fallback`, image absent, corrupted image, outer mount failure, inner loop failure, invalid init, failed mount move, failed switch_root, cleanup, repeated fallback |
| `WRAP-10` | point-of-no-return docs | CASE A vs CASE B stated correctly (§8.0) and "never slot B" present; no document promises automatic fallback after switch_root |
| `LAB-15` | repeated fallback | the same failure executed twice leaves no mounts and no loop devices behind |

**GATE 0 cannot be closed while any `WRAP-*`/`LAB-*` row is FAIL or
NOT AVAILABLE.** A failure blocks GATE 2 (the wrapper is the boot path).

### 4.8 Honest limits of offline validation

* **Not attempted: systemd as PID 1 in QEMU.** The target boot chain depends on
  real UFS (`/dev/sda19`) and nested loop devices; a QEMU VM has no such hardware,
  so a "boot" there would test a different system. `systemd-analyze verify`, the
  chroot smoke test and the initramfs static simulation are the maximum honest
  offline evidence. `NEG-3` is recorded as NOT AVAILABLE with this reason.
* **Static initramfs simulation ≠ execution.** `INIT-*` proves referenced paths
  exist and that both branches (Debian marker + pmOS fallback) are present; it
  cannot prove the shell logic behaves on the phone.
* **No hardware behaviour is proven at GATE 0.** The first real claim is GATE 2.

---

## 5. GATE 1 — place the Debian image on the phone (device write)

### 5.1 Authorization statement (owner says this before any command)

> "I authorize GATE 1: create `/var/lib/debian/` on the running postmarketOS
> root filesystem and copy the Debian image file into it, once, on slot-A
> Android/current pmOS. I understand this modifies the live pmOS rootfs by adding
> one directory and one ~20 GB file (~20 GiB consumed), that no boot partition is
> written, and that rollback is deleting that file/directory."

Nothing else is authorized by this statement.

### 5.2 Preconditions (read-only checks, owner runs)

On the phone (pmOS, read-only commands; `temp` is 0.1 °C):

```
cat /sys/class/power_supply/qcom-battery/capacity        # expect >= 60
cat /sys/class/power_supply/qcom-battery/temp            # expect <= 450
cat /sys/class/power_supply/qcom-battery/status          # Charging/Full preferred
cat /sys/class/power_supply/qcom-battery/voltage_now     # record baseline
uname -r                                                 # expect 7.0.0-sm8150-panel
cat /proc/cmdline | tr ' ' '\n' | grep slot_suffix       # expect androidboot.slot_suffix=_a
df -k /                                                  # record free space (design: ~207 GB free)
sha256sum /dev/block/by-name/boot_a                      # root read; expect f92c067e…4b95
```

On the host: `sha256sum build/debian-rootfs/debian-root.img` (or
`Get-FileHash -Algorithm SHA256`) must equal the GATE-0 run's `image_host_sha256`
in `transfer-checksums.txt`.

If any precondition fails (battery < 60 %, temp > 45 °C, slot != `_a`, `boot_a`
hash mismatch): **stop, do not write**.

### 5.3 Exact transfer commands (one interactive terminal, owner executes)

This is the only device write in the plan. The image must be placed where the
wrapped initramfs expects it — the storage plan's path; default contract:
`/var/lib/debian/debian-root.img`.

```powershell
# 1) create the directory (interactive sudo password prompt is expected)
ssh -i C:\AI\phone-to-desk\.sshwork\id_ed25519 `
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport `
    -o BatchMode=yes pmos@10.187.1.109 `
    "sudo -k; sudo mkdir -p /var/lib/debian && sudo chown pmos:pmos /var/lib/debian && ls -ld /var/lib/debian && df -k /"

# 2) copy the image (this is the ~20 GiB write; keep the terminal visible)
scp -i C:\AI\phone-to-desk\.sshwork\id_ed25519 `
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport `
    build\debian-rootfs\debian-root.img pmos@10.187.1.109:/var/lib/debian/debian-root.img

# 3) read-only verification ON THE PHONE (must match the host values)
ssh -i C:\AI\phone-to-desk\.sshwork\id_ed25519 `
    -o StrictHostKeyChecking=yes -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport `
    -o BatchMode=yes pmos@10.187.1.109 `
    "sha256sum /var/lib/debian/debian-root.img; stat -c %s /var/lib/debian/debian-root.img; df -k /"
```

Then on the host, run the harness post-transfer check (read-only):

```powershell
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -TransferVerify
```

**Expected output:** device `sha256sum` equals `image_host_sha256`; `stat` size
equals `image_logical_bytes`; `df` free space stays ≥ 10 GiB (`XFER-1..XFER-3`
PASS). Transfer over Wi-Fi of a non-sparse stream can take tens of minutes; the
phone must stay powered/charging. `scp` does **not** preserve sparseness: expect
the file to consume close to its logical size on the phone. That cost is stated
in `cost-impact.txt` and must be accepted before the write.

### 5.4 Cost / impact (must be stated before authorization)

* one **new directory + file** on the live pmOS ext4 root inside `sda19` — this
  *is* a modification of the live rootfs, although inert;
* ~20 GiB consumed on a filesystem with ~207 GB free; post-transfer reserve
  ≥ 10 GiB must remain;
* no boot partition, no partition table, no slot metadata, no shared/NV
  partition is touched;
* nothing executes this file until GATE 2; deleting it restores the previous
  state exactly (`rm -f /var/lib/debian/debian-root.img`, then
  `rmdir /var/lib/debian/staging` and `rmdir /var/lib/debian`; the empty-dir
  check proves no leftovers), which is the GATE 1 rollback;
* if the phone reboots at any point during/after GATE 1, it boots pmOS as before
  (`boot_a` = M2, untouched).

### 5.5 Stop criteria specific to GATE 1

SSH loss without recovery, `df` below the reserve, battery below 60 % or over
45 °C during transfer, any I/O error in `dmesg` (`UFS`/`blk_update_request`),
`boot_a`/slot identity change, or an unexpected second write request → stop,
delete nothing in a panic, power the phone normally if needed, report, and return
to pmOS (it never left it).

---

## 6. GATE 2 — ONE temporary Debian boot (no partition write)

### 6.1 Authorization statement

> "I authorize GATE 2: one (1) temporary boot of `build/debian-rootfs/boot-debian-test.img`
> via `fastboot boot` — RAM only, no flash, no erase, no slot change — for the
> purpose of observing whether the Debian system reaches systemd/PID 1 and USB
> recovery. I understand the phone must be recovered by a normal reboot if it
> fails."

One boot only. A second boot (including a retry) needs a new statement and must
satisfy the anti-loop rule (§12).

### 6.2 Preconditions

* GATE 0 PASS (exit 0, all REVIEW rows closed) and GATE 1 transfer verified
  (`XFER-1..3` PASS);
* fresh battery reading ≥ 60 %, temp ≤ 45 °C, charging preferred;
* `boot_a` hash still `f92c067e…` (`sha256sum /dev/block/by-name/boot_a`);
* slot still `_a`;
* host boot image hash equals the GATE-0 recorded hash
  (`sha256sum build/debian-rootfs/boot-debian-test.img`);
* observability capture started (§10): dmesg stream + heartbeat (see §10.1) and
  a shell ready to capture fastboot output;
* owner knows the recovery: hold Power ~12 s to force off, Power to boot pmOS.

### 6.3 Exact commands (separate authorized session)

```powershell
# enter the bootloader (this reboots the phone - covered by the GATE 2 statement above)
adb devices                       # exactly one device, state "device"
adb reboot bootloader
# wait, then verify identity/slot/power BEFORE booting anything
fastboot devices                  # expect 37d5a1f7
fastboot getvar current-slot      # expect "current-slot: a"
fastboot getvar battery-voltage   # record; must be a healthy reading
fastboot getvar partition-size:boot_a   # expect 0x6000000 (100 663 296 B)
fastboot getvar unlocked          # expect yes
# THE single boot command: RAM only, nothing is written
fastboot boot build\debian-rootfs\boot-debian-test.img
```

Record the `fastboot boot` output verbatim to
`artifacts/debian-migration/stage1/<UTC>/fastboot-boot.log` (the fastboot
transport prints the download size and "Booting...").

**there is no `fastboot flash` anywhere in this plan.**

### 6.4 What the owner observes during the boot

* screen: pmOS splash may not appear; target is a systemd Debian boot (console
  may be quiet; a graphical target may show a login/desktop only in S3);
* host USB: a new NCM/RNDIS network interface appears (the wrapped initramfs
  brings up USB networking for recovery); ssh port 22 on `172.16.42.1` (Debian
  user, once sshd starts);
* if the phone disappears from USB and display stays black: do not assume a
  kernel boot; wait the agreed window (e.g. 90 s), then force off and recover;
  categorize as "no evidence", not as failure of a particular component.

### 6.5 GATE 2 pass/fail (minimal, before GATE 3 details)

| ID | Falsifiable criterion | Evidence |
|---|---|---|
| G2-1 | `fastboot boot` accepted the image (no "FAILED"/"unknown command") | fastboot log |
| G2-2 | USB network interface appears on the host and `ssh debian@172.16.42.1 true` succeeds within 120 s | host transcript |
| G2-3 | `ps -p 1 -o comm=` on the phone returns `systemd` | captured command output (start of GATE 3) |
| G2-4 | the phone is recoverable: one normal reboot returns to pmOS (M2 `uname -r`, pmOS login) | post-recovery transcript |

If G2-2 fails but the device is otherwise alive (display/USB), recovery is still
a reboot; if the boot image cannot find the Debian image, the wrapped initramfs
must drop to its recovery shell / pmOS fallback by design (verify in §4.2
`INIT-6`, `INIT-9`) — capture what it prints, then reboot.

### 6.6 If GATE 2 fails (no panic evidence)

* force power off (hold Power ~12 s), boot normally into pmOS, confirm M2+pmOS;
* collect pmOS `dmesg`/journal and pstore (§10.2);
* the phone never lost `boot_a`; **do not flash anything**;
* count it as hardware experiment #1 for the anti-loop budget; a retry requires
  new instrumentation or a new falsifiable hypothesis, not "try again".

---

## 7. Detailed verification — the 12 mission items by stage

Every row gives the exact command, expected output, falsifiable pass criterion,
failure meaning and recovery. Commands are run **inside the target boot**, not on
the host, unless marked host.

Canonical access from the host (Debian session; USB NCM address shown; Wi-Fi
address once S2 passes):

```
ssh -i C:\AI\phone-to-desk\.sshwork\id_ed25519 `
    -o StrictHostKeyChecking=yes `
    -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport `
    -o BatchMode=yes debian@172.16.42.1 '<command>'
```

### STAGE 1 — native system foundation (items 1–5 + S1 extras)

| ID | Item | Exact command (in Debian session) | Expected output | Falsifiable PASS criterion | Failure meaning | Recovery |
|---|---|---|---|---|---|---|
| S1-1 | **Native Debian rootfs** (item 1) | `cat /etc/os-release; uname -r; findmnt -n -o SOURCE,FSTYPE,OPTIONS /; stat -f -c %T /` | `ID=debian`, `VERSION_ID="13"`; `7.0.0-sm8150-panel`; `/dev/loop1 ext4 rw,…`; `ext2/ext3` | all three: Debian 13 identity + M2 kernel + root = `/dev/loop1` ext4 **rw** | wrong root/ro fs/wrong kernel ⇒ initramfs handoff or fstab wrong | reboot to pmOS (GATE 2 recovery); inspect `INIT-*`/`RFS-3` offline; new GATE 2 auth |
| S1-2 | **systemd as PID 1 / service init** (item 2) | `ps -p 1 -o pid=,comm=; systemctl --version; systemctl is-system-running; systemctl --failed --no-legend` | `1 systemd`; `systemd 257…`; `running` or `degraded`; failed list | PID 1 is systemd AND `multi-user.target` reached (`is-system-running` running/degraded) AND no failed unit from the required set (`ssh`, `dbus`, `systemd-journald`, `systemd-udevd`, `NetworkManager` when S2 not yet) | PID 1 not systemd ⇒ wrong init/rootfs; failed required units ⇒ service-config bug | capture `journalctl -b` + `systemctl status` of failed units to host, reboot to pmOS, fix image offline, new GATE 2 auth |
| S1-3 | **USB-NCM recovery + SSH** (item 3) | phone: `ip -br addr show usb0; systemctl is-active ssh` · host: `ssh … debian@172.16.42.1 true` | `usb0 UP 172.16.42.1/16`; `active`; host exit 0 | USB interface up with 172.16.42.1/16 AND host SSH login works with **Wi-Fi absent** | no independent recovery channel ⇒ every later experiment is unsafe | stop; reboot to pmOS; fix `usb-gadget-ncm`/sshd/units offline; new auth |
| S1-4 | **UFS + loop storage stability** (item 4) | `losetup -a; dmesg -l err,warn; journalctl -b -p err --no-pager; cat /proc/uptime` | both loop devices listed; no UFS/SCSI/loop/ext4 errors; uptime increasing | `losetup -a` shows the outer image loop and the Debian image loop, AND zero matches for `I/O error|blk_update_request|UFS|EXT4-fs error|loop[0-9].*error` in `dmesg -l err,warn` + journal, AND uptime ≥ 300 s without reset | storage chain unstable ⇒ data-loss risk | stop immediately; reboot; collect pstore/journal; no further boot without new instrumentation |
| S1-5 | **M2 module loading** (item 5) | `uname -r; modinfo -F vermagic ath10k_snoc; lsmod | wc -l; dmesg | grep -iE 'BTF|vermagic|module verification'; journalctl -b | grep -iE 'failed to load module|BTF:'` | `7.0.0-sm8150-panel`; `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`; ≥ 40 modules; grep empty | exact vermagic + no BTF/module-load errors + the required module set present (`modinfo` for ath10k_snoc, qcom_q6v5_pas, qrtr_smd, qcom_pd_mapper, bluetooth, typec_displayport) | module/ABI mismatch ⇒ wrong tree or kernel/module pairing | reboot to pmOS; re-run `MOD-*` offline; do not retry blind |
| S1-6 | initramfs handoff evidence | `journalctl -b --no-pager | head -n 40; systemd-analyze | head -n 3; findmnt -n -o SOURCE /` | kernel messages then systemd start; `Startup finished…` (or `systemd-analyze` works) | systemd started from the RAM initramfs switch_root (not from a panic fallback) | quiet/hung boot or shell fallback ⇒ initramfs logic bug | capture console/`INIT-*` evidence; reboot; fix offline |
| S1-7 | journal/dmesg logging works | `journalctl -b -n 5 --no-pager; dmesg -T | tail -n 5` | timestamps + messages | both commands return current-boot logs, no journal corruption | no logging ⇒ can't diagnose later stages | fix journald/console config offline; record as S1 blocker |
| S1-8 | basic networking (no Wi-Fi required) | `ip -br addr; ip route` | `lo` up; `usb0` up with 172.16.42.1/16 | at least loopback + usb0 up and a route | no networking ⇒ no recovery/SSH | fix units; reboot |

**STAGE 1 acceptance = S1-1…S1-8 PASS in one authorized boot session.** Only
then is the first claim "Debian 13 runs natively on this phone with systemd as
PID 1 and a USB-SSH recovery path" allowed, and it must be labelled with the
boot timestamp/uptime evidence.

### STAGE 2 — hardware services (items 6–9, 12)

| ID | Item | Exact command | Expected output | Falsifiable PASS criterion | Failure meaning | Recovery |
|---|---|---|---|---|---|---|
| S2-1 | **Wi-Fi + SSH over Wi-Fi** (item 6) | `nmcli -t -f GENERAL.STATE,IP4.ADDRESS device show wlan0; iw dev wlan0 link; ping -c3 10.187.1.1; hostname -I` · host: `ssh … debian@<wifi-ip> true` | `connected`; NL80211 link with signal; 3/3 pings; IPv4 address; host SSH exit 0 | wlan0 associated + IPv4 + host SSH works over Wi-Fi (independent of USB) | missing firmware/module/NetworkManager config | keep USB recovery; verify `FW-*`/`MOD-*`; fix offline; do not reboot-loop |
| S2-2 | **Bluetooth + HID** (item 7) | `bluetoothctl show; bluetoothctl devices; hciconfig -a 2>/dev/null || true; dmesg | grep -iE 'bluetooth|hci'; ls /dev/input/by-id 2>/dev/null` then pair/use keyboard | controller powered, QCA firmware loaded, paired devices present | controller up with QCA rampatch loaded AND a paired HID keyboard generates input (verify with `libinput debug-events --show-keycodes` for one key press, or an input event timestamp) | missing BT firmware or HCI UART GPIO/order issue | recover via USB SSH; compare with pmOS working state; fix firmware/unit offline |
| S2-3 | **Internal AMOLED DRM/DSI** (item 8) | `cat /sys/class/drm/card0-DSI-1/status; cat /sys/class/drm/card0-DSI-1/modes; journalctl -b | grep -iE 'drm|msm|dpu'` | `connected`; mode list contains `1080x2340`; no drm errors | connector connected + panel mode present + owner sees the panel lit + no `*ERROR*`/`WARNING` from msm/dpu | panel driver/DTB/initramfs issue | reboot; verify DTB identity (`BOOT-4`) and panel driver built-in (facts §4); no retry without new evidence |
| S2-4 | **DisplayPort / HDMI 2560×1080** (item 9) | attach dock → `cat /sys/class/drm/card0-DP-1/status; cat /sys/class/drm/card0-DP-1/modes; journalctl -b | grep -iE 'dp|hpd'` | `connected`; modes include `2560x1080` (EDID 256 B); owner sees external picture (console may need X to refresh modes — see S3-2) | DP link/EDID works at kernel level. X-side confirmation in S3-2 | DP/Type-C/DTB issue | detach dock → USB recovery must work; reboot; compare with DP-2p evidence |
| S2-5 | **Battery / thermal / kernel stability** (item 12) | host heartbeat for ≥ 10 min: `powershell -ExecutionPolicy Bypass -File tools\m2\capture-heartbeat.ps1 -Target 172.16.42.1 -User debian -IntervalSeconds 5 -DurationSec 600`; phone: `dmesg -l err,warn; journalctl -b -p err --no-pager | tail -n 40` | every sample has capacity/temp/voltage; no error lines | ≥ 120 samples over 10 min; battery ≥ 60 % throughout; battery temp ≤ 45.0 °C throughout; uptime monotonic; zero kernel oops/panic/UFS/loop/DRM errors | thermal/charging regression or kernel instability | stop at first limit breach (§11); reboot; collect logs; no retry without instrumentation |

### STAGE 3 — desktop (items 10 + display confirmation)

| ID | Item | Exact command | Expected output | Falsifiable PASS criterion | Failure meaning | Recovery |
|---|---|---|---|---|---|---|
| S3-1 | **Xorg + XFCE session** (item 10) | `pgrep -a Xorg; pgrep -a xfce4-session; DISPLAY=:0 xset q >/dev/null && echo X_OK; DISPLAY=:0 xrandr --query` | one Xorg on tty1; xfce4-session running; `X_OK`; xrandr lists outputs | Xorg running on tty1 + XFCE session process + `xset` query succeeds + owner sees the desktop | X/display-manager/autologin config issue | keep SSH; fix `xfce-autostart`/getty unit offline; new authorized boot |
| S3-2 | internal + external display under X (completes item 9) | `DISPLAY=:0 xrandr --query` (dock attached) | DSI-1 `1080x2340` connected; DP-1 `2560x1080` connected | both outputs connected with the expected modes and owner sees both pictures (extended or mirrored per chosen config) | modes not refreshed without X probe (known driver behaviour, consolidation §6) | toggle dock/re-run xrandr; if absent, kernel-level S2-4 evidence still stands; report |
| S3-3 | keyboard/mouse + audio where supported | type/keyboard test in XFCE; BT HID (S2-2); `aplay -l` if audio attempted | input events arrive; devices listed | keyboard+mouse input works in the session (physical/BT); audio either works or is explicitly declared unsupported in the stage report | input stack issue | USB recovery; fix udev/libinput offline |

### STAGE 4 — applications (item 11)

| ID | Item | Exact command | Expected output | Falsifiable PASS criterion | Failure meaning | Recovery |
|---|---|---|---|---|---|---|
| S4-1 | **AnyDesk starts** (item 11a) | `systemctl status anydesk --no-pager; anydesk --version; anydesk --get-id` | service active; version 8.x; an AnyDesk ID string | package service active (or foreground start works) + `--get-id` prints an ID + glibc/ldconfig prerequisites were already verified at GATE 0 (`RFS-9`) | missing lib/systemd/session/polkit dependency | fix offline; AnyDesk failure never blocks S1–S3 |
| S4-2 | **incoming AnyDesk session** (item 11b) | from an authorized second machine, connect to the printed ID; type a distinctive text | remote session shows the phone desktop, input echoed | an incoming session actually connects, displays the desktop, and relay input works — **only after the owner explicitly accepts unattended remote access** | network/NAT/ID handshake/permissions | disable AnyDesk service; keep SSH/VNC alternative; report; not a blocker for stages 1–3 |
| S4-3 | other desktop apps (optional) | launch terminal/file manager/browser; screenshot | apps open | any owner-agreed app set launches (report which) | package/dep issue | defer; S4 remains partially accepted by owner decision |

---

## 8. Rollback proof and failure recovery (all gates)

### 8.0 Point of no return — CASE A vs CASE B (read this before GATE 2)

The wrapper `/init.debian` can only recover automatically while it is still
running. Two distinct cases must never be confused:

**CASE A — before `switch_root` (automatic fallback EXISTS).** The wrapper is
still PID 1 in the initramfs. Any failure it detects (missing/corrupt Debian
image, missing/non-executable Debian `/sbin/init`, non-Debian os-release, missing
`/dev` `/proc` `/sys` `/run` target dirs, missing dynamic loader/libc, missing
`/lib/modules/7.0.0-sm8150-panel`, missing `/lib/firmware`, unreachable outer
device, failed outer `mount --move`, failed mount/loop setup) must: roll back
every mount and loop device it created, print diagnostics, and `exec` the
**original, byte-identical pmOS `/init`**. That fallback is what GATE 0 proves
(`WRAP-4`, `WRAP-5`, `WRAP-6`, `LAB-3`, `LAB-4…LAB-14`) and what the optional
no-marker/`debian.fallback` rehearsal exercises on hardware. In CASE A the phone
returns to the proven pmOS boot without human intervention.

**CASE B — at/after a successful `switch_root` (NO automatic fallback).** Once
the wrapper execs `switch_root` successfully, the initramfs and the wrapper are
gone; the Debian system is PID 1. A later failure inside Debian (systemd does not
finish, a unit fails, X/AnyDesk breaks, the kernel oopses) **does NOT fall back
to pmOS by itself** — there is no code left to do it. Independent recovery for
CASE B is, in order:

1. force power off (hold Power ~12 s) and power on → the phone boots the
   **unchanged M2 `boot_a` + pmOS** (nothing in the Debian experiment wrote
   `boot_a` or any partition);
2. if it lands in the bootloader, `fastboot reboot` (a boot command, not a
   write), or `fastboot getvar` to inspect state; **never `fastboot flash`**;
3. if Debian is still reachable over USB-NCM/Wi-Fi SSH, capture
   `journalctl -b`/`dmesg`/`systemctl status` first, then power off;
4. pstore on the next pmOS boot for a panic record (`pstore-export-ro`).

**Never use slot B, slot switches, `set_active`, partition writes or a
`boot_a` flash as a recovery step.** The only recovery is a reboot to the
unchanged M2 pmOS. This plan does not promise — and the documents must not
promise — any automatic fallback after `switch_root`. `WRAP-10` enforces this
wording in the storage-plan and the test-plan documents.

### 8.1 Why every step is reversible

### 8.1a Rollback ordering and fault-injection tests (owner requirement, RB-*)

The wrapper's rollback must use the **reverse order** and must *verify actual
state* — not trust tracking variables:

1. reverse the outer `mount --move` **first** (before touching the Debian root —
   otherwise the nested mount keeps the outer filesystem busy and the reverse
   move fails with `EBUSY`);
2. verify the reverse move from `/proc/mounts`;
3. unmount the Debian root; 4. detach the inner loop; 5. unmount the outer
   filesystem; 6. detach the outer loop; 7. restore the API filesystems the
   wrapper mounted; 8. run an **independent final check** of `/proc/mounts` and
   `losetup -a`;
9. a tracking flag is cleared only after its step is verified;
10. `hand_back()` executes the original `/init` **only after a verified
    cleanup**. If the cleanup cannot be verified, it must print the residual
    mounts/loop devices and enter a **bounded** recovery state (no automatic
    retry, no `exec /init`).

Fault-injection rows (must be asserted from actual `/proc/mounts` and
`losetup -a`, not from return codes):

| ID | Injected fault | Required behaviour |
|---|---|---|
| `RB-1` | outer move succeeded, post-move reachability verification fails | rollback starts, reverse-move attempted, no `switch_root`, no `exec /init` unless cleanup verified |
| `RB-2` | reverse `mount --move` fails | residual `outer-move-not-reversed`, no `exec /init`, bounded recovery |
| `RB-3` | Debian-root `umount` returns `EBUSY` (nested mount left inside) | residual `newroot-still-mounted`, inner loop not detached, no `exec /init` |
| `RB-4` | inner loop detach fails | residual `inner-loop-attached`, no `exec /init` |
| `RB-5` | outer mount `umount` fails | residual `outer-still-mounted`, outer loop not detached, no `exec /init` |
| `RB-6` | outer loop detach fails | residual `outer-loop-attached`, no `exec /init` |
| `RB-7` | complete cleanup succeeds | every step verified from actual state, then the original `/init` runs |
| `RB-8` | any failed cleanup | `exec /init` **not attempted**; residual state printed; bounded recovery only |

The runtime lab (`wrapper-lab-container.sh`) executes `RB-7`/`RB-8` with natural
faults today. `RB-1…RB-6` require a **documented fault-injection hook** in the
wrapper (e.g. `DEBIAN_TEST_FAIL=reverse_move|umount_newroot|detach_inner_loop|
umount_outer|detach_outer_loop|post_move_verify`) because a real `EBUSY`/detach
failure cannot be forced deterministically from outside PID 1. Until the hook
exists these rows are `NOT AVAILABLE` — GATE 0 stays open (owner requirement).

### 8.1b Security posture validation (owner final-report requirements)

The GATE 0 metadata audit (`SEC-*` rows) must prove, by inspecting the finished
image: user `pmos` with **uid/gid 10000**; sshd with **public-key auth only**
(`PasswordAuthentication no`, keyboard-interactive no, `PermitRootLogin no`);
**no SSH host keys baked into the image** (they must be generated fresh on the
device at first boot); **no tty1/serial getty autologin drop-ins**; **no
`NOPASSWD` sudo rule**; and **default target `multi-user.target`** for the
STAGE 1 minimal-only first boot (Xorg/XFCE/AnyDesk must not start on the first
boot). A row FAIL blocks GATE 0; a REVIEW row must be closed by the owner with a
reason.


* **`boot_a` is never written.** It still holds M2 (`f92c067e…`, 27 590 656 B).
  The boot image under test is only ever loaded into RAM by `fastboot boot`
  (proven on this unit with DP-2p; OBSERVED). A power cycle always returns to
  M2 + pmOS.
* **No partition, slot, AVB or NV change** is made at any gate.
* **GATE 1** adds one inert file + directory on the existing pmOS ext4 root.
  Nothing executes it except the custom RAM boot image. Deleting it
  (`sudo rm -f /var/lib/debian/debian-root.img && sudo rmdir
  /var/lib/debian/staging /var/lib/debian && df -k /`) restores the previous
  state; the `rmdir` commands fail if anything unexpected remains.
* The wrapped initramfs keeps the **original pmOS mount/switch_root path** as its
  fallback branch; statically validated at GATE 0 (`INIT-9`, `INIT-10`),
  optionally rehearsed as a separate GATE 2 experiment (§3).
* The pmOS rootfs itself, `loop0p1` `/boot`, the nested GPT and the Android
  partition table are not modified by any gate.

### 8.2 Failure → recovery table

| Failure | How it looks | Immediate action | Evidence to keep | Then |
|---|---|---|---|---|
| initramfs cannot find the Debian image | recovery shell / fallback branch output; no systemd/Debian | let it print; press Enter if shell; if wedged hold Power ~12 s | photo of screen / serial/console text; initramfs logs (`/tmp/logs.img` if dumps exist) | reboot to pmOS; re-check `BOOT-5`, GATE 1 transfer hash, marker/cmdline; fix offline |
| systemd fails to start / switches to emergency | emergency shell or degraded with critical failures | capture `systemctl status`, `journalctl -b`, then power off | journal/dmesg copied over USB if available; else pstore after reboot | reboot to pmOS; analyze; fix units offline; new GATE 2 auth |
| no USB gadget (no NCM interface) | no host network interface after 90 s | wait 90 s, verify host driver; force off if no progress | host `ipconfig`/dmesg, phone screen | reboot to pmOS; fix usb-gadget unit/initramfs; never continue a boot without recovery channel |
| no display (panel stays black) | USB/SSH may still work | if SSH works: capture evidence and power off; if not: hold Power | journal/dmesg; screenshot attempts | reboot; S2/S3 issue, not a reason to touch `boot_a` |
| kernel panic | panic text / pstore record; USB drops | do not retry; hold Power ~12 s | **pstore**: boot pmOS and run the restricted helper (`sudo /usr/local/sbin/pstore-export-ro`) then copy records to host; if unreachable, note UNTESTED | analyze panic with symbols (`System.map-m2-dp2p`); anti-loop review |
| storage I/O errors (UFS/loop/ext4) | `dmesg` errors, hangs | stop immediately, power off, do not remount/retry | pstore + last journal if SSH alive | treat as data-safety incident; no further boot without new instrumentation |
| battery < 60 % or temp > 45 °C | readings on phone/host | stop the experiment, keep phone idle/charging, power off Debian session | battery samples | resume only when back in limits, with fresh authorization |
| phone stuck, backlight on, no USB, no display | unresponsive | force off (hold Power ~12 s); if it lands in fastboot, `fastboot reboot` (read/boot command only) | note timings | boot pmOS; confirm `boot_a` hash; report |
| GATE 1 transfer corrupted | `XFER-1` FAIL | delete the file (GATE-1 rollback) and redo GATE 1 only with authorization | hashes/transcripts | new GATE 1 authorization |

### 8.3 What to check first after any recovery

1. Phone boots pmOS: `uname -r` = `7.0.0-sm8150-panel`, pmOS shell, Wi-Fi/SSH as
   before.
2. `sha256sum /dev/block/by-name/boot_a` = `f92c067e…` (root read via sudo; if
   unreadable, rely on the fact that no write verb was issued and record the
   limitation honestly).
3. Slot still `_a` (`/proc/cmdline`), no new A/B state.
4. GATE 2/3/4 evidence copied to the host artifact tree before any cleanup.

---

## 9. Nothing persists — the exact reversibility statement

After GATE 4 (or after any failure), the phone is left in the state "M2 `boot_a`
+ pmOS rootfs + one staged Debian image file". A normal reboot returns to pmOS.
The staged image can then be deleted to return to the exact pre-GATE-1 state.
**No part of this plan changes Android, slot B, the partition table, or any
persistent boot configuration.** GATE 5 (permanence) is a different project.

---

## 10. Observability capture plan

### 10.1 During GATE 2/3/4 boots (start before the boot)

* **dmesg stream** (polls read-only over SSH, survives reconnects):
  `powershell -ExecutionPolicy Bypass -File tools\m2\capture-dmesg.ps1 -Target 172.16.42.1 -User debian -OutFile artifacts\debian-migration\stage1\<UTC>\dmesg-stream.log`
  (point it at the USB-NCM address; add a second instance at the Wi-Fi address
  once S2-1 passes; the script records `NEW BOOT` on boot_id changes).
* **heartbeat / battery / thermal** every 5 s:
  `powershell -ExecutionPolicy Bypass -File tools\m2\capture-heartbeat.ps1 -Target 172.16.42.1 -User debian -IntervalSeconds 5 -OutFile artifacts\debian-migration\stage1\<UTC>\heartbeat.log`
  (`HEARTBEAT_UNREACHABLE` lines are themselves evidence of a system-wide or
  network-only failure).
* **fastboot transcript**: tee `fastboot devices/getvar/boot` output into
  `…\<UTC>\fastboot-boot.log` (exact command bytes + image hash).
* **screen evidence**: owner photographs or `DISPLAY=:0 xwd -root -out shot.xwd`
  when X exists; store with timestamp.
* **journal snapshot** (after S1 verified):
  `journalctl -b --no-pager -o short-precise > /tmp/journal-b.txt; dmesg > /tmp/dmesg-b.txt`
  then copy both to the host artifact directory.

### 10.2 After a crash / panic (pstore)

On the next pmOS boot, the kernel ramoops/pstore region may still hold the
previous boot's console:

```
sudo /usr/local/sbin/pstore-export-ro           # restricted helper, read-only, pmOS
```

Copy the exported files into `artifacts/debian-migration/<UTC>-pstore/` and link
them from the stage report. If pstore is empty, say so — empty pstore is not
proof that the boot failed.

### 10.3 How to prove PID 1 is systemd (not a shim)

On the Debian boot:
`ps -p 1 -o pid=,comm=,args=` → `1 systemd /sbin/init` (or `systemd` with systemd
args); `cat /proc/1/comm` → `systemd`; `systemctl --version` → systemd 257.x;
`readlink -f /proc/1/exe` → `/usr/lib/systemd/systemd`. All four must agree and
be captured in the S1-2 evidence file.

### 10.4 Artifact layout convention

```
artifacts/debian-migration/
  validation/run-<UTC>/…            GATE 0 harness outputs
  stage1/<UTC>/…                    GATE 2/3 evidence (fastboot, dmesg, journal, S1 table)
  stage2/<UTC>/…                    GATE 4A evidence (wifi/bt/drm/dp/thermal)
  stage3/<UTC>/…                    GATE 4B evidence (Xorg/XFCE/audio)
  stage4/<UTC>/…                    GATE 4C evidence (AnyDesk)
  <UTC>-pstore/…                    crash capture after any failure
```

Each stage directory gets a one-page `RESULT.md` with: boot timestamp and
`boot_id`, exact commands run, raw outputs (or hashes of them), PASS/FAIL per
row, stop-criterion status, and the next authorized action.

---

## 11. Stop criteria (hard limits — stop immediately, do not "wait and see")

| # | Condition | Where observed | Immediate action |
|---|---|---|---|
| 1 | kernel panic / oops / `BUG:` / `Internal error` | screen, dmesg, pstore | power off, preserve pstore, analysis, no retry without new instrumentation |
| 2 | UFS / SCSI / loop / ext4 I/O error or hung task on storage | `dmesg -l err,warn`, journal | stop the experiment, power off; treat as data-safety event |
| 3 | battery capacity < 60 % | phone sysfs / heartbeat | end the hardware session; charge; return only with fresh authorization |
| 4 | battery temperature > 45.0 °C | `qcom-battery/temp` (0.1 °C; 450) | stop, power off, let cool; inspect thermal/charging logs |
| 5 | display loss (internal panel dead while system runs) | owner observation / drm errors | stop stage 2+, power off; do not continue "headless by accident" |
| 6 | USB recovery channel lost for > 3 min with no Wi-Fi alternative | host SSH heartbeat | stop; force off; recover; no further boot without recovery plan |
| 7 | any unresolved GATE 0 FAIL | harness | no hardware gate |
| 8 | anti-loop budget exhausted (2 failed experiments on the same root cause) | experiment log | stop hardware work; evidence review; new instrumentation required |

Each stop also ends the current stage's acceptance (record FAILED/ABORTED with
evidence); it does not authorize any cleanup write.

---

## 12. Anti-loop compliance (required by AGENTS.md and the owner)

* **Maximum 2 failed hardware experiments per unresolved root-cause
  investigation.** After two, hardware execution stops and an evidence-based
  review happens before anything else.
* A repeated experiment requires **new instrumentation or new evidence** — a
  changed falsifiable hypothesis, added observability, not "try the same boot
  again".
* Never auto-generate vN+1 after a failed vN.
* Every boot attempt needs its **own** authorization (GATE 2 statement).
* A stage is never marked complete without observable hardware evidence.
* If the next step needs a partition write or slot change: stop and present a
  risk/rollback decision — that is GATE 5 territory, outside this plan.

Experiment counter for this migration (fill during execution):

| # | Date/UTC | Gate | Hypothesis (one variable) | Instrumentation | Result | Counts toward budget? |
|---|---|---|---|---|---|---|
| 1 | | | | | | |

---

## 13. Checks that must wait for the finished image / build

These are **NOT AVAILABLE** today and must be re-run (one command) once the build
is complete and the host is idle:

1. `IMG-*` — image existence, sparse/allocated size, SHA-256, `e2fsck -fn`,
   ext4 superblock/UUID, internal free space.
2. `META-*` — all filesystem-metadata checks read from the image (`debugfs`):
   ownership/modes/setuid/symlinks/hardlinks/device nodes/xattrs/capabilities,
   merged-/usr, dpkg status database, NTFS-destruction fingerprint.
3. `RFS-*` — mounted/tar-visible rootfs: systemd init, fstab loop entry,
   machine-id, no Debian kernel/flash-kernel/hooks, dpkg/apt/ldconfig/glibc,
   sshd/default target, module-tree-only.
4. `FW-*` — firmware transplant vs the 83-file manifest.
5. `MOD-*` on the image's tree (the tarball is validated even before the image).
6. `UNT-*` — installed units, install symlinks, Exec* binaries, systemd-analyze.
7. `BOOT-*` on `boot-debian-test.img`; `INIT-*` on its ramdisk, including the
   wrapped-design fallback branch and the reference-ramdisk diff.
8. `WRAP-*` (static) and `LAB-1…LAB-15` (runtime wrapper lab) — the five owner
   requirements for `/init.debian`; both are mandatory for GATE 0.
9. `SPACE-*`/`COST-*` final numbers and `XFER-0`/`XFER-1..3` (the latter after
   the authorized GATE 1 transfer).
10. Final `summary.txt`/`summary.json` with exit code **0** and every
    `REVIEW`/`WARN` row closed by the owner.

GATE 0 is **not closed** until the real run produces exit code 0 with the real
image, boot image, units dir and firmware present. Until then, this plan is a
ready-to-execute procedure, not evidence.

---

## 14. Open risk register (owner-facing)

| # | Risk | Why it matters | Mitigation / evidence needed |
|---|---|---|---|
| R1 | Image metadata destroyed by Windows/NTFS staging | Debian userland boot could fail in obscure ways (setuid/symlink/caps) | `META-*` from the image, `META-13` verdict |
| R2 | Wrapped initramfs fallback branch bug | no-marker boot might not return to pmOS | `INIT-9`/`INIT-10` static + optional separate fallback rehearsal |
| R3 | Firmware not actually transplanted | Wi-Fi/BT/panel/modem services fail in S2 | `FW-*` file-by-file hashes |
| R4 | Transfer corruption/sparse loss | boot fails or space exhausted | `XFER-1..3`, `cost-impact.txt` |
| R5 | Boot image header/geometry mismatch (v0 vs v2, cmdline) | `fastboot boot` rejects or wrong cmdline branch | `BOOT-*`, `INIT-8` + owner review §4.3.4 |
| R6 | systemd/kernel gap found only at runtime | S1 fails despite offline audit | `kernel-systemd-audit.md`; GATE 3 captures; fall back to pmOS |
| R7 | AnyDesk needs a runtime capability not present | S4 only | S4 independent; SSH fallback preserved |
| R8 | Anti-loop pressure / owner fatigue | unsafe retries | hard stop criteria §11 + experiment counter §12 |

---

## Appendix A — canonical reference values used by this plan

```
boot_a M2 image        f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95  27 590 656 B
boot_a partition size  100 663 296 B (0x6000000)   -- the custom image must stay below this
M2 kernel Image.gz     1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb  17 017 577 B
DP-2p DTB              8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749  100 618 B
pmOS initramfs (old)   6559c500f4be01171ba17be20697acca366f86e6ef2fee20df9ec950059d7efe  10 464 295 B
M2 modules tarball     d5957374272967963320796877d862d52426a42ddde2c53036eef12c1f7fde7b  14 416 259 B
module release/vermagic 7.0.0-sm8150-panel SMP preempt mod_unload aarch64   (825 .ko.zst)
firmware reference     83 files, 91 273 817 B; manifest artifacts/debian-migration/validation/reference/device-firmware-manifest.txt
```

## Appendix B — canonical read-only / authorized access commands

```
# read-only device query (pmOS, agent-safe)
ssh -i C:\AI\phone-to-desk\.sshwork\id_ed25519 `
    -o StrictHostKeyChecking=yes `
    -o UserKnownHostsFile=C:\AI\phone-to-desk\.sshwork\known_hosts.displayport `
    -o BatchMode=yes -o ConnectTimeout=10 pmos@10.187.1.109 '<command>'

# battery / thermal (both pmOS and Debian use the same kernel nodes)
cat /sys/class/power_supply/qcom-battery/capacity      # percent
cat /sys/class/power_supply/qcom-battery/temp          # 0.1 °C (450 = 45.0 °C)
cat /sys/class/power_supply/qcom-battery/voltage_now   # µV
cat /sys/class/power_supply/qcom-battery/status

# fastboot identity (read-only getvars only)
fastboot devices
fastboot getvar current-slot
fastboot getvar battery-voltage
fastboot getvar partition-size:boot_a
fastboot getvar unlocked
```

`StrictHostKeyChecking=no` and `UserKnownHostsFile=NUL` are banned. A failed SSH
attempt is reported once and not retried in a loop.

## Appendix C — document/evidence conventions

* Every stage report states: command, raw output (or digest), PASS/FAIL,
  stop-criteria status, conclusion, next authorized action.
* Hashes are SHA-256; sizes are bytes; battery temperature is 0.1 °C.
* Labels: OBSERVED / UPSTREAM / INFERRED / UNTESTED / FAILED on every claim.
* Language: analysis and artifacts in English; owner reports in Russian if the
  owner prefers, with links to the English evidence.
