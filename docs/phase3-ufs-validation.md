# GM1901 controlled UFS validation

Status HARDWARE MOVED FORWARD. The instrumented image pair is no longer
UNTESTED: the G3 image was booted once on 21 November 2026 and met every §11
success condition, including UFS enumeration, six `sd*` disks and the `userdata`
partition. The matched control remains unbooted by design. Two earlier
installed-image boots had failed with the same UFS signature, including one after
an emergency hard reset; that failure-budget review is documented in the
[UFS investigation](phase3-ufs-investigation.md).

Result evidence:
[G3 run RESULT.md](../artifacts/phase3-ufs-g3-run/20261121-001027-b6366336/RESULT.md).

Execution handoff:
[G3 experiment handoff](phase3-ufs-g3-agent-handoff.md).

| Image | SHA-256 | Variable |
| --- | --- | --- |
| `ufs-trace-control.img` | `bce21fc55aea729adc67ae9765d9717da57fede572779a164cb2b100e75cb6d6` | Original UFS DTB. |
| `ufs-trace-g3.img` | `b63663367ca26d1737193e0e1e44190963085a6f30b5d8740dd08f96c4477bab` | `limit-hs-gear = <3>;` on the GM1901 UFS host. |

Both images are 27,566,080 bytes and carry the same `pmos.debug-shell`,
`log_buf_len=16M`, 1 MiB per-CPU trace buffer and four UFS boot events.
Baseline ramdisk and compressed kernel are byte-identical to the installed
boot image. Offline archive inspection found no `/hooks` entries. With the
merged initramfs, `init_2nd.sh` opens the debug shell before
`mount_subpartitions`, root growth and mount. Hardware delivery of the boot
arguments remains UNVERIFIED. [Image manifest](../artifacts/pmos/2026-11-20-ufs/manifest.json)

## Completed baseline capture and test decision

1. **OBSERVED.** A bounded read-only capture was collected from boot ID
   `8adf7e84-e97c-49c3-818a-f5958d14d6db`. It records a hard-reset boot with
   the same UIC/WLUN failure, empty SCSI inventory and missing UFS block disk.
   Raw evidence and hashes are in
   [`artifacts/phase3-ufs-current-boot`](../artifacts/phase3-ufs-current-boot/8adf7e84-e97c-49c3-818a-f5958d14d6db/README.md).
2. **OBSERVED.** The original installed boot and the hard-reset boot are two
   failed hardware results in the same unresolved investigation. Hardware is
   stopped under the project anti-loop rule. No control or G3 image has been
   executed.
3. **REVIEW DECISION.** The next proposed single hypothesis is that the
   standard `limit-hs-gear = <3>` cap prevents the deterministic PA/DL failure.
   If the owner starts a new experiment series, prefer one separately approved
   temporary G3 boot. It supplies early UFS tracing and stops in the pre-mount
   shell. A successful result is strong support for the gear hypothesis, with
   the caveat that the containment/tracing command line also differs from the
   installed baseline. A matched instrumented control gives cleaner
   attribution but is not automatic because it is likely to repeat a known
   failure. Do not run both under one authorization.

## G3 result — 21 November 2026

**OBSERVED.** One owner-authorised temporary `fastboot boot` of
`ufs-trace-g3.img` executed at 10:05:15 local time and ran. The device presented
NCM within 30 s and the pre-mount debug shell answered on TCP 23. Boot ID
`dad4c2c2-c0d2-444f-926c-20e314bcd18a`.

**OBSERVED.** Every §11 success condition was met:

- runtime `limit-hs-gear` = `00 00 00 03`;
- trace gear writes were `PA_TXGEAR`/`PA_RXGEAR` ∈ {1, 3}, two lanes per
  direction, `PA_HSSERIES` = 2 (rate B), `PA_PWRMODE` = `0x11` (Fast Mode both
  directions) — nothing above HS-G3 was ever requested;
- the UFS device identified itself as **SAMSUNG `KLUEG8UHDB-C2D1`** revision
  `0400`, with well-known LUNs `49456`/`49476`/`49488` and six direct-access LUNs;
- `sda` … `sdf` attached as SCSI disks, all with 4096-byte logical blocks;
- `/dev/disk/by-partlabel/userdata -> sda19`, 243,561,607,168 B, identical to
  the recorded `partition-size:userdata`;
- zero `saved_err`, `saved_uic_err`, `pa_err`, `dl_err`, `Device offlined` and
  `async_scan failed` in the capture, and `IS: 0x0` on all 2,782 trace commands;
- `/pmOS_init.log` reached `Entering debug shell` without
  `mount subpartitions`;
- `/proc/mounts` contained only initramfs pseudo-filesystems.

**INFERRED.** The gear-cap hypothesis is supported: the deterministic PA/DL storm
that preceded block enumeration on three previous boots did not occur, and the
storage became usable instead. The result is strong supporting evidence, not
exclusive proof, because this boot also carried the debug-shell command line,
the 16 MiB kernel log, the trace events and different ABL boot arguments.

