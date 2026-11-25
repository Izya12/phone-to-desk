# Validation plan — Stage A done, Stage B gated

**Stage A (USB-C ownership + USB host) was executed with the owner's approval on
2026-11-21 and PASSED.** Results are in §2. Stage B (DisplayPort + DRM) is
designed but not built or flashed; it needs a separate owner approval for a
separate, fully verified image.

## 1. Stage A — executed record

| Item | Value |
|---|---|
| Gate | owner authorised, owner ran the write/readback/reboot |
| Image written to `boot_a` | `ufs-production-stageA.img`, 27 570 176 B, SHA-256 `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` |
| DTB inside | `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479` |
| Pre-write `boot_a` hash | `8efce55f…3a3b` (verified before the write) |
| Restore asset staged on device | `/home/pmos/ufs-production-bt4.img` = `8efce55f…3a3b` |
| Boot ID after the test | `ee8bbd5f-068c-47e1-ae10-e387d59aacc1` (new) |
| SSH over Wi-Fi after reboot | returned; `wlan0 10.187.1.109/24` |
| Outcome | **PASS** (all criteria, plus charging as a bonus) |

## 2. Stage A acceptance — verified

| Criterion | Observation | Verdict |
|---|---|---|
| A1 boot + management | new boot ID, same kernel, Wi-Fi SSH working | PASS |
| A2 Type-C owned by software | `port0` + partner; `data_role=[host]`; PD 3.0; `vconn_source=yes`; orientation reverse | PASS |
| A3 power role / VBUS | phone = PD **sink**, dock = **source**, contract 5 V / 3 A; `regulator.usb_vbus=disabled` (phone not sourcing) | PASS |
| A4 USB host | xhci + USB 2.0 hub `1a86:809d` + Ethernet `1a86:5394` (`cdc_ether`) | PASS |
| A5 regressions | `mdss`/`mdss_dp` unchanged; UFS G3; Wi-Fi up; Bluetooth keyboard+mouse reconnected; ext4 rw | PASS |
| A6 charging (separate) | battery charging ≈+0.5 A, 61 % → 64 %; charger `online=1`, ~4.54 V | PASS (bonus) |

Evidence: `stageA-observation-1…9.txt`, `stageA-typec-detail.txt`,
`stageA-tcpm-log.txt`, `stageA-dmesg.txt`, `stageA-result-snapshot.txt`,
`installed/stageA-runtime-vs-dtb-diff.txt`.

No display test was performed and no DRM device exists yet (expected).

## 3. Stage B — hypothesis and acceptance criteria

> **H-P4-B.** With FSA4480, the connector DP alt mode, `mdss`/`mdss_dp` and
> 2-lane `data-lanes` added to the installed Stage A DTB, the dock enters DP
> Alternate Mode and MSM DRM creates `card0-DP-1` with an EDID and modes.

Stage B is accepted only if all of the following are observed:

| # | Criterion | Expected observation |
|---|---|---|
| B1 | Boot and management | new boot ID; Wi-Fi SSH back; Stage A functions unchanged (Type-C, PD, USB hub/Ethernet, charging, UFS, BT) |
| B2 | FSA4480 bound | `i2c4` probes; `typec-mux@42` driver `fsa4480` bound; no i2c errors |
| B3 | DP alt mode entered | `port0-partner.0/active = yes`; QMP mux mode set (C or D) |
| B4 | DRM device | `/dev/dri/card0`; `/sys/class/drm/card0-DP-1` exists; `status = connected` |
| B5 | EDID + modes | `edid` ≥ 128 B; non-empty `modes`; connector `dpms`/link status sane |
| B6 | Pattern (separate approval) | `modetest` pattern visible on the monitor |

If B2–B5 fail, stop and collect evidence; do not build another image
automatically (anti-loop policy).

## 4. Stage B preconditions (re-verify right before asking for approval)

| Check | Required |
|---|---|
| management | `ssh pmos@10.187.1.109` works, host key pinned |
| running image | Stage A image `3b55051b…9586c` in `boot_a` |
| installed DTB | Stage A `e23b31e0…` (runtime FDT `808e2946…` = DTB + 6 fixups) |
| restore asset | `/home/pmos/ufs-production-bt4.img` `8efce55f…3a3b` |
| battery / thermals | capacity ≥ 40 %, battery ≤ 35 °C, hottest zone ≤ 55 °C |
| dock + monitor | attached exactly as the owner left them |
| Stage B candidate | its own SHA-256 (recorded before the approval request) |
| other agents | none operating the phone |

## 5. Stage B gate

1. Build the Stage B DTB by libfdt edit of `candidate-stage-a/stageA.dtb`, with
   the verification harness extended to prove Stage A properties and UFS/BT
   bytes are unchanged; build the boot image from the Stage A image; record
   hashes.
