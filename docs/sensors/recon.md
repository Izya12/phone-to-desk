# Sensors and Brightness Sensor — recon (GM1901 / guacamoleb, SM8150)

Offline reconnaissance, 2026-11-25. No device contact, no kernel build.
Labels used: **OBSERVED** (this unit), **UPSTREAM** (mainline source + board),
**REFPORT** (guacamole_nura / hotdog-linux-bringup, i.e. OnePlus 7 Pro / 7T Pro),
**INFERRED** (basis stated), **UNTESTED**, **FAILED** (attempted and failed).

Sources:
- Reference port: `artifacts/ksrc/tmp/github/guacamole_nura` (`docs/PLAN.md`,
  `docs/PORTING.md`, `device/testing/*`, `scripts/extract_sensor_files.sh`)
- Sibling bring-up: `artifacts/ksrc/tmp/github/hotdog-linux-bringup`
  (`docs/evidence/2026-08-*sensor*`, `aports/device/testing/linux-oneplus-hotdog-mainline616/0125,0126,0148`)
- Kernel baseline (read-only): `build/kernel-src` = Linux 7.0.0
- Installed DTB as source: `dts/guacamoleb/base-working.dtsi` (869 nodes, semantic
  match to `build/panel-dtb/sm8150-oneplus-guacamoleb-panel.dtb`)
- Stock OEM DT dumps from this unit: `artifacts/displayport/20261121-1640/stock-fdt4.txt`,
  `stock-dtbo1.txt`
- Boot cmdline evidence: `docs/evidence/2026-11-20-phase0/device-dump/README.md`

## 0. Verdict in one table

| Function | Path | State on this unit | Best evidence |
|---|---|---|---|
| Accelerometer + gyro (LSM6DSM) | SLPI SSC → FastRPC → hexagonrpcd → libssc → iio-sensor-proxy | No driver, no DT, no firmware installed; path proven on REFPORT | REFPORT VERIFIED (Phosh auto-rotate) |
| Ambient light (STK2232 ALS — OBSERVED 2026-11-26, §8) | same SSC path, `als` | no mainline driver; part identified from the per-unit persist registry | REFPORT VERIFIED (auto-brightness); part identity OBSERVED on this unit |
| Proximity (SX932x SAR / STK2232 prox) | same SSC path | proximity reported but never stimulated on REFPORT | REFPORT partial / UNTESTED |
| Magnetometer (MMC5603x — OBSERVED 2026-11-26, §8) | same SSC path | part identified from the per-unit persist registry | REFPORT partial; identity OBSERVED on this unit |
| Any AP-visible IIO/input sensor | — | none exists in the installed DT | OBSERVED |

**The AP-side contract is identical to the reference port.** The uncertain part is
board data, not code: this unit's own sensor inventory, its SSC configuration
set, and the SLPI firmware image.

## 1. How the reference port (OnePlus 7 Pro, guacamole) did it

REFPORT `docs/PLAN.md:267-285`, `README.md:41-42`, `docs/PORTING.md:120-171`.
The reference board is guacamole (7 Pro); guacamoleb is the same SM8150
platform. Nura reports the 7 Pro sensors as the same set as the 7T Pro.

### 1.1 Kernel and device tree (three changes only)

1. `remoteproc@2400000` (`qcom,sm8150-slpi-pas`): `status = "okay"` and
   `firmware-name` (REFPORT PLAN.md:271; hotdog 0125). The node, SMP2P IRQs and
   `slpi_mem` carve-out were already upstream.
2. A 16 MiB `shared-dma-pool` below 4 GiB as `memory-region` of the SDSP
   `fastrpc` node, plus `qcom,vmids = <3 5 6>` (HLOS, SSC_Q6, ADSP_Q6)
   (REFPORT PLAN.md:271; hotdog 0126).
3. Kernel patch `0017`: `fastrpc_get_args()` allocates the **sensors PD's
   message buffers from the reserved pool** instead of a context-bank mapping
   (REFPORT PLAN.md:272 = hotdog 0148 without its `dev_info()` trace).
   A context-bank IOVA for this domain stalls the interconnect instead of
   faulting (REFPORT; hotdog evidence file, r168/r172).

No clock driver, no SLPI I2C/pinctrl nodes, no additional IIO drivers.

### 1.2 Firmware

REFPORT PLAN.md:270, PORTING.md:113-115:

| File | Version / source |
|---|---|
| `slpi.mdt` + `slpi.b00..b21` | `SLPI.HY.2.2-00083` (OxygenOS 11); shipped by `firmware-oneplus-guacamole` r6 from the M1DNYT3 firmware repo |
| `slpir.jsn`, `slpius.jsn` | PD maps, from a LineageOS/modem image; installed next to the SLPI firmware for the in-kernel `qcom_pd_mapper` |
| `adsp.*`, `cdsp.*` | not needed for sensors |