**UNTESTED.** The matched instrumented control stays unbooted, so the residual
possibility that the command-line or boot-argument differences alone changed the
outcome is not excluded. Gate 3 is not complete: it still requires both SSH
paths, an approved reboot with return to a known system, and the temperature and
battery trend over time.

**NOT DONE.** No `pmos_continue_boot`, mount, `fsck`, resize or partition write.
UFS enumeration was proven read-only. Mounting the installed rootfs is the next
separate, write-capable decision.

## Rootfs result — same day

**OBSERVED.** The owner authorised continuing the boot. `pmos_continue_boot` was
read first and found to be a flag only; the initramfs then mounted the inner
partitions, repaired the inner GPT, resized ext4 and switched root.

- `pmOS_boot` ext2 UUID `2c7390a1-0a2c-45ac-a723-457f7fd3dd65`, 480 MiB;
- `pmOS_root` ext4 UUID **`1068bfc7-40ba-43ec-89d3-d3be21571a70`**, resized to
  227 GiB, mounted read-write as `/`;
- `hostname gm1901`, SSH reachable as `pmos` on `172.16.42.1:22` over NCM;
- UFS I/O: 32 MiB raw read at 305 MB/s, 16 MiB write at 208 MB/s, and a
  cache-dropped re-read matched the written sha256 — **no silent write loss**;
- no I/O, UFS, SCSI or ext4 error in `dmesg`; CPU 39.6–43.8 °C, PMIC ≤ 41.2 °C,
  battery 24.0 °C at 72 %.

**CONSEQUENCE.** The rootfs was reached only because the gear cap came from the
temporary RAM image. `boot_a` still holds the non-capped image, so a reboot
returns to the failing configuration. Gate 3 therefore still cannot close: it
needs a production boot image with `limit-hs-gear = <3>` and no debug shell,
written to `boot_a`, then an approved reboot returning to a known system. Wi-Fi
SSH is a separate workstream because the port's Wi-Fi firmware was deliberately
not configured during the build.

## Production image — persisted and proven

**OBSERVED.** `tools/phase3/build_ufs_production.py` produced
`ufs-production-g3.img` (27,566,080 B,
`f94d801f8e17f26ff062041ab4ce4246fdb2c600e5ed5f09db18ef64ae324442`) with the
installed kernel and initramfs, the installed command line byte-for-byte, and one
added device-tree property. FDT diff against the baseline tree: exactly one extra
property, zero other differences.

**OBSERVED.** Written to `boot_a` (`/dev/sde11`, 100,663,296 B) with
`dd conv=fsync`; read-back hash matched. The pre-write content hashed to the
rollback image, which is staged on the device as
`/home/pmos/boot_a-rollback.img`.

**OBSERVED.** The phone now boots standalone: reboot at 10:26:09, SSH answering
at 10:26:30, new boot ID `a9c0383a-3239-444e-8217-cf8f4ed755f2`, runtime
`limit-hs-gear` `00 00 00 03`, `/` on `/dev/loop0p2` rw with 208 G free, UFS
`SAMSUNG KLUEG8UHDB-C2D1` enumerated, and zero PA/DL/offline/I-O error markers.

**INFERRED.** The UFS defect is closed for this unit with a persistent
configuration. Gate 3 remains open on one requirement only: the second SSH path.
There is no `wlan0`, because the build deliberately omitted the port's Wi-Fi
firmware. Everything storage-related in Gate 3 is satisfied.

## Owner-operated test and rollback

Each boot attempt requires an individual owner decision. Work in the owner's
interactive terminal. Before showing a disruptive command, verify fastboot
serial `37d5a1f7`, active slot `a`, erased A overlay state from the authorized
install receipt, fresh battery reading, image hash and ability to return to
fastboot by hardware keys. Existing `boot_a` rollback image SHA-256 is
`220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9`.
If bootloader checks become unreliable, stop for recovery review.

The currently proposed image is
`C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-ufs\ufs-trace-g3.img`,
27,566,080 bytes, SHA-256
`b63663367ca26d1737193e0e1e44190963085a6f30b5d8740dd08f96c4477bab`.
Its effect is one volatile boot attempt. It does not by itself flash a
partition. It runs in the existing slot A environment and stops before
`mount_subpartitions`. Recovery is owner-operated return to fastboot by the
documented hardware keys, followed by a separately authorized boot of the
installed slot A image. A fresh battery reading is intentionally not recorded
here; it must be obtained immediately before a separately approved attempt.

Temporary boot candidate command for a separately approved attempt, with the
file resolved to its absolute path and checked against the table:

```powershell
fastboot -s 37d5a1f7 boot <absolute path to the one approved image>
```

This would transfer and execute the image for one boot in the slot A
environment. Acceptance of the v0 image and execution via this ABL path are
UNVERIFIED. Previous Phase 2 boot results predate the erased A overlay.
Stop on loader rejection, missing identity, a boot loop, Qualcomm crashdump
mode, weak or unstable power, missing log access or an unexpected block
write. USB loss alone gives no kernel outcome. Record the live USB, display
and fastboot evidence. Recovery from a temporary image uses the documented
owner-operated return to the installed slot A image. Any shutdown, reboot
or explicit recovery action requires its own authorization. If the temporary
boot path is unavailable, stop and present the `boot_a` write and rollback
decision to the owner. Flashing needs exact candidate and rollback hashes,
fresh fastboot checks and separate written authorization. Do not reuse
`userdata`, `dtbo_a` or slot B flash commands from the install plan.
[Android recovery plan](phase3-android-restore-plan.md)

