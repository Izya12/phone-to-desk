# Camera hardware validation plan (GM1901) — later, owner-authorised

Status: **plan only. Nothing here has been run. No device contact was made
while producing this document.** All steps below require the owner's explicit
authorisation for the specific boot/flash, and the A/B-slot policy in
`AGENTS.md` applies: Linux lives on slot A only, slot B is never touched,
rollback is re-flashing an authorised `boot_a` image.

Read [recon.md](recon.md) first; this file assumes its slot/rail tables.

---

## 0. Prerequisites (before any hardware step)

1. **Rollback reference present**: the validated slot-A baseline image
   (`build/boot.img` with its recorded sha256) and its DTB hash are known and
   recoverable. Record both in the journal before starting.
2. **Fresh battery reading** (≥ 60 %) and a known recovery path (fastboot +
   the baseline image). The camera bring-up should not add thermal load at low
   battery.
3. **Build**: kernel with the camera series; check the config symbols are
   actually built, not just selected:
   `CONFIG_SM_CAMCC_8150=m`, `CONFIG_VIDEO_IMX586=m`, `CONFIG_VIDEO_IMX471=m`,
   `CONFIG_VIDEO_LC898217XC=m`, `CONFIG_VIDEO_AK7375=m`,
   `CONFIG_V4L2_FLASH_LED_CLASS=y`, `CONFIG_VIDEO_QCOM_CAMSS=m`,
   `CONFIG_I2C_QCOM_CCI=m`, `CONFIG_VIDEO_IMX471=m`.
   The classic silent failure is a missing `camcc-sm8150.ko`: CAMSS then
   defers forever with `Failed to configure power domains: -110` and the CCI
   blocks stay `deferred probe pending`.
4. **Userspace on the image**: `v4l-utils` (`media-ctl`, `v4l2-ctl`),
   `libcamera` + `libcamera-tools` (`cam`), optionally `i2ctools`.
5. **Image/DTB hashes**: record `sha256sum` of the boot image and of the
   embedded DTB (extract with `extract-ikconfig`/`dtc -I dtb -O dts` or from
   the build directory) in the journal entry, together with the exact git
   revision of this repo.

**Stop before flashing if any of: identity check fails, image hash mismatch,
recovery path unverified, battery below threshold.** Camera work must not be
the first thing tested on a new image: the same image must already boot and
reach USB/SSH with the camera nodes compiled in but the sensors disabled.

## 1. First boot: does the bus exist at all? (safe, read-only)

Boot the image with **only CAMSS + CCI enabled** in the DT (sensor nodes
`disabled`) or with the full draft DT (sensor nodes will simply fail to bind
and CAMSS will not expose a graph — that is expected and harmless; it is also
the fastest way to prove the CCI buses).

Collect, in one SSH session:

```
dmesg | grep -iE 'camss|cci|csiphy|camcc|cam_cc'
ls -l /sys/bus/platform/devices/*camss* /sys/bus/platform/devices/*cci*
ls /dev/media* 2>/dev/null
for d in /sys/class/i2c-dev/*; do echo "$d: $(cat $d/name)"; done
ls /sys/class/video4linux/
cat /sys/kernel/debug/pm_genpd/pm_genpd_summary 2>/dev/null
```

Acceptance for step 1:

* `qcom-camss acb3000.camss` probes, `/dev/media0` exists, the csiphy/csid/vfe
  subdevices are registered (`v4l-subdev*` count ≥ 14);
* `camcc-sm8150` bound at `/sys/bus/platform/devices/ad00000.clock-controller/driver`;
* both CCI blocks probe and expose **four** `Qualcomm-CCI` i2c buses;
* no `Failed to configure power domains`, no `deferred probe pending` for
  camera devices;
* no CSID reset timeout during this session.

If instead CAMSS does not probe: check `camcc` first (module present, and the
`clock-controller@ad00000` node not accidentally carrying `status = "disabled"`),
then the `power-domains`/`required-opps` phandles — a wrong OPP path fails at
`camss_configure_pd()`.

## 2. Identify the sensors by chip ID (one slot at a time)

The slot map in recon.md is OBSERVED wiring but the sensor *models* on slots 0
and 1 are INFERRED. Do not trust addresses before the parts answer.

Method (reference projects used the same): temporarily describe a probe-only
node for one slot, power it with the exact sequence, read the chip-ID register,
then remove the aid.

