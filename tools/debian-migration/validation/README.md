# GATE 0 offline validation harness

> ## HOST-SAFETY RULES (binding, owner directive 2026-11-22)
> This harness runs in a **privileged container that shares the host Linux kernel**
> with every other container (including `gm1901-rootfs-build`). Therefore:
> 1. **No global loop cleanup, ever.** No `losetup -D`, no
>    `for d in /dev/loop[0-9]*`, no `umount -a`. A run detaches ONLY a loop device
>    whose backing file it created (verified from `losetup -a`), and unmounts ONLY
>    its own mount points (all under the run's temp dir `$T`/`$WORK_TMP`).
> 2. **No broad Docker operations.** Never `docker rm/kill/stop` by pattern, never
>    `$(docker ps -q ...)`, never prune. A run may remove only the exact container
>    name it generated (`gm1901-validator-lab-<pid>` /
>    `gm1901-validator-main-<pid>`), and only after the daemon's container id
>    matches the id captured at creation; containers are run with `--rm` so the
>    normal path removes them. Foreign containers are never touched.
> 3. **`docker ps` snapshots** before/after (`docker-ps-before-*.txt` /
>    `docker-ps-after-*.txt`); `SAFE-6` fails if a previously existing foreign
>    container id disappeared during the run.
> 4. **Sparse allocation is measured on the Windows host** (`GetCompressedFileSizeW`)
>    because a bind-mounted NTFS file reports full allocation to Linux; `IMG-3` is
>    a WARN, never a defect.
> 5. **No privileged container may run while the Debian rootfs build is active**;
>    runs require an explicit exclusive-access grant from the lead/owner.

Automatable half of **GATE 0** for the OnePlus 7 GM1901 (`guacamoleb`) native
Debian 13 migration. It validates the *offline artifacts* — Debian ext4 image,
rootfs metadata, M2 module tree, firmware tree, systemd units, custom boot image
and wrapped initramfs — against the proven M2 / DP-2p references, **before any
device action**.

Owner-facing gate/stage context: [`docs/debian-migration/reversible-test-plan.md`](../../../docs/debian-migration/reversible-test-plan.md).

- GATE 0 (this harness) never authorizes **GATE 1** (placing the Debian image on
  the phone), **GATE 2** (one temporary `fastboot boot`), or any flash/reboot.
- Nothing here proves hardware behaviour. A Debian boot is only "verified" when
  it is observed on the device (GATE 2/3).

## Run it (owner)

```powershell
# normal GATE 0 run
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1

# with the read-only device preflight (battery/slot/kernel/module-count)
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -DevicePreflight

# AFTER an owner-authorized GATE 1 transfer: verify the file on the phone, read-only
powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -TransferVerify
```

First run builds the arm64 validator image (`gm1901-debian-validator:trixie`,
needs internet, ~1 min; cached afterwards). Requires Docker Desktop with arm64
emulation (`docker run --rm --platform linux/arm64 debian:trixie-slim` must work).

Reports land in `artifacts/debian-migration/validation/run-<UTC>/`:
`summary.txt` (PASS/FAIL table), `results.tsv`, `summary.json`, `validate.log`,
`checks/*.json` + raw checker logs, `cost-impact.txt`, `transfer-checksums.txt`.
`artifacts/debian-migration/validation/LATEST_RUN.txt` points at the newest run.

**Exit codes**: `0` = all PASS · `1` = at least one FAIL (GATE 0 does not pass) ·
`2` = no FAIL but some NOT AVAILABLE (artifacts incomplete, re-run) · `3` =
harness error. `REVIEW`/`WARN` rows are informational and do not change the exit
code; read them.

## What is checked

| Area | IDs | Content |
|---|---|---|
| References | `REF-*` | M2 boot image / kernel / DP-2p DTB / module tarball hashes, manifests |
| Image integrity | `IMG-*` | size, sparse vs allocated, SHA-256, `e2fsck -fn`, ext4 superblock/UUID/free space, single-filesystem contract |
| **Filesystem metadata** | `META-*` | uid/gid, modes, setuid/setgid, symlinks (merged-/usr), hardlinks, device nodes, xattrs/file capabilities, dpkg status DB, NTFS/bind-mount metadata-destruction fingerprint — read **directly from the image with debugfs**, no mount |
| Rootfs sanity | `RFS-*` | `/sbin/init` → systemd, `/etc/fstab` loop-root entry, empty `machine-id`, no `linux-image-*`, no `flash-kernel`/boot hooks, `dpkg --audit` + `dpkg --root` consistency, `apt-get check`, `ldconfig` AnyDesk libs, glibc, no Debian kernel modules tree, sshd enabled, default target |
| Firmware | `FW-*` | transplanted `/lib/firmware` compared file-by-file (path+size+sha256) with the verified 87.4 MB device tree |
| M2 modules | `MOD-*` | 825 modules, SHA-256 vs `m2-module-hashes.txt`, vermagic, `modules.dep` integrity, required-module dependency closure |
| systemd units | `UNT-*` | `systemd-analyze verify`, install symlinks, `Exec*` binaries exist, visible to `systemctl --root` |
| Boot image | `BOOT-*` | Android header v0/v1/v2, M2 `Image.gz` kernel identity, DP-2p DTB identity, custom ramdisk (≠ pmOS ramdisk), cmdline contract, size < `boot_a` partition (100 663 296 B) |
| Wrapped initramfs | `INIT-*` | static simulation: corpus (init/init_2nd/functions/hooks) path references exist, Debian image + storage markers, `switch_root`, **both** the Debian-marker branch and the preserved pmOS fallback branch, diff vs the reference pmOS ramdisk |
| Space/cost/transfer | `SPACE-*`, `COST-*`, `XFER-*` | logical vs allocated size, host-drive reserve, GATE 1 cost/impact statement, host artifact checksums + post-transfer device verification |
| **Storage wrapper (independent)** | `WRAP-*` | `/init.debian` contract: marker/control path, RO/RW code paths, outer-mount preservation branch, strict pre-switch validation matrix, cleanup completeness, shipped-initramfs byte-identity (only `init.debian` added), cmdline (`rdinit=/init.debian` + marker, no contradictory `root=`/`init=`), storage-agent matrix coverage, CASE A/B point-of-no-return docs |
| **Storage wrapper (runtime lab)** | `LAB-*` | tiny privileged arm64 alpine container executing the SHIPPED wrapper on loop fixtures: `LAB-1` RO diagnostic mode (both mounts ro, loops read-only, write blocked, nothing changed), `LAB-2` RW boot mode, `LAB-3` outer `mount --move` failure => fallback without switch_root + cleanup, `LAB-4…LAB-14` one negative fixture per strict precondition, `LAB-15` repeated fallback leaves no state |
| Negative/rehearsal | `NEG-*` | chroot userland smoke test (`sh/ldd/dpkg/apt-get/systemd/systemctl` execute); systemd-as-PID-1/QEMU rehearsal honestly recorded as not attempted |
| Device preflight (optional) | `DP-*` | read-only SSH: kernel release, slot `_a`, battery ≥ 60 %, battery temp ≤ 45 °C, module count, free space |

## Contract file

Everything is driven by [`expected.env`](expected.env) — no expectation is
invented in code. If the storage plan changes the boot contract (cmdline marker,
loop number, fallback branch), edit `expected.env` in the same change and say
why. Empty required lists produce `REVIEW` rows, never a silent PASS.

## Safety

- the Debian image is mounted **read-only**; write-dependent checks (dpkg/apt/
  systemctl enable state, source-unit verification) run in a throw-away overlay
  or a temporary extraction;
- `e2fsck -fn` never writes;
- no device writes, no reboot, no fastboot, no sudo;
- `-DevicePreflight` / `-TransferVerify` only run `ssh` read commands
  (`uname`, `cat /proc/cmdline`, `sha256sum`, `stat`, `df`), fail once and do not
  retry-loop.

## Files

```
expected.env                  reference values + contract (edit deliberately)
Dockerfile.validator          arm64 toolbox image (e2fsprogs, systemd, kmod, zstd, python)
validate-offline.sh           the harness (runs inside the container; self-re-execs)
validate-offline.ps1          Windows wrapper (builds/runs the container)
checks/bootimg_check.py       Android boot header parser + payload verification
checks/module_check.py        vermagic / manifest / dependency-closure checks
checks/image_meta_check.py    debugfs metadata audit of the generated image
checks/initramfs_check.py     wrapped-initramfs static simulation + fallback audit
checks/wrapper_check.py       independent /init.debian storage-wrapper verification (WRAP-*)
wrapper-lab.ps1               tiny privileged arm64 alpine runtime lab (LAB-1…LAB-15)
wrapper-lab-container.sh      the lab workload (shipped wrapper vs loop fixtures)
```