## Capture and evaluate

Use a direct USB link. The last known NCM addresses were host `172.16.42.2`
and target `172.16.42.1`. Capture whole replies to separate host-side files
using a session transcript with a deadline. The debug shell has no login
authentication. Keep it on the direct USB link. Use a new evidence directory
per boot with boot hash, timestamp, serial and observed slot.

```sh
uname -r
cat /proc/sys/kernel/random/boot_id
cat /proc/uptime
cat /proc/cmdline
cat /proc/device-tree/model
dmesg
cat /pmOS_init.log
cat /proc/partitions
cat /proc/mounts
ls -ld /sys/class/scsi_host/* /sys/class/scsi_device/*
ls -l /dev/sd* /dev/disk/by-partlabel/userdata
```

With an instrumented image, save the full tracing snapshot immediately from
`/sys/kernel/tracing/trace` or the existing debugfs tracefs alias
`/sys/kernel/debug/tracing/trace`. Use `trace`, which is finite.
If neither alias is mounted, review the transient tracefs mount separately.
Check that `dmesg` starts at kernel bring-up and that the UFS trace contains
the first link-startup request and completion. A wrapped or missing buffer
limits attribution. Export the full files before any reboot. Avoid UFS
descriptors, flags, runtime PM and register attributes. The historical
`PMOS_LOGS` dump is also useful if the actual failure path publishes it.

Decode `PA_TXGEAR=0x1568`, `PA_RXGEAR=0x1583`, `PA_HSSERIES=0x156a`,
`PA_PWRMODE=0x1571` and active TX/RX lane attributes `0x1560` and
`0x1580` from UIC requests, together with their completions. Align the
first failing command with UIC errors and distinguish PWM setup, HS power
transition, WLUN INQUIRY and later block enumeration. Confirm the G3 cap
from the runtime DT property and successful UIC transitions. Successful
enumeration requires a physical-device LUN, an `sd*` block disk and a
`userdata` partition identified by its partition label or udev link. An
active HBA or USB NCM alone is insufficient.

The narrow pass is that the control reproduces the original failure with G4
and the candidate completes LUN enumeration at no more than G3, retains
`userdata`, and has no repeating PA/DL recovery or SCSI timeouts during
capture. If G3 is already used by the control, or if the same fault precedes
any HS transition, use the earlier trace boundary to decide whether to
inspect bootstrap PHY programming, rails, reset or interrupt completion.
New analysis follows a failure. No automatic variant follows it.

## Rootfs validation decision

Stop in the pre-mount shell during the UFS experiment. Continuing with
`pmos_continue_boot` lets the saved initramfs create a loop over `userdata`,
update its inner GPT and resize ext4 if needed, and mount the installed
system. A known-good UFS capture and separate owner approval for these writes
are required before continuing, even when the image was loaded to RAM.
The OnePlus 7 Pro report documents silent write loss at G4. Preserve the
original combined image and confirm whether existing on-device content needs
read-only verification before approving a write-capable boot.
After approval, capture the initramfs transition and the root mount from
`/proc/mounts`, `df -h /`, live partition inventory and SSH login over NCM.
The expected ext4 root UUID is `1068bfc7-40ba-43ec-89d3-d3be21571a70`.
If UFS now enumerates but pmOS still cannot find the nested partitions,
inspect the observed logical sector size and the inner GPT against the
preverified 4096-byte-sector image before any repair.
[Existing rootfs verification](phase3-boot-path-verification.md)

## Reproduce offline

Use the existing `pmos-build:2026-11-20` image
(`sha256:5f62502973023b22d47e38db4e682724853c7e4e0e8f437d923691f8d58dcaae`)
with no USB or network passthrough and `pmos-data` mounted read-only
at `/e`. Copy in `tools/phase3/build_ufs_gear_pair.py`,
`tools/fdt_overlay_sim.py` and the original boot image, preserving the
`tools` directory layout. The command takes paths inside the container:

```sh
cd /e/ksrc-full/scripts/dtc
gcc -shared -fPIC -O2 -Ilibfdt libfdt/*.c -o /tmp/libfdt.so
python3 /tmp/tools/phase3/build_ufs_gear_pair.py /tmp/boot.img /tmp/libfdt.so /tmp/ufs
python3 /tmp/tools/phase3/build_ufs_gear_pair.py /tmp/boot.img /tmp/libfdt.so /tmp/ufs-repeat
diff -rq /tmp/ufs /tmp/ufs-repeat
```

Compare the generated manifest and SHA-256 values after copying the output
to the host. This work uses the existing AOSP header v0 layout and recalculates
the legacy SHA-1 boot image ID. It creates no AVB footer. The installed
baseline likewise has no boot-image trailer. Runtime ABL acceptance is a
separate outcome.