* IMX586: address `0x1a`, chip ID register `0x0016`, expected `0x0586`.
* IMX471: address `0x10`, Sony model register `0x0016` (16-bit read).
* Slot 1 (depth): read `0x0000` and `0x0016` at `0x10`, `0x37`, `0x3d`, `0x27`
  (Samsung/GC/Sony candidates). Whatever answers names the part; a part with
  no mainline driver stays disabled for this bring-up round.
* LC898217XC: `0x72` on the main bus; AK7375 would be `0x0c`. An answer at
  `0x72` confirms the actuator.

Rules learned from the reference projects, to keep this safe:

* Power **one slot at a time**; never all three in one load. The reference
  port reset the phone twice by enabling several PMIC camera rails together.
* Enable order: VIO/VANA, then external analogue gate, then VDIG, then MCLK
  (19.2 MHz), then release reset. Enabling VDIG before the analogue path is
  connected caused a PMIC UVLO reset with nothing in ramoops.
* The CCI bus numbers permute between boots; resolve the bus by its device
  name, not by `i2c-N`.
* A slot whose part does not answer must be disabled on **both** ends
  (sensor node and camss endpoint); otherwise CAMSS never exposes the graph.

Stop condition: an unexplained reset, a CSID reset timeout, or two identical
failed attempts on the same hypothesis — stop and review, do not iterate.

## 3. Bring-up order: main rear IMX586 first

One sensor at a time; main camera first because it has the best reference
coverage (AF, C-PHY, flash) and materials for a visual check.

### M1 — bind

```
dmesg | grep -i imx586
media-ctl -p -d /dev/media0
ls /sys/bus/i2c/devices/ | grep -i imx586
```

Accept: `sony,imx586` subdev registered, link `msm_csiphy1:1 -> msm_csid0:0 ->
msm_vfe0_rdi0:0` present and enabled, `v4l2-ctl --list-devices` shows the VFE
video nodes.

### M2 — verify the power sequence against the module

If the chip ID did not answer during step 2 but the node binds, the
`custom2` mapping (draft assumes TLMM25 `CAM_PVDD`) is the first suspect: swap
it with TLMM24 (`CAM_VDIG`) and/or TLMM29 (`CAM_VANA2`), one variable at a
time. Record the logical analyser / regulator trace only if a reset occurs.

### M3 — raw capture with the CSID test generator first (no sensor needed)

This separates CSID→VFE→DMA from the CSI-2 link:

```
media-ctl -d /dev/media0 -l '"msm_csiphy1":1 -> "msm_csid0":0 [0]'
v4l2-ctl -d /dev/v4l-subdev<N> --set-ctrl=test_pattern=9   # only mode 9 works on gen2
media-ctl -d /dev/media0 -V '"msm_csid0":0 [fmt:SGRBG10_1X10/4000x3000]'
...
```

Gen2 CSID limitation (upstream): only test pattern 9 produces data; modes
7/8 produce zeroes, 1–6 produce nothing. Pre-fill buffers with `0xAA` through
the MMAP interface when checking DMA — freshly allocated zero pages make a
non-writing write master look like a black frame.

Accept: a frame whose bytes are not the pre-fill pattern (the generator data
arrives). Then restore the physical link.

### M4 — raw capture from the sensor

Enable the physical link, set matching formats along CSIPHY→CSID→VFE RDI0 and
capture a few frames **to a file on the UFS root, not `/tmp`**:

```
media-ctl -d /dev/media0 -l '"msm_csiphy1":1 -> "msm_csid0":0 [1]'
media-ctl -d /dev/media0 -V '"msm_csiphy1":0 [fmt:SBGGR10_1X10/4000x3000]' # adjust Bayer order to the sensor
...
v4l2-ctl -d /dev/videoN --set-fmt-video=width=...,height=...,pixelformat=pGAA
v4l2-ctl -d /dev/videoN --stream-mmap --stream-count=4 --stream-to=/root/cam-main.raw
```

Accept: non-zero bytes, plausible Bayer statistics (`od -An -tu1` average
above black level ~64), stable for at least 300 frames
(`--stream-count=300`), and the same result after closing and reopening the
application.

### M5 — AF (main camera only)

```
v4l2-ctl -d /dev/v4l-subdev<N> -l | grep -i focus
v4l2-ctl -d /dev/v4l-subdev<N> --set-ctrl=focus_absolute=...
```

Accept: focus readback changes; a near/far target pair produces a visible
sharpness change (record a raw frame at each end). If the actuator answers at
`0x72` but nothing moves, check the VAF rail switch (TLMM35) and the actuator
driver's supply references.

### M6 — front IMX471

