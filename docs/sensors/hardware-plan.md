# Sensors + Brightness Sensor — hardware validation plan (GM1901)

Status: **not executed.** Nothing here is a claim; every gate needs
owner authorization and physical evidence. Written offline 2026-11-25 from
`docs/sensors/recon.md`. Offline artifacts: `dts/drafts/sensors.dtsi`,
`patches/kernel/sensors/`.

Labels: **OBSERVED**, **UPSTREAM**, **REFPORT**, **INFERRED**, **UNTESTED**,
**FAILED**.

## 0. Policy preconditions (apply to every gate)

1. One owner-authorized boot per iteration. Fresh battery reading before boot;
   the rollback image is a previously authorized `boot_a` image, never a slot
   switch. Slot B and all `_b` partitions stay untouched (`AGENTS.md`).
2. Recovery path available before any boot (USB NCM `172.16.42.1`, rollback
   `boot_a` image hash recorded). Never treat USB disappearance as proof of boot.
3. One experimental variable per iteration. After 2 failed experiments for one
   root cause, stop and review (no vN+1 generation).
4. Every gate records: image/DTB/firmware hashes, boot ID, command, raw output,
   outcome, next step. Keep RAW logs outside the docs tree.
5. New DT/DTB may only come from the source-of-record tree
   (`dts/guacamoleb/`), built by `python tools/bringup/build_dtb.py`, which
   semantic-compares against the verified installed DTB.

## Gate S-inv — read-only sensor inventory (no boot, no writes)

Purpose: replace the INFERRED part table in recon §3 with OBSERVED data.
Owner-authorized, read-only; do not mount `persist` read-write.

```sh
# from a session with root (owner-controlled), stock partitions only, read-only
debugfs -R "ls -l /sensors/registry" /dev/disk/by-partlabel/persist
debugfs -R "rdump /sensors/registry/registry /tmp/reg" /dev/disk/by-partlabel/persist
mount -o ro /dev/disk/by-partlabel/vendor_b /mnt/v   # or vendor_a: pick the side that holds the OOS-derived blobs
ls /mnt/v/etc/sensors/config | head; cat /mnt/v/etc/sensors/sns_reg_config | head
grep -l -E 'tcs3701|stk3x3x|stk3331|stk2232|lsm6dsm|mmc5603|ak0991|sx932' /mnt/v/etc/sensors/config/*.json
mount -o ro /dev/disk/by-partlabel/dsp_b /mnt/d && ls /mnt/d/sdsp | head
umount /mnt/v /mnt/d
```

Success: the sensor part names and transports in the unit's own config match
recon §3 (or a corrected table is produced). Record the file list + `sha256sum`
of `sns_reg_config` and the registry tree. If `vendor_b` holds LineageOS vendor
blobs, the sensors config is still the OOS-derived set shipped in the blobs;
record which build.

Also record (no writes):
`tr ' ' '\n' < /proc/cmdline | grep -E 'prjname|platform_id|project_codename'`
→ expect `prjname=18857`, `platform_id=339`, `project_codename=guacamoleb`
(already OBSERVED in `docs/evidence/2026-11-20-phase0/device-dump/README.md`).

## 1. Build inputs and hashes to record before Gate S1

| Artifact | Where | Record |
|---|---|---|
| Kernel image | `boot_a` image built from `build/kernel-src` + `patches/kernel/sensors/0017-…` | image sha256, `uname -r`, patch dry-run log |
| Combined DTB | `dts/guacamoleb/sm8150-oneplus-guacamoleb.dts` with `sensors.dtsi` | `build_dtb.py` evidence.json, candidate DTB sha256, semantic-compare PASS |
| SLPI firmware | `qcom/sm8150/oneplus7/slpi.mdt` + `slpi.bNN` | sha256 of every file, version string from `strings slpi.mdt \| grep QC_IMAGE_VERSION_STRING` |
| PD maps | `slpir.jsn`, `slpius.jsn` beside the firmware | sha256 each |
| Served tree | `/usr/share/qcom/<device>` (config/registry/sdsp/socinfo/project_info) | tree tarball sha256, file count, `project_name` content (`18857`) |
| Packages | `hexagonrpcd`, `iio-sensor-proxy`, `libssc`, `libqmi`, `libqrtr-glib` | `apk info -e <pkg>` + version |