The 7T Pro rejected LineageOS's `SLPI.HY.2.2-00121`: its LSM6DSM never
instantiated (REFPORT PLAN.md:270). **Firmware build matters.**

### 1.3 Userspace chain and the served tree

`hexagonrpcd` is a FastRPC file server *and* the program that attaches the
sensor protection domain (`-f /dev/fastrpc-sdsp -d sdsp -s -R <tree>`).

REFPORT served tree under `/usr/share/qcom` (`device-oneplus-guacamole/APKBUILD:130-163`):

| Path the DSP opens | Backed by | Origin |
|---|---|---|
| `/persist/sensors/registry/registry/*` | `<tree>/sensors/registry/` (symlink to `/var/lib/.../sensors/registry`) | first boot: `debugfs` read of the phone's `persist` partition (factory calibration + placement); packaged snapshot only as fallback |
| `/persist/sensors/registry/sns_reg_version`, `file1`, `file2` | writable files | pre-created |
| `/vendor/etc/sensors/config/*.json` | `<tree>/sensors/config/` | stock `vendor` partition `/etc/sensors/config` (61 JSONs) |
| `/vendor/etc/sensors/sns_reg_config` | `<tree>/sensors/sns_reg.conf` | stock `vendor` `/etc/sensors/sns_reg_config` |
| `/sys/devices/soc0/{hw_platform,soc_id,platform_subtype,...}` | `<tree>/socinfo/` | constants: `MTP`, `339`, `Unknown`, `0`, `65536`, `2.2` |
| `/sys/project_info/project_name` | `<tree>/project_info/project_name` | OnePlus project number |
| `/proc/oppoVersion/modemType` | hexagonrpcd maps this path itself (hotdog layout: `<tree>/oppoVersion/modemType`) | `MSM` |

Packages (all local aports in REFPORT `device/testing/`):
- `hexagonrpcd` 0.4.0-r4 + four patches: serve-writable-files, fremove,
  listener input limit, extended frename. Stock 0.4.0 serves read-only; the DSP
  rewrites ~200 registry files per boot. Read-only did **not** stop the
  accelerometer, but loses calibration updates (REFPORT PLAN.md:274).
- `iio-sensor-proxy` 3.9-r3 built `-Dssc-support=enabled` (libssc), plus patch
  `0001` = hotdog 0010: discover and open the sensors *before* exporting the
  D-Bus interface, so a client watching the bus name cannot see
  `HasAccelerometer` false (REFPORT PLAN.md:274).
- `libssc`, `libqmi`, `libqrtr-glib` for QMI over QRTR.

### 1.4 Mount matrix and service ordering

