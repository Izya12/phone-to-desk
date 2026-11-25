# GM1901 UFS G3 experiment handoff

Prepared 21 November 2026 for a different execution agent. This document is
an execution handoff, not authorization to touch the device.

## 1. Objective and present state

Target device: OnePlus 7 GM1901, board `guacamoleb`, verified USB serial
`37d5a1f7`. The project is in Phase 3 with Gate 3 open.

The upstream-style installation already changed the device:

- `userdata` contains the postmarketOS combined image;
- `boot_a` contains the installed postmarketOS boot image;
- `dtbo_a` is erased;
- slot A is active;
- slot B boot components are preserved, but Android cannot be assumed usable
  because `userdata` is shared and was replaced.

Two installed-image boots failed before UFS block enumeration. The second
boot followed an emergency hard reset and reproduced the first failure almost
exactly. Both boots reached an active UFS link and then showed PA/DL errors,
an uncompleted UFS Device WLUN INQUIRY, device offlining and async scan `-19`.
No `sd*` disk appeared. This exhausted the two-failure budget for the original
investigation. The evidence review selected one new hypothesis:

> Limiting the GM1901 UFS host to HS-G3 prevents the deterministic PA/DL
> recovery storm seen with the uncapped board description.

The next proposed action is one temporary boot of the already built,
instrumented G3 image. It must stop in the pre-mount initramfs shell. It must
not mount, resize, repair or write the internal UFS device.

Read these files before interacting with the phone:

1. `AGENTS.md`
2. `ONEPLUS7-LINUX-PLAN.md`, especially current status and Gate 3
3. `docs/phase3-ufs-investigation.md`
4. `docs/phase3-ufs-validation.md`
5. `docs/phase3-android-restore-plan.md`
6. `docs/bringup-journal.md`, latest UFS entries

## 2. Authority and non-negotiable safety rules

The request to prepare this handoff is **not** permission to boot, reboot,
power-cycle, shut down, flash, erase, change slots or continue the initramfs.

The device owner controls the USB connection and executes every disruptive
command or physical boot action in a separate interactive terminal after the
agent presents:

- the exact operation and command;
- its expected effect;
- serial and board identity;
- active slot;
- image path, size and SHA-256;
- a fresh battery reading;
- the recovery path;
- the observation and stop conditions.

Authorization covers only the named operation. If the phone is not already in
fastboot, entering fastboot is a separate owner-controlled action. The later
`fastboot boot` is another separately confirmed action. A recovery reboot or
physical reset after the experiment also needs a new owner decision.

Never issue any of the following during this experiment:

- `fastboot flash`, `fastboot erase`, `fastboot set_active`, `fastboot format`;
- `adb reboot`, a Telnet `reboot`, `poweroff` or `shutdown`;
- `pmos_continue_boot`;
- `mount`, `fsck`, `mkfs`, `resize2fs`, `parted`, `losetup` or `blkid` against
  internal storage;
- SCSI rescan, UFS unbind/bind, runtime-PM control or UFS register writes;
- reads from UFS descriptor/flag sysfs attributes.

The last prohibition is important. On the first failed boot, reading
`1d84000.ufshc/device_descriptor/*` after the device was offlined caused a NULL
pointer kernel oops. Reading `flags/device_init` and attempting driver unbind
also left the boot unusable. Do not repeat those operations.

Do not run a matched control automatically. Do not build `vN+1` after a
failure. Do not turn a rejected temporary boot into a `boot_a` flash. Any such
choice starts a new risk review and requires separate explicit authorization.

## 3. Fixed artifacts

Use these exact existing files. Do not rebuild or modify them before the test.

| Role | Absolute path | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| Proposed G3 image | `C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-ufs\ufs-trace-g3.img` | 27,566,080 | `b63663367ca26d1737193e0e1e44190963085a6f30b5d8740dd08f96c4477bab` |
| Matched control, do not boot automatically | `C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-ufs\ufs-trace-control.img` | 27,566,080 | `bce21fc55aea729adc67ae9765d9717da57fede572779a164cb2b100e75cb6d6` |
| Installed slot-A rollback image | `C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-upstream\boot.img` | 27,566,080 | `220cb07f3c03892158f0cdaa82a2156945d5f3f084f9140d8659433cdf34ffa9` |

The candidate uses the installed compressed kernel and initramfs. Its board
DTB adds only `limit-hs-gear = <3>` at
`/soc@0/ufshc@1d84000`. Its command line also enables the pre-mount debug shell,
a 16 MiB kernel log and these UFS trace events:

- `ufs:ufshcd_init`
- `ufs:ufshcd_uic_command`
- `ufs:ufshcd_command`
- `ufs:ufshcd_upiu`

Because the safe-stop and trace arguments differ from the two historical
boots, a successful G3 result is strong supporting evidence, not exclusive
proof that gear alone is causal.

## 4. Stage A: host-only verification

This stage is safe and may be completed without owner boot authorization. Use
PowerShell from `C:\AI\phone-to-desk`.

```powershell
$ErrorActionPreference = 'Stop'
$workspace = 'C:\AI\phone-to-desk'
$candidate = Join-Path $workspace 'artifacts\pmos\2026-11-20-ufs\ufs-trace-g3.img'
$expected = 'B63663367CA26D1737193E0E1E44190963085A6F30B5D8740DD08F96C4477BAB'
$item = Get-Item -LiteralPath $candidate
$digest = Get-FileHash -Algorithm SHA256 -LiteralPath $candidate
$item | Select-Object FullName,Length,LastWriteTime
$digest
if ($item.Length -ne 27566080) { throw 'Unexpected candidate size' }
if ($digest.Hash -ne $expected) { throw 'Candidate SHA-256 mismatch' }
```

Also inspect the manifest and verify that it still names the same candidate:

```powershell
Get-Content -Raw -LiteralPath 'C:\AI\phone-to-desk\artifacts\pmos\2026-11-20-ufs\manifest.json'
```

Create a new host evidence directory only after the digest passes. Use a local
timestamp and the candidate hash prefix. Do not reuse or overwrite an older
directory.

```powershell
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$evidence = Join-Path $workspace "artifacts\phase3-ufs-g3-run\$stamp-b6366336"
New-Item -ItemType Directory -Path $evidence | Out-Null
```

Save the verified path, length, digest, agent identity and local time in that
directory. Use `apply_patch` for a durable Markdown result file. Ordinary
command transcripts may be written by the capture commands themselves.

## 5. Stage B: exclusive-access check

Only one agent or terminal may communicate with the phone. Check for active
ADB, fastboot, PuTTY/plink, Telnet, DeepSeek Harness or other device sessions.
Do not kill another process automatically.

Useful bounded host checks:

```powershell
Get-Process adb,fastboot,plink,putty -ErrorAction SilentlyContinue |
    Select-Object Id,ProcessName,StartTime,Path

Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue |
    Where-Object { $_.RemoteAddress -eq '172.16.42.1' } |
    Select-Object LocalAddress,LocalPort,RemoteAddress,RemotePort,OwningProcess
```

If another agent has a live device connection or an unresolved operation,
stop and coordinate. A stale process with no child process and no device
connection is not by itself proof of conflict, but document how exclusivity
was established.

## 6. Stage C: obtain the two owner decisions

First determine the currently visible state using host-only observation. USB
NCM at `172.16.42.1:23` means the old initramfs is still running. A fastboot
interface means the device is already at the bootloader. USB disappearance is
not proof of any state.

If the phone is not in fastboot, tell the owner exactly why fastboot is needed
and ask the owner to enter it using the documented hardware-key path. Do not
send a reboot command. Treat this as the first disruptive decision.

Once fastboot is visibly present, perform only the read-only preflight in the
next section. Then present the complete candidate brief and obtain a second,
explicit decision for **one** temporary boot. A suitable authorization is:

> I authorize one temporary `fastboot boot` of the verified
> `ufs-trace-g3.img` on serial `37d5a1f7`, with no flash, erase or slot change,
> and with execution stopped in the pre-mount debug shell.

Do not infer this authorization from “continue”, from this handoff, or from an
authorization for entering fastboot.

## 7. Stage D: read-only fastboot preflight

Resolve the installed platform tools and verify that exactly the intended
serial is present:

```powershell
$fb = Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\fastboot.exe'
$id = '37d5a1f7'
if (-not (Test-Path -LiteralPath $fb -PathType Leaf)) { throw 'fastboot.exe missing' }
& $fb devices
```

Stop if the serial is absent, duplicated or different. Then capture each query
separately into the evidence directory:

```powershell
& $fb -s $id getvar serialno 2>&1
& $fb -s $id getvar product 2>&1
& $fb -s $id getvar current-slot 2>&1
& $fb -s $id getvar slot-count 2>&1
& $fb -s $id getvar unlocked 2>&1
& $fb -s $id getvar secure 2>&1
& $fb -s $id getvar battery-voltage 2>&1
& $fb -s $id getvar battery-soc-ok 2>&1
& $fb -s $id getvar partition-size:boot_a 2>&1
```

Required values:

- serial `37d5a1f7`;
- product `msmnile`;
- current slot `a`;
- slot count `2`;
- unlocked `yes`;
- secure `yes` is the known baseline;
- `battery-soc-ok: yes`;
- battery voltage at least 4200 mV, matching the installation safety gate;
- `boot_a` size `0x6000000`.

If any required value is absent or different, stop. Do not repair state, change
slots or improvise. If the battery is below the gate, leave recovery/charging
to an owner decision in a known state.

Immediately recompute the candidate hash after the fastboot queries. The hash
used in the owner brief must be the fresh value, not a copied earlier result.

Before the owner runs the boot command, state all of the following in one
message:

- operation: one volatile `fastboot boot`;
- target serial: `37d5a1f7`;
- active slot: A;
- image absolute path, 27,566,080-byte size and fresh SHA-256;
- effect: transfer and attempt to execute an image in RAM, without writing a
  partition;
- expected result: NCM plus pre-mount debug shell, with no rootfs continuation;
- known uncertainty: ABL acceptance of this v0 temporary image is unverified;
- recovery: hardware keys back to fastboot, then a separately authorized boot
  of the unchanged installed slot-A image;
- stop conditions from Section 9.

## 8. Stage E: one owner-executed temporary boot

After the explicit boot authorization, show this exact command. The owner must
run it in the dedicated interactive terminal. Preserve stdout and stderr.

```powershell
& $fb -s $id boot $candidate
```

This is the only disruptive command authorized by the G3 decision. Do not wrap
it in a script that can issue retries or recovery commands. Do not run it a
second time, even if the first result is ambiguous.

Record the exact host time of `Sending`, `Booting`, `OKAY` or `FAILED` lines.
`Booting OKAY` proves only that fastboot accepted the request. It does not prove
kernel execution.

## 9. Stage F: bounded observation

Observe for up to three minutes, sampling rather than blocking for a long
period. Keep the owner informed at least once per minute. Record:

- fastboot interface present or removed;
- NCM adapter appearance and host IPv4 address;
- USB mass-storage appearance;
- phone display state and any owner photo;
- ping to `172.16.42.1`;
- TCP 23 and TCP 22 reachability.

Useful read-only host commands:

```powershell
Get-PnpDevice -PresentOnly |
    Where-Object { $_.InstanceId -match 'VID_18D1|VID_22D9' } |
    Select-Object Status,Class,FriendlyName,InstanceId

Get-NetAdapter | Select-Object Name,InterfaceDescription,Status,MacAddress
Get-NetIPAddress -AddressFamily IPv4 |
    Where-Object { $_.IPAddress -like '172.16.42.*' } |
    Select-Object InterfaceAlias,IPAddress,PrefixLength

Test-Connection -TargetName 172.16.42.1 -Count 1
Test-NetConnection 172.16.42.1 -Port 23 -InformationLevel Detailed
Test-NetConnection 172.16.42.1 -Port 22 -InformationLevel Detailed
```

Stop the experiment and report without another device command when any of
these occurs:

- wrong or missing identity;
- candidate hash changes;
- weak or unstable power;
- fastboot reports rejection or failure;
- the phone remains in fastboot after the observation window;
- Qualcomm crashdump, boot loop or an unexpected display state;
- USB disappears without a positive kernel/NCM signal;
- NCM appears but no bounded diagnostic path is available;
- any evidence of an unexpected internal-storage write;
- another agent or terminal starts accessing the phone.

If recovery is required, present the observed state and request a new owner
decision. Do not send `fastboot reboot`, reboot from Telnet or instruct a power
cycle under the original boot authorization.

## 10. Stage G: read-only capture from the debug shell

Proceed only if NCM and TCP 23 are reachable. The shell is unauthenticated, so
keep the phone on the direct USB link. Use the existing bounded runner and the
provided safe command list:

```powershell
$cmdFile = Join-Path $workspace 'tools\phase3\ufs-g3-readonly-commands.txt'
$capture = Join-Path $evidence 'g3-readonly-capture.txt'
& (Join-Path $workspace 'tools\phase3\telnet-run.ps1') `
    -CmdFile $cmdFile `
    -OutFile $capture `
    -HostIP '172.16.42.1' `
    -Port 23 `
    -PerCommandTimeoutMs 20000