DTB acceptance before boot (offline, already proven for the draft):
`remoteproc@2400000` `status="okay"` + `firmware-name`; `glink-edge/fastrpc`
`memory-region` + `qcom,vmids = <3 5 6>`; new pool 16 MiB,
`alloc-ranges 0..0xffffffff`, `alignment 0x400000`, `reusable`;
`compute-cb@1..3` iommus `0x5a1..0x5a3` unchanged; `qcom,non-secure-domain`
present.

## Gate S1 — SLPI boots, FastRPC channel appears (DT + firmware only)

Hypothesis: mainline 7.0.0 + the three DT changes + SLPI firmware bring the
sensor DSP up and create `/dev/fastrpc-sdsp` with no SMMU fault.

Success criteria (all):
1. `cat /sys/class/remoteproc/remoteproc*/name` lists `slpi` and
   `/sys/class/remoteproc/remoteprocN/state` = `running` for it.
2. `dmesg | grep -i 'remoteproc.*slpi'` shows
   `Booting fw image qcom/sm8150/oneplus7/slpi.mdt` and
   `remote processor slpi is now up`; no `Direct firmware load ... failed`.
3. `ls -l /dev/fastrpc-sdsp` exists (misc device).
4. `dmesg | grep -iE 'Unhandled context fault|fastrpc.*assigned reserved memory|no reserved DMA memory'`:
   - expected: `assigned reserved memory node fastrpc-shared-pool` (REFPORT
     observed this once `memory-region` was correct);
   - must NOT contain `Unhandled context fault` for SID `0x5a1/0x5a2/0x5a3`;
   - `no reserved DMA memory for FASTRPC` is the *failure* variant — if present,
     the pool is not bound (wrong node/units) → stop.
5. `dmesg | grep -i 'PDM\|pd-mapper'` shows the PD map loading (needs
   `slpir.jsn`/`slpius.jsn`); no watchdog/crash recovery of the SLPI within
   5 minutes of idle.
6. Phone stays up 5 min idle with display on (no interconnect stall,
   no hard reset). Any `DPU frame done timeout` followed by silence = the
   known stall signature → FAIL, revert to the previous authorized image.

Do **not** start `hexagonrpcd` in this gate (one variable at a time).

## Gate S2 — hexagonrpcd attaches the sensor PD and serves its files

Hypothesis: the sensor protection domain is created by the first attach and a
complete served tree keeps it alive.

Steps (one command sequence, no reboot between steps):

```sh
ls -l /dev/fastrpc-sdsp /usr/share/qcom/<device>/sensors/config | head
cat /usr/share/qcom/<device>/project_info/project_name   # expect 18857
rc-service hexagonrpcd-sdsp start        # or run foreground with timeout for the log
timeout 120 hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -R /usr/share/qcom/<device> -v
```

Success criteria (all):
1. Log shows `Starting hexagonrpcd (INIT_ATTACH_SNS)` and the attach returns
   success (no `Could not attach to FastRPC node`).
2. `dmesg`: no `sensor_process` crash / `fatal error received`, no SLPI
   recovery within the window.
3. A meaningful RPC/file-operation count (REFPORT: 1092 calls; hotdog: 3943 file
   ops). Files requested cover `sensors/registry`, `sensors/config`,
   `socinfo/hw_platform`, `socinfo/soc_id`, `project_info/project_name`.
4. `qrtr-lookup` (or a QRTR name-server query) lists **service 400**
   "Snapdragon Sensor Core" on the SLPI node. If absent, check
   `pd-mapper` status/maps first (hotdog found maps missing = no service).
5. SLPI still `running`; phone usable after the run.

Failure handling: a failed attach leaves the PD inert and the SLPI cannot be
restarted hot → reboot before retrying (REFPORT/hotdog). Record the exact
`dmesg` crash signature.

## Gate S3 — iio-sensor-proxy enumerates the sensors

Hypothesis: libssc reaches service 400 and the proxy exports
`net.hadess.SensorProxy` with the expected capabilities.

```sh
rc-service iio-sensor-proxy start
gdbus introspect --system --dest net.hadess.SensorProxy --object-path /net/hadess/SensorProxy | head -40
monitor-sensor --accel        # one client at a time
monitor-sensor --light
monitor-sensor --proximity
```

Success criteria:
1. `HasAccelerometer`, `HasAmbientLight`, `HasProximity` are `true`
   (a magnetometer `HasCompass` is optional and not claimed).
2. `AccelerometerOrientation` = `normal` with the phone flat, screen up.
3. Accelerometer streams ~20–30 Hz, magnitude ≈ 9.8 m/s² flat
   (REFPORT: 26 Hz, `0,0,9`).