- `61-guacamole-accel-mount-matrix.rules`: on `SUBSYSTEM=="misc",
  KERNEL=="fastrpc-*"`, `ENV{ACCEL_MOUNT_MATRIX}="-1, 0, 0; 0, -1, 0; 0, 0, 1"`
  (imu rotated 180° about Z; SEE's own placement matrix is unusable)
  (REFPORT PLAN.md:276).
- `90-guacamole-sensors.rules`: when `/dev/fastrpc-sdsp` appears (≈12 s into
  boot), start registry import → `hexagonrpcd-sdsp` → `iio-sensor-proxy`.
- `iio-sensor-proxy` drop-in: `After=hexagonrpcd-sdsp`, 8 s delay.
- Hard rule: the sensor PD is created on the **first** FastRPC attach; a
  restart of `hexagonrpcd` leaves the sensors dead until reboot, and the SLPI
  cannot be stopped/restarted hot (REFPORT PLAN.md:278; hotdog same).

### 1.5 Verified reference results

REFPORT OBSERVED on hardware: `/dev/fastrpc-sdsp` appears; `iio-sensor-proxy`
reports `accel` (SUID `2286538866409242278 11115320498015681092`), `ambient_light`,
`proximity`; accelerometer 26 Hz, flat `0,0,9`; auto-rotate correct right-side-up
with the matrix rule; lux follows the room (~20 lux dim, 262 lux under a lamp);
Phosh auto-brightness works with `org.gnome.settings-daemon.plugins.power
ambient-enabled true`. Proximity `HasProximity` true but `near: 0` never
stimulated. With three simultaneous clients the proxy wedged once (REFPORT
PLAN.md:285) — test claims sequentially.

## 2. Mainline 7.0.0 state (exact evidence)

### 2.1 Already there — no patch needed

| Fact | Evidence |
|---|---|
| `qcom,sm8150-slpi-pas` supported, `pas_id 12`, sysmon `slpi`, auto_boot, lcx/lmx proxies, default fw `slpi.mdt`, DT `firmware-name` override | `drivers/remoteproc/qcom_q6v5_pas.c:1585`, `:1299-1313`, `:752` |
| `SENSORS_PD`, `FASTRPC_IOCTL_INIT_ATTACH_SNS` | `drivers/misc/fastrpc.c:104`, `:2151-2152`, `:1707` |
| reserved-heap init for `memory-region`; `qcom,vmids` parse + `qcom_scm_assign_mem` for SDSP | `drivers/misc/fastrpc.c:2363`, `:2366`, `:2385-2399` |
| `memory-region` and `qcom,vmids` are documented binding properties | `Documentation/devicetree/bindings/misc/qcom,fastrpc.yaml:35,60` |
| Reference DT shape for an SLPI fastrpc node | `arch/arm64/boot/dts/qcom/sdm845.dtsi:3449-3464` |
| VMID numbers 3/5/6 = HLOS/SSC_Q6/ADSP_Q6 | `include/dt-bindings/firmware/qcom,scm.h:12-14` |
| Config: `QCOM_FASTRPC=m`, `QCOM_Q6V5_PAS=m`, `RPMSG_QCOM_GLINK_SMEM=m`, `QRTR=m`, `QCOM_PD_MAPPER=m`, `CMA=y`, `DMA_CMA=y` | `build/kernel-src/.config` lines 1089, 1604, 2154, 7119, 7135, 7201, 8965 |
| LSM6DSM supported by mainline IIO (`st,lsm6dsm`, I2C+SPI) — but irrelevant, the part is not on an AP bus | `drivers/iio/imu/st_lsm6dsx/st_lsm6dsx_{i2c,spi}.c`, `.config:7725` |

### 2.2 Not in mainline at all

- **No TCS3701 driver.** `drivers/iio/light/` contains no tcs3701/tcs370x file
  and a tree-wide search under `drivers/` finds no `tcs3701` symbol. The ALS can
  only be reached through the SSC path. (OBSERVED source.)
- No SLPI QUPv3 wrapper / `slpi_pinctrl` mainline node (the DSP owns them).
- No `qcom,scc` sensor clock controller driver for SM8150.

### 2.3 Installed DTB gaps (OBSERVED)

`dts/guacamoleb/base-working.dtsi`:
- `:2047` `remoteproc@2400000` present with SMP2P IRQs, `memory-region = slpi_mem`,
  `qcom,qmp`; **`status = "disabled"`, no `firmware-name`**.
- `:2068` `glink-edge/fastrpc` present, `label = "sdsp"`,
  `qcom,non-secure-domain`, `compute-cb@1..3` with `iommus = <&apps_smmu 0x5a1..0x5a3>`;
  **no `memory-region`, no `qcom,vmids`**.
- `:732` `reserved-memory` has no FastRPC heap.
- No sensor node, no SLPI bus/pinctrl node — correct, none is AP-visible.

Stock OEM confirmation from this unit (`stock-fdt4.txt`): downstream
`reserved-memory/adsp_region` is exactly a 16 MiB `shared-dma-pool`,
`alloc-ranges 0..0xffffffff`, alignment 4 MiB, `reusable` (`:16880-16886`), used
by `/soc/qcom,msm-adsprpc-mem` (`:2986-2988`); downstream `msm_fastrpc` has
`qcom,fastrpc-adsp-audio-pdr` (`:2989-2994`) and the sdsp compute contexts are
cb13..cb15 with iommus 1441..1443 = 0x5a1..0x5a3 (`:3056-3071`); stock
`slpi_pinctrl@02b40000` exists but is `status = "disabled"` (`:8322-8326`);
downstream `qcom,msm-ssc-sensors` is `okay` (`:2776-2780`) but that is a
downstream-only driver.

### 2.4 Is REFPORT patch 0017 required on 7.0.0? — **yes**

The 7.0.0 code path is textually identical to the reference tree:
`fastrpc_get_args()` (`fastrpc.c:986`) sets `ctx->msg_sz` (`:1006`) and then
chooses `fastrpc_buf_alloc()` when `sctx->sid` is non-zero (`:1008-1011`). For
the sensors PD that mapping folds the session id into the upper address bits
(`fastrpc.c:467`, `fastrpc_buf_alloc`), which is the behaviour the reference
port records as either a clean SMMU fault at `0x1fffff000` or, with a reachable
address, an interconnect stall ending in a SoC watchdog reset (REFPORT
PLAN.md:272; hotdog r168/r172). Patch 0017 routes `SENSORS_PD` to
`fastrpc_remote_heap_alloc()`, i.e. the reserved pool attached to the rpmsg
channel device (`fastrpc.c:473-479`), which requires the DT `memory-region`
from §2.3. Ported and dry-run verified: `patches/kernel/sensors/`.

Nothing else is required (no PDR support in 7.0 fastrpc, no SCC clock, no
SLPI pinctrl, no new IIO driver).

## 3. GM1901 sensor inventory — what is known and what is not

There is **no OBSERVED inventory** for this unit yet: the parts are not in the
AP device tree, and the stock SSC config/registry live on the `vendor` and
`persist` partitions, which were not dumped. What exists:

1. **Platform identity OBSERVED**: `/proc/cmdline` on this unit carries
   `androidboot.prjname=18857`, `androidboot.project_codename=guacamoleb`,
   `androidboot.platform_id=339`, `platform_name=SM8150`, PMIC PM8150
   (`docs/evidence/2026-11-20-phase0/device-dump/README.md:47-58`).
   The stock SSC config files gate on `hw_platform` + `soc_id` only; `soc_id 339`
   and `hw_platform MTP` are what all SM8150 phone configs accept, e.g.
   `firmware/sensors/config/msmnile_tcs3701.json` (`soc_id ["339",...]`) and
   `msmnile_lsm6dsm.json` (`soc_id [...,"339",...]`) in
   `artifacts/ksrc/tmp/github/hotdog-linux-bringup/firmware/sensors/config/`.
   So the generic msmnile config set matches this SoC. (OBSERVED gating + configs.)
2. **Parts, INFERRED from REFPORT + platform**: REFPORT PLAN.md:275 and hotdog's
   registry/ULog forensics (`docs/evidence/2026-08-10-slpi-sensor-dsp.md:1064-1079`)
   give the same table for both sibling boards:

| Part | Function | Transport (DSP-owned) | IRQ | Rail |
|---|---|---|---|---|
| LSM6DSM (`sns_lsm6dsm`) | accelerometer + gyroscope | SPI instance 2, CS0, 9.6 MHz | 132 | `sensor_vddio` |
| STK2232 (`sns_stk2232`) — **supersedes the REFPORT TCS3701 row** | ambient light + proximity | I2C instance 3, `slave_config` 87, 400 kHz (OEM config) | 117 | `sensor_vdd`/`sensor_vddio` |
| MMC5603x (`sns_mmc5603x`) | magnetometer | I2C instance 1, slave `0x30` | — | same |
| AK0991x (`sns_ak0991x`) | magnetometer alternative observed on hotdog at `0x0c` | I2C instance 1 | — | same |
| SX9324/SX932x (`sns_sx932x`) | SAR (proximity, on-change) | I2C instance 3 | — | same |

   TCS3701 config detail from `msmnile_tcs3701.json`: ALS `fac_cal scale 1000`,
   `rowcoe 70`; prox `near_threshold 200`, `far_threshold 150` (raw counts).
   These are **raw ALS counts**, not lux; the SSC driver converts, and
   iio-sensor-proxy reports lux (REFPORT observed 20/262 lux).
3. **The only definitive source** is this phone's stock data: `vendor`
   `/etc/sensors/config/*.json` + `/etc/sensors/sns_reg_config`, `dsp`
   `/sdsp/*`, `persist` `/sensors/registry/registry` (438 files). These are
   read-only reads from the phone (owner-authorized), exactly like REFPORT's
   `scripts/extract_sensor_files.sh`; the first hardware-plan step.
4. **NOT established**: whether GM1901 (OnePlus 7, not Pro) ships exactly this
   set. The 7 and 7 Pro share the SM8150 mainboard family, but the sensor set
   must be confirmed from the unit's own config. Treat every part name in the
   table above as INFERRED until step 1 of `docs/sensors/hardware-plan.md`.

Also note the OPlus virtual sensors in the stock DTBO
(`stock-dtbo1.txt` fragment@56 `oplus_sensor`: `gsensor`, `msensor`,
`pickup_detect`, `lux_aod`, `fp_display`, `free_fall`, `tp_gesture`,
`camera_protect`). Those are OEM Linux/android abstractions, not part names;
they do not identify hardware.

**Project number correction.** REFPORT's registry service reads
`androidboot.project_name` and defaults to `18821` (7 Pro). This unit's
bootloader exposes **`androidboot.prjname=18857`** and `oplus,dtsi_no 18857`
(OBSERVED). The served `project_info/project_name` must come from
`androidboot.prjname` (or the DT `oplus,dtsi_no`), value `18857`, otherwise the
DSP is served the 7 Pro project number.

## 4. Dependency chain (verified shape)

```
firmware: qcom/sm8150/oneplus7/slpi.mdt + slpi.bNN   (+ slpir.jsn, slpius.jsn for pd-mapper)
        │  PAS by qcom_q6v5_pas (SCM), pas_id 12, lcx/lmx proxy domains
        v
remoteproc@2400000  SLPI "dsps"  [status must be okay; firmware-name set]
        │  glink-edge, remote-pid 3, mbox apss_shared 24
        v
/dev/fastrpc-sdsp  (qcom,fastrpc, label "sdsp", compute-cb@1..3 SIDs 0x5a1..0x5a3)
        │  needs: DT memory-region (16 MiB pool <4 GiB) + qcom,vmids <3 5 6>
        │  and kernel patch 0017 so the sensor PD's messages come from that pool
        v
hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -R /usr/share/qcom/<device tree>
        │  first FastRPC attach creates the SSC sensor PD; then file server
        │  serves registry/config/socinfo/project_info (and takes write-backs)
        v
SSC sensor core  — QRTR node (9 on hotdog), QMI service 400 "Snapdragon Sensor Core"
        │  in-kernel QRTR name service (CONFIG_QRTR=m, net/qrtr); in-kernel
        │  qcom_pd_mapper needs slpir.jsn/slpius.jsn installed with the firmware
        v
libssc (QMI@QRTR client)  ── links inside iio-sensor-proxy 3.9 -Dssc-support=enabled
        v
iio-sensor-proxy (D-Bus net.hadess.SensorProxy: HasAccelerometer/HasAmbientLight/
        HasProximity, AccelerometerOrientation, AmbientLightLevel, ProximityNear)
        v
consumer: compositor (Phosh REFPORT) | our Sxmo/sway needs its own daemon (§6)
```

Ordering constraints (REFPORT + hotdog, all INFERRED for this unit until tested):
`pd-mapper` maps present before the DSS/SSC service registration; registry
populated before `hexagonrpcd` attaches; `/dev/fastrpc-sdsp` present before
both; ~8 s for the SSC to enumerate before `iio-sensor-proxy` starts; the PD is
created once per boot and the SLPI is not hot-restartable.

## 5. What is missing on this project

| # | Item | Where | Notes |
|---|---|---|---|
| 1 | DT: pool + `memory-region` + `qcom,vmids`; `remoteproc@2400000` okay + `firmware-name` | `dts/drafts/sensors.dtsi` (this recon) | compiles against `base-working.dtsi`, verified |
| 2 | Kernel patch 0017 | `patches/kernel/sensors/` | dry-run PASS |
| 3 | SLPI firmware + PD maps in the firmware bundle | `artifacts/firmware/guacamoleb-bundle/qcom/sm8150/oneplus7/` | must add `slpi.mdt`, `slpi.bNN`, `slpir.jsn`, `slpius.jsn`; extraction path in §7 |
| 4 | Served tree data | new device package file | `sensors/config` + `sns_reg_config` from stock `vendor`, `sdsp/` from `dsp`, registry imported from `persist` on first boot |
| 5 | `hexagonrpcd` (+ fastrpc user/group, `10-fastrpc.rules`) | package | build with REFPORT's 4 patches; OpenRC `hexagonrpcd-sdsp.initd` exists in REFPORT and is directly reusable |
| 6 | `iio-sensor-proxy` built with libssc | package | pmOS ships it SSC-enabled; REFPORT patch 0001 recommended, not strictly required for a late-starting consumer |
| 7 | udev rules: fastrpc perms, mount matrix; OpenRC ordering scripts | device package | port `10-fastrpc.rules`, `61-…mount-matrix.rules`, and replace the systemd `90-…sensors.rules`/drop-in with OpenRC `start_pre` wait loops |
| 8 | Auto-rotate consumer in Sxmo/sway | userland | see below; no compositor support today |
| 9 | Auto-brightness consumer | userland | see §6 |

## 6. Brightness Sensor (ambient light) — dedicated section

### 6.1 Hardware and driver path

- Part: **TCS3701 in REFPORT; superseded for this unit by the §7 OEM vendor
  configuration evidence, which points at the STK3x3x family** (Sensortek
  ALS/PS). The part sits behind the SSC on the DSP's I2C instance 3, IRQ 117
  (INFERRED; config evidence in §3/§7). The exact part must be confirmed from
  the per-unit `persist` sensor registry.
- **No mainline driver exists** (OBSERVED source: nothing in `drivers/iio/light`,
  no `tcs3701` symbol under `drivers/`; `stk3x1x` is absent too, but irrelevant —
  the part is not on an AP I2C bus and the DT names no bus for it).
  Therefore the only route is the SSC path from §4; the ALS appears to
  Linux as a D-Bus property, never as `/sys/bus/iio`.
- `iio-sensor-proxy` with libssc (`drv-ssc-light.c`) claims the SSC `als`
  sensor and publishes `net.hadess.SensorProxy.AmbientLightLevel` (lux, double).
  REFPORT measured ~20 lux in a dim room and 262 lux under a lamp with
  `monitor-sensor --light`, i.e. a usable signal (REFPORT OBSERVED).

### 6.2 How the reference port consumed it

REFPORT used **Phosh**, which implements automatic brightness itself: it claims
the "ambient" sensor from `net.hadess.SensorProxy` and follows the GNOME key
`org.gnome.settings-daemon.plugins.power ambient-enabled` (default `false`;
set to `true` it follows the ALS). Nothing else was needed (REFPORT
PLAN.md:282-283). That is a compositor feature we do not have.

### 6.3 What our session can use instead (Sxmo 1.16 on sway 1.12 / wlroots 0.20)

OBSERVED from this project's Sxmo result
(`docs/evidence/2026-11-25-sxmo-phone-session-result.md`):

- The panel's backlight **is** a standard Linux backlight class device:
  `/sys/class/backlight/ae94000.dsi.0`, `max_brightness 1023`,
  `actual_brightness 1023` (journal; `docs/internal-display-test-plan.md:72`
  already lists "brightness can be set" as a check). So the actuator side
  is solved with a sysfs write; `brightnessctl`/`light` are convenience
  wrappers (INFERRED; plain `echo` always works).
- **sway/wlroots has no brightness control.** The output properties are
  mode/scale/transform/adaptive-sync; `swaymsg output … brightness` does not
  exist and `wlr-randr` exposes no brightness either (UPSTREAM wlroots API, no
  output brightness protocol in 0.20). D-Bus `net.hadess.SensorProxy` is only
  a sensor source; nothing in Sxmo 1.16 or sway consumes it.
- Sxmo has **no** ambient-light hook. It has a config/hook mechanism
  (`~/.config/sxmo/`, `sxmo_hook_*`, userscripts menu) and runs user `exec`
  lines from the sway session; that is the integration point.
- Candidate tools evaluated:
  - `clight` — **rejected**: reads IIO illuminance directly; there is no IIO
    light device here, so it would see nothing.
  - `wlsunset`/`gammastep` — colour temperature only, not backlight.
  - `swayidle` — idle only.
  - **Custom daemon** — the realistic option.

**Recommended design (UNTESTED):** a small user daemon started from the Sxmo
session that pipes `monitor-sensor --light` (REFPORT's own test tool; expect
`Light changed:` lines carrying lux) or reads the D-Bus property, then writes
`/sys/class/backlight/ae94000.dsi.0/brightness` through a curve with:
- clamp `[min_brightness_floor .. 1023]` (never 0 — the panel is the only output);
- lux → percent curve with hysteresis and a ~2 s debounce (REFPORT's proxy
  wedged once with concurrent claims; one reader only);
- a hard off switch / manual override (Sxmo menu: fixed brightness steps) so a
  wedged proxy cannot lock the screen dark;
- restart-safety: `monitor-sensor` may not be available before the proxy is
  enumerated (8 s chain in §4), so the daemon must retry, not exit.
The D-Bus variant needs `gdbus`/`busctl` on the image (glib is present in
practice; INFERRED — verify at test time). `monitor-sensor` avoids that
dependency and was proven on REFPORT hardware.

### 6.4 Proximity (same part)

The TCS3701 also exposes proximity through the SSC; `iio-sensor-proxy` reports
`HasProximity` and `ProximityNear` (near/far thresholds are in the SSC config,
raw 200/150). On REFPORT it reported `near: 0` and was never stimulated; on the
7T Pro the SEE proximity stayed silent and OxygenOS used an ultrasonic ADSP
path instead (REFPORT PLAN.md:284). For guacamoleb this is **UNTESTED**; it only
matters for in-call screen blanking (call audio is not up yet), and it is a
secondary acceptance item for the Brightness Sensor row.

### 6.5 Proposed README row (for the Lead to insert; README is out of this task's scope)

`| Brightness Sensor (ambient light) | ⏳ Not tested | SLPI SSC ALS (TCS3701) via hexagonrpcd/libssc → iio-sensor-proxy; backlight written through /sys/class/backlight/ae94000.dsi.0 by a session daemon | No native Linux ALS sample or auto-brightness validation recorded on this unit |`

`docs/hardware-support-roadmap.md` already covers light/proximity inside the
Sensors row ("Validate light/proximity and other identified sensors
individually with physical stimuli"), so no roadmap edit is needed.

## 7. Firmware extraction path for the sensor DSP (not executed)

Sources available offline: the OOS 11/12 OTA zips (fetched by
`tools/firmware/fetch-otas.sh`, kept in the private container workspace; see
`tools/firmware/README.md`) and the LineageOS 24 zip
`artifacts/lineageos/lineage-24.0-20261115/lineage-24.0-20261115-nightly-guacamoleb-signed.zip`.
The existing bundle (`artifacts/firmware/guacamoleb-bundle`) contains only
`modem.*`, `modem{r,uw}.jsn`, `wlanmdsp.mbn`, `ath10k` — **no SLPI files**.

Exact path, following `tools/firmware/extract-bundle.sh` (same partition, same
extractor, no new tooling):

```sh
# inside the pmos-build container (payload extractor + loop mounts)
python3 /root/port/tools/payload_extract.py oos11.zip out11 modem
mount -o loop,ro -t vfat out11/modem.img /mnt/fw11
ls /mnt/fw11/image/slpi.mdt /mnt/fw11/image/slpi.b* /mnt/fw11/image/*.jsn
cp /mnt/fw11/image/slpi.mdt /mnt/fw11/image/slpi.b* out11/
cp -f /mnt/fw11/image/slpir.jsn /mnt/fw11/image/slpius.jsn out11/ 2>/dev/null || true
umount /mnt/fw11
# then extend tools/firmware/build-bundle.sh with:
#   cp -f extracted/oos11/slpi.mdt extracted/oos11/slpi.b* "$D/"
#   cp -f extracted/oos11/slpir.jsn extracted/oos11/slpius.jsn "$D/"
```

REFPORT records the 7T Pro/7 Pro image as `SLPI.HY.2.2-00083` from OOS 11 and
warns that `2.2-00121` did not instantiate the LSM6DSM; identify the version in
the extracted `.mdt` (`strings slpi.mdt | grep QC_IMAGE_VERSION_STRING`) and
record the hash before installing. The `persist`-registry import and the
`vendor`/`dsp` file tree are read-only phone reads, not OTA extractions
(REFPORT `device/testing/device-oneplus-guacamole/guacamole-sensors-registry`
and `scripts/extract_sensor_files.sh`).

## 8. Open questions / missing evidence (for the Lead)

1. **Unit sensor inventory** — needs a bounded read-only read of `vendor`
   `/etc/sensors/config`, `sns_reg_config`, `dsp` `/sdsp` and `persist`
   `/sensors/registry`. Nothing here substitutes for it. (INFERRED parts remain
   inferred until then.)
2. **Mount matrix for guacamoleb** — REFPORT's value is for the 7 Pro
   (180° about Z). Do not copy it as a fact; derive it from the accelerometer
   under known physical orientations (hardware plan step 5).
3. **7.0.0 FastRPC behaviour with the sensor PD** — the patch is ported, but
   7.0.0 refactored fastrpc (rpmsg/channel ctx, `__fastrpc_buf_alloc`); the
   attach must be proven on hardware before any calibration work.
4. **`pd-mapper` + `slpir.jsn`/`slpius.jsn`** — needed for the SSC service to
   publish (hotdog); verify in `dmesg`/`qrtr-lookup` on first boot.
5. **Auto-rotate and auto-brightness consumers** — both must be written for
   Sxmo/sway; the ACCEPTANCE side (physical orientation, light stimulus) is in
   `docs/sensors/hardware-plan.md`.

## 9. Offline verification done for this recon

- DT fragment compiles against the verified base tree and produces the intended
  nodes (bare `dtc` in `dtc:local`; wrapper `dts/drafts/sensors-check.dts`):
  `remoteproc@2400000` `status="okay"` + `firmware-name`;
  `fastrpc` `memory-region` + `qcom,vmids = <3 5 6>`; new
  `fastrpc-shared-pool` 16 MiB / 4 MiB alignment / `alloc-ranges 0..0xffffffff`;
  `compute-cb@1..3` and `qcom,non-secure-domain` intact.
- Kernel patch dry-run PASS (offset +51) — `patches/kernel/sensors/README.md`.
- No kernel build, no device contact, `build/kernel-src` untouched.

## 7. Evidence update 2026-11-25 — OEM sensor configs extracted (no device contact)

`tools/firmware/extract-subsystem-firmware.py` successfully rebuilt the LineageOS
24.0 20261115 `vendor` partition read-only and dumped `/etc/sensors/` (65 JSON
configs + `sns_reg_config`), producing `guacamoleb-sensors-20261115.tar.gz`
(83 files, SHA-256 `9fa7cf292c79abc2d8569b9ca2568d217fe8b397a152cae01eb2d64aabcb8dc3`).
These are **OEM configuration files observed in the vendor image shipped for this
device family** — not yet hardware evidence on this unit.

What the configs say:

| Sensor | Evidence | Identity state |
|---|---|---|
| Accel + gyro | `lsm6dsm_0.json`, `lsm6dsm_0_8g/16g.json`, `msmnile_lsm6dsm.json` | **LSM6DSM** (unchanged, now OBSERVED in OEM config) |
| Magnetometer | per-unit persist registry: `mmc5603x_0_platform.mag.fac_cal_3.corr_mat` is a real non-identity matrix; the ak0991x matrix is the identity placeholder (OBSERVED 2026-11-26, §8) | **MMC5603x** (OBSERVED) |
| ALS + proximity | per-unit persist registry: `devinfo.als` / `devinfo.ps` point at `stk2232_0_platform.als/ps.fac_cal` (OBSERVED 2026-11-26, §8); vendor image also ships stk2232/stk2x2x/stk2x3x configs | **STK2232** (Sensortek), **OBSERVED**; the earlier TCS3701 assumption from the 7 Pro is refuted for this unit |
| SAR / other | `sx932x_0.json`, `ak991x_*.json`, `bmi160_0.json` | configs present in the shared image; not asserted for GM1901 |

Consequences:

* The brightness implementation is unchanged functionally: `iio-sensor-proxy`
  consumes whichever SSC `als` sensor the registry exposes, and the
  auto-brightness daemon writes the same backlight. Only the part name in docs
  changes.
* **Done 2026-11-26**: the per-unit `persist/sensors/registry` was read
  read-only (owner-authorized, `debugfs`, never mounted); it confirms
  **STK2232** ALS/PS, **LSM6DSM** accel/gyro and **MMC5603x** magnetometer.
  See §8. Everything hardware remains UNTESTED until the SSC actually
  enumerates on a booted subsystem kernel.
* The SLPI **version** note still applies: the extracted set is
  `SLPI.HY.2.2-00121`; if the SSC does not bring up the sensors, retry with an
  OOS 11 SLPI (`2.2-00083`), per the reference-port observation.

## 8. Per-unit persist registry (OBSERVED 2026-11-26)

`/dev/disk/by-partlabel/persist` was opened **read-only** with `debugfs`
(no mount) on the running device and `/sensors/registry` was dumped into
`/tmp`; the 442-file, 118 KiB tree is archived at
`artifacts/evidence/2026-11-26-persist-registry/`. This is per-unit factory
calibration data, i.e. the strongest offline part-identity evidence available.

The four `devinfo.*` files name the calibration path the board actually uses:

| File | `cal_path` | Part |
|---|---|---|
| `devinfo.als` | `stk2232_0_platform.als.fac_cal` | **STK2232** ambient light |
| `devinfo.ps` | `stk2232_0_platform.ps.fac_cal` | **STK2232** proximity |
| `devinfo.gsensor` | `lsm6dsm_0_platform.accel.fac_cal.bias` | **LSM6DSM** accelerometer |
| `devinfo.gyro` | `lsm6dsm_0_platform.gyro.fac_cal.bias` | **LSM6DSM** gyroscope |

Magnetometer: `mmc5603x_0_platform.mag.fac_cal_3.corr_mat` holds a real
non-identity per-unit correction matrix
(`0.9681, 0.2494, 0.0210; 0.1494, 1.2202, -0.0124; 0.1793, -0.1458, 1.1901`),
while `ak0991x_0_platform.mag.fac_cal_2.corr_mat` is the identity placeholder
→ **MMC5603x** is the calibrated part.

`registry/sns_reg_config` also lists the SSC config files selected for this
build (`msmnile_lsm6dsm_0.json`, `msmnile_stk2232_0.json`, `mmc5603x_0.json`,
`msmnile_sx9324.json`, …); SX9324 SAR config exists but the part is not
asserted present here.

Consequences for the userspace package:

* The sensor registry import in `guacamoleb-sensors-registry` reads exactly this
  tree, and the served root `project_info` (18857) matches the stock value, so
  the SSC should load the same configuration the stock firmware used.
* `iio-sensor-proxy` will expose `AmbientLightLevel`, accelerometer,
  gyroscope and magnetometer; the auto-rotate mount matrix and
  auto-brightness tuning remain the only INFERRED/UNTESTED user-space pieces.
* If the extracted LineageOS SLPI (`2.2-00121`) does not enumerate these
  sensors, regenerate the firmware bundle from an OOS 11 OTA (`2.2-00083`) as
  noted above; that is a firmware-image variable, not a registry mismatch.

Hardware status: part identities **OBSERVED**, all sensor functions still
**UNTESTED** on a booted subsystem kernel.

## 2026-11-26 hardware result (session 002)

- The SSC path is up end to end at the firmware level: SLPI remoteproc running,
  `/dev/fastrpc-sdsp`, QRTR service 400 ("Snapdragon Sensor Core service"),
  and the DSP writes its registry through hexagonrpcd
  (`/var/lib/guacamoleb/sensors/registry/sns_reg_config`, 7 255 B of JSON).
- The userspace file server matters: with the distro read-only
  `hexagonrpcd 0.4.0-r3` the DSP cannot write `sns_reg_version`, and with the
  hotdog patch set it dies with `Unsupported handle: 4294967295`. The nura
  patch set (writable files + fremove + 64 KiB listener input + extended
  frename, built here as `0.4.0-r17`) keeps running and serves the registry,
  but `ssccli` and `iio-sensor-proxy` still fail every sensor with
  `UNKNOWN`/`HasAccelerometer=false`. The remaining suspect is the
  hexagonrpcd directory/readdir emulation (`Could not read file: Is a
  directory`) or a missing SSC "registry ready" handshake; compare with the
  nura reference once its exact libssc/hexagonrpcd pair is reproduced.
- **Status:** sensors FAILED on 2026-11-26; auto-brightness and auto-rotate
  remain blocked. Do not restart hexagonrpcd after it has attached to the
  sensor PD - the PD is created on the first attach only.