Get-FileHash -Algorithm SHA256 -LiteralPath $capture
```

The safe list records identity, runtime DT gear property, block/SCSI inventory,
mounts, trace size, initramfs log and full dmesg. It does not read UFS
descriptors or block contents.

Immediately inspect the capture for these markers:

```powershell
rg -n "__IDENTITY__|__G3_PROPERTY__|__BLOCKS__|__SCSI__|__TRACE_META__|limit-hs-gear|saved_err|saved_uic_err|pa_err|dl_err|Device offlined|async_scan failed|failed to mount" $capture
```

The runtime DT property must print the bytes `00 00 00 03`. If it is absent or
different, classify the experiment as invalid and stop.

### Full trace capture

The first transcript prints the trace path and `wc -l -c` result but not the
full trace. Capture the trace before any reboot. Use read-only Telnet commands
and split the output into bounded line ranges. Do not use a single unbounded
read if the trace exceeds about 3 MiB.

For each range, create a one-command host file and invoke `telnet-run.ps1` to a
new output file. Example for the first 4,000 lines:

```sh
trace=/sys/kernel/tracing/trace
[ -r "$trace" ] || trace=/sys/kernel/debug/tracing/trace
sed -n '1,4000p' "$trace"
```

Continue with `4001,8000`, `8001,12000` and so on until the line count reported
by `__TRACE_META__` is covered. Use a distinct host file for every range and
hash every result. Do not clear, pause or modify tracing. If neither trace path
is readable, record that limitation and stop analysis after the other capture.
Do not mount tracefs during the hardware experiment without a separate review.

Also copy an automatically exported `PMOS_LOGS` volume to a new subdirectory if
it appears. Copy from the volume to the host only. Never write to that volume.
Hash every copied file and preserve the original filenames.

## 11. Evaluation matrix

Do not classify a pass from USB, an active UFS host or a DT property alone.

### G3 success, strong support for the hypothesis

All of these are required:

- runtime `limit-hs-gear` is exactly big-endian value 3;
- trace shows TX and RX HS gear no greater than 3;
- at least one physical SCSI device enumerates;
- an `sd*` block disk appears;
- the `userdata` partition is visible by inventory or partition label;
- no repeating PA/DL recovery storm occurs after negotiation;
- no SCSI timeout, device offlining or async scan `-19` occurs during capture;
- the initramfs remains in the pre-mount debug shell;
- no internal filesystem is mounted or modified.

Even on success, do not run `pmos_continue_boot`. That command may create a
loop device over `userdata`, update the inner GPT, resize ext4 and mount the
installed rootfs. It is a new write-capable experiment and needs a separate
owner decision after the read-only evidence is reviewed.

### G3 failure, hypothesis weakened or refuted

If value 3 is present, trace confirms G3, and the same PA/DL/WLUN failure
occurs, mark the G3 hypothesis **FAILED on this unit**. Stop all hardware work.
The next offline review should examine the first failing trace boundary and
rank PHY bootstrap/calibration, rails/reference-clock/reset, DMA/IOMMU and
completion handling. Do not create or boot another image automatically.

### Invalid or inconclusive

- missing G3 runtime property: invalid image execution or selection;
- `fastboot boot` rejected or phone stays in fastboot: transport/ABL
  inconclusive, not a UFS result;
- USB disappearance alone: inconclusive;
- G3 property present but trace missing: partial result, insufficient for gear
  attribution;
- UFS host active without SCSI/block enumeration: failure, not success;
- UFS enumerates but errors continue: failure, and do not read or mount data.

## 12. Evidence and reporting requirements

Keep raw transcripts separate from interpretation. The result directory must
contain, when applicable:

- candidate preflight path, size and fresh hash;
- exclusive-access check;
- owner authorization text;
- fastboot identity, slot and battery replies;
- exact boot command transcript and host timestamp;
- USB/PnP/network observation timeline;
- owner photo manifest if photos exist;
- read-only shell capture;
- trace chunks;
- copied `PMOS_LOGS` files;
- SHA-256 list for every evidence file;
- `RESULT.md` with labels OBSERVED, UPSTREAM, INFERRED, UNTESTED or FAILED.

Update these durable files after the result:

1. `docs/phase3-ufs-investigation.md`
2. `docs/phase3-ufs-validation.md`
3. `docs/bringup-journal.md`
4. `ONEPLUS7-LINUX-PLAN.md` current status

The user-facing report must be short and in Russian, with links to the result
document and raw evidence. Technical documentation remains in English.

## 13. Stop-state handoff

At the end of the capture, leave the phone exactly where the evidence was
collected unless the owner separately authorizes a recovery action. State:

- current USB and display state;
- whether fastboot, NCM or debug shell is reachable;
- whether UFS enumerated;
- whether internal storage remained unmounted;
- whether any recovery action is required;
- the exact next decision, without executing it.

No phase or gate may be marked complete without the physical evidence required
by the project plan.