4. **Claims sequentially**, never two `monitor-sensor` instances at once: REFPORT
   wedged the proxy once with three concurrent claimants.
5. No crash on `iio-sensor-proxy` stop (REFPORT/hotdog note a `SIGTERM` crash in
   `drv-ssc-light.c` on some builds — record if seen; restart is enough).

## Gate S4 — accelerometer axes and mount matrix (per physical orientation)

Purpose: determine the GM1901 matrix, do not copy the 7 Pro value.

Procedure: phone flat on the desk, screen up, then rotate 90° clockwise in the
phone's own frame for each of four positions (portrait, landscape-left,
portrait-inverted, landscape-right), then face-down, then both tilts.
Read `monitor-sensor --accel` output at each position (one client).

Expected for screen-up portrait if the IMU frame equals the screen frame:
`Accel sent by driver: x≈0, y≈0, z≈+9.8`. The reference 7 Pro is rotated 180°
about Z, so it needs `ACCEL_MOUNT_MATRIX="-1, 0, 0; 0, -1, 0; 0, 0, 1"`; the
GM1901 value is UNTESTED and may differ (7 vs 7 Pro).

Acceptance: with the chosen matrix, `AccelerometerOrientation` reports the
physically correct orientation in all four rotations within 3 s; face-down gives
`bottom-up`; two tilts give the corresponding orientations.

Udev application (REFPORT, portable):
`SUBSYSTEM=="misc", KERNEL=="fastrpc-*", ENV{ACCEL_MOUNT_MATRIX}="<matrix>"`.
Changing the rule requires restarting `iio-sensor-proxy` (not `hexagonrpcd`).
If SEE's registry placement matrix is non-zero on this unit, record it; it did
not help on REFPORT (all zeros) and the udev matrix is authoritative.

## Gate S5 — auto-rotate in Sxmo/sway

Hypothesis: a session daemon can drive `swaymsg output DSI-1 transform` from
`net.hadess.SensorProxy.AccelerometerOrientation` and touch stays aligned.

Steps: start the daemon from the Sxmo session (user `exec`, not root); log every
orientation event; test all four rotations plus face-down (no rotation expected).

Acceptance criteria:
1. Internal panel (DSI-1) transforms within ~1 s of the physical rotation in all
   four orientations, and returns to `normal` when held portrait.
2. Touch coordinates agree with the rotated UI in every position (tap the Sxmo
   menu entry that appears under the finger). `sxmo_swayinitconf.sh` maps touch
   to the focused output; verify no re-map is needed after a transform. If touch
   does not follow, the gate FAILS until the touch mapping/transform is fixed;
   do not paper over with a manual matrix.
3. External DP-1 output keeps its own orientation (no transform change on DP-1).
4. No SMMU/DPU fault in `dmesg` during 10 rotations; no panel blanking.
   Known limitation to watch: wlroots legacy DRM path
   (`WLR_DRM_NO_ATOMIC=1`) does not resume scanning after a blank; rotation
   testing must not involve blanking.
5. Daemon is clamped: max 1 transform change per 0.5 s, and it must not act while
   the accelerometer is unavailable.

## Gate S6 — Brightness Sensor: ALS response and auto-brightness

### S6a — lux response to physical stimulus (no consumer)

Stimulus sequence, 10 s per step, one `monitor-sensor --light` client:
covered by a hand or cloth → dim room (lights off) → normal indoor lamp →
direct lamp/phone light → direct sunlight (careful: heat/SoC; short).
Record `AmbientLightLevel` per step.

Acceptance: monotonic non-decreasing sequence with a clear span between the
darkest and brightest step (REFPORT reference: ~20 lux dim room, 262 lux under
a lamp — expect at least tens-to-hundreds of lux ordering; the absolute scale is
not asserted before this gate). If lux is stuck at 0 or constant across
stimuli, FAIL (config/part mismatch or a wedged sensor) and stop.

### S6b — proximity stimulus (secondary)

Hand 1–2 cm above the earpiece/sensor area → remove. Expect `ProximityNear`
`true`/`false` transitions and `near`/`far` events. On REFPORT this part
reported but never changed; the 7T Pro proximity was ultrasonic. UNTESTED here;
a non-changing sensor is recorded as PARTIAL, not a blocker for auto-brightness.

### S6c — auto-brightness consumer

Steps: start the user daemon (§6.3 of recon) reading the ALS and writing
`/sys/class/backlight/ae94000.dsi.0/brightness`. Baseline: manual
`max_brightness` 1023.