2. Present the owner: exact change set, image SHA-256, expected effects, fresh
   battery/thermal reading, rollback procedure and the exact commands — **one
   approval gate**.
3. The owner runs the disruptive snippet (same structure as Stage A §4.1):
   pre-write identity, `dd` to `/dev/disk/by-partlabel/boot_a`, read-back,
   reboot.
4. Read-only observation per §6; classify the first failing stage.

## 6. Stage B observation commands (read-only, after reboot)

```sh
uname -a; cat /proc/sys/kernel/random/boot_id; cat /proc/uptime
ip -br address | grep -E 'wlan0|usb0'
cat /sys/class/power_supply/qcom-battery/{capacity,status,current_now}
cat /sys/class/power_supply/pm8150b-charger/{online,voltage_now}

# Stage A must still hold
cat /sys/class/typec/port0/{power_role,data_role,orientation}
ls /sys/class/usb_role; cat /sys/class/usb_role/*/role
for d in /sys/bus/usb/devices/*; do [ -f "$d/idVendor" ] && echo "$(basename $d) $(cat $d/idVendor):$(cat $d/idProduct)"; done

# B2: FSA4480
lsmod | grep fsa4480
ls /sys/class/i2c-dev 2>/dev/null; dmesg | grep -i fsa4480
cat /sys/bus/i2c/devices/4-0042/name 2>/dev/null; ls /sys/bus/i2c/devices/

# B3: DP alt mode
cat /sys/class/typec/port0-partner/port0-partner.0/{svid,mode,vdo,active}
cat /sys/class/typec_mux/*/mode; cat /sys/class/typec_switch/*/orientation

# B4/B5: DRM
ls -l /dev/dri
ls /sys/class/drm
cat /sys/class/drm/card0-DP-1/status
wc -c /sys/class/drm/card0-DP-1/edid
cat /sys/class/drm/card0-DP-1/modes
dmesg | grep -iE 'msm|dpu|dp_|displayport|aux|edid|link training|hpd|qmp'

# regressions
echo "mdss=$(tr -d '\0' < /proc/device-tree/soc@0/display-subsystem@ae00000/status)"
echo "ufs=$(tr -d '\0' < /proc/device-tree/soc@0/ufshc@1d84000/status) gear=$(tr -d '\0' < /proc/device-tree/soc@0/ufshc@1d84000/limit-hs-gear | od -An -tu4)"
ls /sys/class/bluetooth; mount | grep ' / '
```

## 7. Recovery and rollback

**Slot policy (mandatory):** all Linux images target **slot A** only. Slot B
(`boot_b`, `dtbo_b`, `vbmeta_b`, `system_b`, `vendor_b`, all `_b`) is preserved
for Android and is never flashed, staged or used as a rollback target; no slot
switch (`set_active b`/`--set-active=b`) and no slot-metadata change is allowed
without a separate explicit owner request. Rollback below writes `boot_a` only.
Policy: `docs/slot-b-preservation.md`.


**Management loss** (no SSH within 120 s): do not touch anything; then
long-press power off/on. If SSH still does not return, unplug the dock, connect
the phone to a PC, enter fastboot (VolUp+VolDown+Power) and restore the exact
previous image (`ufs-production-bt4.img`, `8efce55f…`), then reboot. The Stage A
image `3b55051b…` can also be re-flashed the same way.

**Candidate boots but Stage B fails**: no device recovery needed. Either leave
the candidate for evidence collection, or restore:

```sh
sudo dd if=/home/pmos/ufs-production-bt4.img of=/dev/disk/by-partlabel/boot_a bs=1M conv=fsync
sync && sudo head -c 27566080 /dev/disk/by-partlabel/boot_a | sha256sum   # 8efce55f…
sudo reboot
```

## 8. Stage B pattern (B6) — separate approval

Offline `modetest` is already prepared
(`artifacts/displayport/20261121-1640/tmp/libdrm/modetest`, 132 976 B,
DT_NEEDED `libdrm.so.2` + musl libc; phone has `libdrm 2.4.134-r0`). It runs
from `/tmp` without installing anything. Sequence: copy via `scp`, verify
SHA-256, run `/tmp/modetest -M msm -c -p -e` (read-only enumeration) → propose
the exact pattern command with real IDs → **wait for B6 approval** → run it →
owner confirms the monitor image.

## 9. Anti-loop and safety

* One variable per experiment: Stage B adds the DP chain only; no kernel,
  initramfs, cmdline or userspace change.
* Only `boot_a` is written.
* Every boot needs its own owner authorisation; the Stage A authorisation does
  not extend to Stage B.
* Maximum 2 failed hardware experiments per unresolved root cause; after two
  failures, stop and review evidence.
* No DRM modeset without the separate B6 approval.
* Evidence and hashes are recorded in
  `artifacts/displayport/20261121-1640/` (`SHA256SUMS`).
