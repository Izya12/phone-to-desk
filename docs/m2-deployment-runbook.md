# M2 DP-2p controlled deployment runbook (GATE A–E)

Status: **prepared, NOT authorized and NOT executed.** Flashing and rebooting
each require a separate explicit owner authorization. This document is the
execution checklist for the single controlled M2 test approved in principle by
the owner (2026-11-22).

Baseline facts: see `docs/m2-preflight-review.md`; evidence in
`artifacts/m2-preflight/`; device snapshots and preflight results in
`artifacts/m2-preflight/device-preflight3-20261122.clean.txt` and
`artifacts/m2-preflight/gate-a-preflight-20261122.txt`.

Images/roles:

| Role | File | SHA-256 |
|---|---|---|
| M2 candidate (GATE A target) | `build/m2-dp2p/boot-m2-dp2p.img` | `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95` |
| Primary rollback (DP-2p) | `build/matched/boot-dp2p-btf.img` | `45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2` |
| Secondary rollback (Candidate B) | `artifacts/internal-display/panel/boot-panel-btf.img` | `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263` |
| Last-resort rollback (Stage A) | `artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img` | `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` |

Host tools: `$pt = "$env:LOCALAPPDATA\Android\Sdk\platform-tools"`;
`fastboot.exe` there. Device serial **`37d5a1f7`**, slot **A**, `boot_a` =
100 663 296 B (`0x6000000`).

Hard rules

* One write, one boot. No automatic retry, no `vN+1`, no second boot experiment.
* Slot B is never touched; no `set_active`; no `_b` partition; no repartition.
* Stop immediately on kernel panic, failed rootfs mount, module incompatibility,
  or loss of **all** recovery connections.
* Never put credentials, SSH keys or passwords into artifacts. Capture scripts
  only reference the existing `.sshwork/id_ed25519` path.

---

## 0. Preflight (read-only) — immediately before GATE A

```powershell
cd C:\AI\phone-to-desk
powershell -ExecutionPolicy Bypass -File tools\m2\preflight-gate.ps1
```

Must print `RESULT: READY for GATE A (all checks pass)`. It verifies: Wi-Fi
and USB SSH, **battery ≥ 60 % (owner policy 2026-11-22), charger online, a 10 s
capacity trend, stable battery voltage and safe temperature**, serial,
model/board, slot A, running DP-2p kernel, DP controller `okay`, UFS HS-G3,
`boot_a` size, all 14 protected-artifact hashes, and SSH peers. Any FAIL → stop.

**Battery policy (owner update, 2026-11-22):**

* Minimum capacity for controlled hardware operations: **≥ 60 %** (was 80 %).
* Verify the battery level **immediately before flashing**, not only at session
  start; the preflight above is re-run right before GATE A.
* Confirm **stable voltage** and **safe battery temperature**
  (plausible/safe window 10–45 °C; stop above 45 °C).
* Prefer an **active charging connection** during preparation.
* **STOP** if capacity drops below 60 %, voltage becomes unstable (a drop
  > 150 mV in the 10 s sample, or < 3.3 V) or temperature leaves the safe range.


Additionally owner-confirmed (not automatable): owner physically present; the
phone is on a **direct USB cable to the PC** (observed: host `UsbNcm Host Device
#2` @ 172.16.42.2, phone `usb0` @ 172.16.42.1, USB SSH works; no dock attached);
and the root pstore read in §1 is done.

## 1. Crash diagnostics (before GATE A)