Repeat M1–M4 with `cci@ac4b000/i2c-bus@0/camera@10` and CSIPHY2. The front is
fixed focus and has no pop-up on this board — the pop-up motor work from the
7 Pro reference is **not applicable**.

### M7 — repeatability / MMCX corner

After every previous step passes, leave the phone idle for 2 minutes (display
off), then run the main capture again. This is the exact scenario that failed
on the reference with `CSID reset timeout` before the required-opp work.

Accept: the first session after idle streams; `mmcx` performance level is
nominal (256) during the session and may drop to low SVS afterwards;
`power/control` on the camss genpd devices behaves as expected; a second and
third session after further idles also stream.

## 4. libcamera / viewable image

```
cam -l
cam --camera "<path from cam -l, not the list index>" --capture=8 --file=/root/out-#.jpg
```

(V4L2 camera numbers change between boots; use the media-controller path.)

Accept: 8 frames decode/view; colours sane enough to recognise the scene; a
`cam --list` run after reboot finds the same camera count. Tuning expectations:
IMX586 needs the reference sensor-data/tuning port (§6 of recon.md); IMX471 is
in libcamera 0.8.0. If the softISP fails to instantiate, remove the `Af`
algorithm entry from the tuning file first (known reference failure mode).

## 5. Acceptance criteria (per sensor unless stated)

1. Sensor subdev binds; media graph links exist and are enabled.
2. Raw frame with plausible pixel statistics, not allocator zeroes.
3. ≥ 300 consecutive frames without error; no `CSID reset timeout`.
4. Same result after closing/reopening the capture application.
5. Same result after a reboot (cold, then warm).
6. libcamera `cam` produces a viewable image (processed path).
7. Main camera only: AF near/far produces a measurable sharpness change and
   the focus control readback is stable.
8. No new kernel warnings/oops for drm/msm, SMMU, PMIC or regulator during
   the sessions; reboots after capture sessions reach fastboot/boot normally.

One working camera qualifies that camera; the aggregate Cameras row stays
Partial until all physically present cameras pass (slot 1 depth is currently
out of scope — no driver).

## 6. Stop conditions and rollback

Stop immediately and report if:

* the phone resets without a kernel log (PMIC-level reset) — do not retry the
  same power sequence;
* `CSID reset timeout` appears and does not clear across a clean reboot;
* an SMMU context fault appears for camss;
* drm/msm warns or hangs after a libcamera session (do not use the EGL path
  again that boot);
* two different experiments aimed at the same hypothesis both fail.

Rollback is never a slot switch: re-flash the authorised baseline `boot_a`
image (per `AGENTS.md`), never touch slot B. If the phone is unreachable, the
documented recovery path (fastboot with baseline image) applies; record the
failure in `docs/bringup-journal.md` with the image hash before retrying.

## 7. Regressions to watch (from the reference projects)

* **drm/msm GEM dma-buf free** — reference patch 0047 is already in 7.0, but
  verify no `WARN_ON(!(msm_obj->flags & MSM_BO_NO_SHARE))` /
  `refcount_warn_saturate` after libcamera EGL sessions; if it appears, stop
  using EGL debayer on that boot.
* **GPU/dma-buf after camera** — a reboot after an EGL session must still
  reach the bootloader; the reference saw hangs before the GEM fix.
* **PMIC/charger** — several camera rails share BOB/SMPS8 with display and
  charger paths; after any regulator description change, re-check charging
  and panel bring-up (the draft adds PM8150 SMPS4 and touches no other rail).
* **CCI bus numbering** — scripts that assume `i2c-4..7` ordering will produce
  false "dead sensor" results; this is a test-harness regression, not a kernel
  one.

## 8. Open items

* Slot 1 (second rear): part identity unproven and **no mainline driver**
  exists (GC5035/S5K5E9 candidates). Needs a chip-ID read, then a new sensor
  driver; until then it stays disabled on both the sensor and camss ends.
* Front camera: no pop-up on GM1901 (that is 7 Pro hardware); "front camera
  pop-up vs fixed" is settled by the stock DTBO: fixed, teardrop notch.
* Main camera OIS: the stock slot has an OIS node; no mainline OIS driver is
  ported. Out of scope for this cycle (AF is the gate).
* Flash from libcamera: LED class device is enabled in the draft DT; wiring it
  into libcamera's flash API is a follow-up.
* CAMSS/CCI/sensor bindings for upstream: `qcom,sm8150-camss.yaml` missing
  (only CCI enum added by patch 0017); new sensor YAMLs missing.