Acceptance criteria:
1. Startup: daemon waits for the proxy (retry loop), does not exit, and applies
   one brightness value within 10 s of the first lux sample.
2. Response: cover → dark → the backlight decreases to the configured floor
   (never 0); direct light → it increases to the ceiling; each transition
   settles within ~5 s and does not oscillate (hysteresis/debounce verified by
   holding each condition 30 s).
3. Manual override: choosing a fixed brightness in the Sxmo menu disables the
   daemon's writes (or the daemon is stopped), and the manual value holds.
4. Failure containment: killing `iio-sensor-proxy` leaves the last brightness
   applied and the screen readable; restarting the proxy recovers the daemon
   without reboot. Do **not** restart `hexagonrpcd` (PD already created).
5. No `dmesg` warnings from the backlight/DCS path during 20 changes
   (backlight is a DCS command path; the project's display notes record a
   known DPU/SMMU instability — stop on any new fault signature).

### Row acceptance

`Sensors / auto-rotate` becomes **Working** only when S4 + S5 pass for all four
orientations with touch agreement, per `docs/hardware-support-roadmap.md`.
`Brightness Sensor (ambient light)` becomes **Working** only when S6a and S6c
pass with the owner seeing the backlight follow the room. Any partial result is
recorded as **Partial** with the exact unverified leg (e.g. brightness works but
proximity silent).

## 2. Diagnostic command appendix

```sh
# firmware / DSP
cat /sys/class/remoteproc/remoteproc*/name
cat /sys/class/remoteproc/remoteproc*/firmware
for r in /sys/class/remoteproc/remoteproc*; do echo "$r $(cat $r/state)"; done
dmesg | grep -iE 'remoteproc|slpi|dsps|fastrpc|smp2p|q6v5|PDM|pd-mapper'
dmesg | grep -iE 'context fault|iommu|SMMU'   # must be empty for 0x5a1..0x5a3
ls -l /dev/fastrpc-* 2>&1
# QRTR / SSC
qrtr-lookup 2>&1 | head -40           # expect service 400 on the SLPI node
ls /lib/firmware/qcom/sm8150/oneplus7/ | grep -E 'slpi|slpi[ru]\.jsn'
# sensors
journalctl -b | grep -iE 'hexagonrpcd|iio-sensor-proxy|SensorProxy'   # or /var/log
monitor-sensor --accel ; monitor-sensor --light ; monitor-sensor --proximity
gdbus call --system --dest net.hadess.SensorProxy --object-path /net/hadess/SensorProxy \
  --method org.freedesktop.DBus.Properties.GetAll net.hadess.SensorProxy
# backlight
cat /sys/class/backlight/ae94000.dsi.0/{max_brightness,actual_brightness,brightness}
```

Log strings that change the hypothesis:
- `Direct firmware load ... slpi.mdt failed with error -2` → firmware missing in
  the bundle path.
- `no reserved DMA memory for FASTRPC` → DT pool not bound (fastrpc
  `memory-region` wrong).
- `Unhandled context fault ... SID 0x5a1` → sensor-PD address space problem;
  check patch 0017 applied, vmids present.
- `PDM: service 'sensor_process' crash` → attach reached the DSP but the DSP
  faulted; capture the full trace and stop (do not retry blindly).
- `tried to open /persist/sensors/...` in the hexagonrpcd log → served tree
  incomplete (registry import or symlinks).
- `no SUID` / `HasAccelerometer false` while service 400 answers → the SSC
  cannot instantiate the physical drivers (hotdog's ICB-route class of failure);
  this is a DSP-side/config-side investigation, not an AP-driver fix.

## 3. Stop and rollback rules

Stop immediately (no retry without new instrumentation) on any of:
1. `Unhandled context fault` for the SLPI streams, SLPI crash loop, or a hard
   reset/watchdog boot right after enabling the SLPI.
2. Phone unreachable on USB for > 60 s during a sensor experiment (and do not
   read disappearance as success).
3. The sensor PD attach kills or wedges the SLPI twice in a row.
4. Two consecutive failed experiments for one root cause (project rule).
5. Any write request or error signature suggesting the `persist` partition could
   be modified (the registry import must stay read-only via `debugfs`).

Rollback is the previously authorized `boot_a` image with the recorded hash —
never a slot switch, never a slot-B write. After rollback, verify SSH, display
and battery, and record the outcome; the failed gate stays FAILED with its
signature.