1. **Preserve existing pstore/ramoops records.** Two supported paths:

   **(A) Preferred — restricted helper (approved and INSTALLED 2026-11-22 15:41;
   see `docs/sudo-diagnostics-policy.md` §11). Read-only, no password,
   hash-verified:**

   ```powershell
   cd C:\AI\phone-to-desk
   powershell -ExecutionPolicy Bypass -File tools\m2\collect-pstore.ps1
   ```

   It runs `sudo -n /usr/local/sbin/pstore-export-ro`, saves a timestamped
   capture under `artifacts\m2-validation\`, verifies every record's size and
   SHA-256, and extracts the decoded binary records byte-exactly. Do not treat
   the helper installation as flash authorization; it is a separate decision.

   **(B) Fallback — interactive root capture (owner):**

   ```powershell
   cd C:\AI\phone-to-desk
   type tools\m2\root-pstore-capture.sh | ssh -t -i .sshwork\id_ed25519 `
     -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.displayport `
     pmos@10.187.1.109 "sudo sh -s" > artifacts\m2-validation\pstore-before.txt
   ```

   The script only lists/reads (`ls`, `sha256sum`, `head`, `tail`) and does not
   delete or clear anything. If the owner declines or sudo is unavailable, record
   that pstore was not readable and continue only if the owner accepts the loss
   of any pre-existing crash record.

2. **Start host-side capture (two PowerShell windows, leave running through
   GATE B/GATE C):**

   ```powershell
   powershell -ExecutionPolicy Bypass -File tools\m2\capture-dmesg.ps1 `
     -OutFile artifacts\m2-validation\dmesg-stream.log
   powershell -ExecutionPolicy Bypass -File tools\m2\capture-heartbeat.ps1 `
     -OutFile artifacts\m2-validation\heartbeat.log
   ```

   Both are read-only, UTC-timestamp every line, retry through connection loss,
   and detect a reboot (`=== NEW BOOT … ===`) by boot_id/line-count reset. The
   heartbeat records boot_id, uptime, capacity/status/voltage/temp, CPU thermal,
   wlan state, DSI DPMS and DP-1 status every 5 s; unreachable probes are logged
   as `HEARTBEAT_UNREACHABLE`.

3. Record ramoops registration/reserved memory (already captured in the
   preflight snapshot): `pstore: Registered ramoops as persistent store backend`,
   `ramoops: using 0x400000@0xa9800000, ecc: 0`, reserved-memory node
   `ramoops@a9800000` (4 MiB, `record-size=0x40000`, `console-size=0x40000`,
   `pmsg-size=0x200000`).

Note: the display freeze remains **unexplained**; M2 does not fix it. M2
changes only the kernel release string and removes the BTF-mismatch workaround;
display code, config and DTB are identical to DP-2p.

## 2. GATE A — one authorized flash to `boot_a`

> **EXECUTED 2026-11-22 15:58 local (10:58:49Z): one flash, exit 0.** Pre-check
> passed (`37d5a1f7`, slot `a`, `partition-size:boot_a: 0x6000000`,
> `product: msmnile`, `unlocked: yes`, `battery-voltage: 4266` mV, image
> `f92c067e…`, rollback `45055780…`). Command
> `fastboot -s 37d5a1f7 flash boot_a build\m2-dp2p\boot-m2-dp2p.img` →
> `Sending OKAY 0.690 s`, `Writing OKAY 0.145 s`, total 0.867 s. Post-state:
> still fastboot, `current-slot: a`, size unchanged. Evidence:
> `artifacts/m2-validation/gate-a-flash-20261122.txt`,
> `gate-a-postcheck-20261122.txt`. **GATE B not authorized.**

Requires: separate owner authorization for this exact write.

1. Owner powers the phone into fastboot (Volume-Down + Power; ABL fastboot).
2. Re-verify link and identity (read-only):

   ```powershell
   & "$pt\fastboot.exe" devices
   # expect: 37d5a1f7   fastboot
   & "$pt\fastboot.exe" -s 37d5a1f7 getvar serialno
   & "$pt\fastboot.exe" -s 37d5a1f7 getvar product
   & "$pt\fastboot.exe" -s 37d5a1f7 getvar current-slot
   & "$pt\fastboot.exe" -s 37d5a1f7 getvar partition-size:boot_a
   & "$pt\fastboot.exe" -s 37d5a1f7 getvar max-download-size
   & "$pt\fastboot.exe" -s 37d5a1f7 getvar battery-voltage
   ```

   Expected: `37d5a1f7`, `msmnile`, `a`, `0x6000000`, `0x30000000`; battery
   voltage consistent with the pre-Linux reading. If getvars return
   `GetVar Variable Not found` (degraded fastboot session), run
   `fastboot reboot-bootloader` once and re-query.
3. Re-hash the image on the host:

   ```powershell
   (Get-FileHash build\m2-dp2p\boot-m2-dp2p.img -Algorithm SHA256).Hash.ToLower()
   # must equal f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95
   ```
4. Single write (only after a **fresh** battery check in the bootloader:
   capacity ≥ 60 %, voltage stable, temperature safe; abort otherwise):

   ```powershell
   & "$pt\fastboot.exe" -s 37d5a1f7 flash boot_a build\m2-dp2p\boot-m2-dp2p.img
   ```

   Expected: `Sending 'boot_a' … OKAY`, `Writing 'boot_a' … OKAY`, RC 0.
   Any other result → **STOP**, do not retry. Save the transcript to
   `artifacts/m2-validation/gate-a-flash.log`.

GATE A exit criterion: exactly one successful write, no read-back attempt, no
other partition touched.

## 3. GATE B — separately authorized reboot

Requires: separate owner authorization for the reboot.

```powershell
& "$pt\fastboot.exe" -s 37d5a1f7 reboot
```

Expect fastboot `Rebooting OKAY`, RC 0. Do not hold the power key. Start the
GATE C clock; do not reflash on a slow boot — wait for the bounded checks.

## 4. GATE C — core validation (new kernel, rootfs, modules, recovery, Wi-Fi, BT)

Prefer USB first (`usb0` 172.16.42.1), then Wi-Fi (10.187.1.109):

```powershell
$sshU = 'ssh -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.usb -o BatchMode=yes pmos@172.16.42.1'
$sshW = 'ssh -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes -o UserKnownHostsFile=.sshwork\known_hosts.displayport -o BatchMode=yes pmos@10.187.1.109'
```

Required checks (all must pass):

1. New boot ID (different from `82a129c6…`); rootfs mounted `/dev/loop0p2` on `/`.
2. `uname -r` = **`7.0.0-sm8150-panel`**; `/proc/version` banner `#5 …`.
3. `/lib/modules/7.0.0-sm8150-panel`: 825 `.ko.zst`, `modules.dep`/`.dep.bin`
   present; `modinfo -F vermagic` of `ath10k_snoc`/`btqca`/`hid-generic` =
   `7.0.0-sm8150-panel SMP preempt mod_unload aarch64`.
4. Essential modules load, `/proc/modules` grows to the expected set:
   `ath10k_snoc`, `ath10k_core`, `mac80211`, `cfg80211`, `btqca`, `hci_uart`,
   `bluetooth`, `hid-generic`, `usbhid`, `evdev`, `uinput`, `typec_displayport`,
   `qcom-wdt`.
5. `dmesg` has **no** `BTF:`, `failed to validate module`, `Unknown symbol`,
   `disagrees about version`. (`missing module BTF`/`BTF mismatch detected`
   messages must also be absent — M2 is the single-build pair.)
6. Wi-Fi SSH works; `wlan0` has an address and NetworkManager is connected.
7. Bluetooth keyboard and mouse appear as HID input devices and produce input.
8. USB recovery path: `usb0` up and USB SSH works.
9. `/etc/deviceinfo` still `38f45d3c…`; slot still `_a`; UFS `limit-hs-gear=3`;
   no new UFS errors/oops/panic in dmesg.

Any failure → **STOP, roll back (§7), keep captures**. No second boot attempt.

## 5. GATE D — dock + displays (only after a working recovery path is confirmed)

1. Attach the USB-C dock + LG HDR WFHD monitor.
2. Read-only display checks:

   ```powershell
   $sshW 'cat /sys/class/drm/card0-DSI-1/status; head -1 /sys/class/drm/card0-DSI-1/modes'
   $sshW 'cat /sys/class/drm/card0-DP-1/status; head -3 /sys/class/drm/card0-DP-1/modes'
   $sshW 'cat /sys/class/typec/port0-partner/type; cat /sys/class/typec/port0/data_role'
   ```

   Expected: DSI-1 connected/enabled with `1080x2340`; DP-1 connected with
   `2560x1080` first after a userspace probe (X start or `modetest -c`).
3. Start X/XFCE with the known-good sequence (owner at the device):
   `startx /usr/bin/xterm -- :0 -nolisten tcp vt7`, then in the xterm
   `dbus-run-session -- xfce4-session`.
4. Confirm owner-visual: internal AMOLED works, extended desktop on DP at
   2560×1080, keyboard/mouse operate. Then re-check SSH still alive.

## 6. GATE E — bounded monitoring (60 min)

Watch, without changing device configuration:

* `captures/heartbeat.log`: capacity/charging trend, temperature, boot_id
  stability, Wi-Fi/USB reachability, DSI/DP state.
* `dmesg-stream.log`: any `arm-smmu … fault`, `dpu_encoder … encoder is
  disabled`, `vblank wait timed out`, UFS error, `Oops`/`BUG:`/panic, watchdog.
* Battery: expect slow net charge on the PC cable (bus-powered dock discharges;
  note the direction, do not change PD settings). Stop if capacity drops below
  **60 %**, the voltage becomes unstable or the battery temperature is unsafe.

Stop/monitor failure criteria: kernel panic, rootfs remount/failure, module
unload/validation failure, watchdog reset, sustained display freeze (SSH alive
but panel frozen), or loss of both Wi-Fi and USB SSH. Save captures, read pstore
as root after any reset (§8), then roll back (§7). **No automatic retry.**

## 7. Rollback (each step needs its own authorization; no slot switch)

```powershell
# primary: restore the validated DP-2p baseline
& "$pt\fastboot.exe" -s 37d5a1f7 flash boot_a build\matched\boot-dp2p-btf.img
& "$pt\fastboot.exe" -s 37d5a1f7 reboot
```

Fallbacks in order: Candidate B `1fa6dabb…`, then Stage A `3b55051b…` (same
single-write procedure). Verify after rollback: new boot ID, `uname -r` =
`7.0.0-sm8150`, DP controller `okay`, Wi-Fi SSH, BT HID, internal display,
`/etc/deviceinfo` `38f45d3c…`, slot `_a`. Never: `set_active`, any `_b`
partition, repartition, AVB/slot-metadata changes.

## 8. After any reset/failure

Read `/sys/fs/pstore` as root (same command as §1 but writing
`artifacts/m2-validation/pstore-after-<timestamp>.txt`), then save
`dmesg`/`/var/log/dmesg`, the capture files and the exact boot cmdline
(`androidboot.startupmode`, `androidboot.mode`). The previous freeze had no
surviving logs, so this step is the only way to attribute a repeat.

## 9. Evidence paths

* `artifacts/m2-preflight/` — preflight review, hashes, device snapshots.
* `artifacts/m2-validation/` — capture logs, pstore captures, flash transcripts.
* `docs/m2-preflight-review.md` — full audit and residuals.
* `docs/SESSION_HANDOFF.md` §17, `docs/bringup-journal.md` tail — chronological
  state.
