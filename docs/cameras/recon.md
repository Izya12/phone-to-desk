# Cameras on OnePlus 7 (guacamoleb / GM1901, SM8150) — reconnaissance

Status: **offline research + draft artifacts only. No device contact, no boot,
no capture.** Every claim is labelled `OBSERVED` (this unit's own stock data),
`UPSTREAM` (mainline 7.0.0 tree in `build/kernel-src`, read-only), `REFPORT`
(the two reference projects), `INFERRED` (stated basis) or `UNTESTED`.

Companion artifacts:

| Artifact | Purpose |
|---|---|
| [dts/drafts/camera.dtsi](../../dts/drafts/camera.dtsi) | mainline-style DT fragment (camss, CCI, pinctrl, rails, 3 slots, lens, flash) |
| [dts/drafts/camera-check.dts](../../dts/drafts/camera-check.dts) | scratch top-level used only to compile the fragment with bare dtc |
| [patches/kernel/camera/](../../patches/kernel/camera/) | 17 ported patches + `series`; all apply in order to 7.0.0 |
| [hardware-plan.md](hardware-plan.md) | later, owner-authorised hardware validation plan |

Reference repositories read (local clones under `artifacts/ksrc/tmp/github/`):
`guacamole_nura` (OnePlus 7 Pro, 6.17 — the actual camera-working port;
`docs/PLAN.md` §Camera, patches 0025–0047), `hotdog-linux-bringup` (OnePlus
7T Pro, 6.16/6.17 — the origin of the series: `docs/camera-port-plan.md` and
`docs/evidence/2026-08-0*` camera journals, patches 0055–0139),
`oneplus7pro-postmarketos` (same generation, not separately used).

---

## 1. What this unit physically has

### 1.1 The decisive evidence

This unit's own stock DTBO (`artifacts/displayport/20261121-1640/dtbo-entry-1.dtb`,
`oplus,dtsi_no = 0x49a9` = 18857, `oplus,pcb_range = 12..55`) contains **two**
camera layouts:

* `fragment@47` — the generic seven-slot Qualcomm layout, shared vendor image;
* `fragment@119` — the board-specific layout with **three** `qcom,cam-sensor`
  nodes. `__fixups__` binds both fragments to the same target
  (`cam_cci0 = /fragment@47:target:0, /fragment@119:target:0`), so the later
  fragment supplies the real board nodes.

`fragment@119` is therefore the physical layout: **two rear + one front**.
This refutes the OnePlus 7 Pro assumption (four cameras, pop-up front) and the
"ultra-wide IMX481 / telephoto S5K3M5" expectation: those parts are the 7 Pro's,
not this board's.

### 1.2 Slot map (OBSERVED wiring, sensor identity INFERRED/UNPROVEN)

All pin numbers below are from `fragment@119` `gpios`/`gpio-req-tbl-label` and
its `__fixups__` regulator bindings; the decoded tree is
`docs/cameras/evidence/dtbo1-decoded.dts` (decoded from `artifacts/displayport/20261121-1640/dtbo-entry-1.dtb`) (lines
~9010–10100).

| Slot | Role | CSIPHY | CCI | MCLK | Reset | Analog enable | Digital rail | AF / OIS | Sensor |
|---|---|---|---|---|---|---|---|---|---|
| 0 | main rear | 1 | CCI0 master 1 (i2c-bus@1) | MCLK1, TLMM14, 19.2 MHz | TLMM30 | TLMM11 (`CAM_VANA_0`), TLMM29 (`CAM_VANA2_0`), TLMM25 (`CAM_PVDD`) | TLMM24 (`CAM_VDIG`) switching PM8150L **SMPS8** 1.352 V | LC898217XC @0x72 (INFERRED), VAF switch TLMM35 from BOB, OIS | **IMX586** (INFERRED: same 48 MP module family as 7 Pro; 0x1a, C-PHY 3-trio 698 MHz) |
| 1 | second rear | 0 | CCI0 master 0 (i2c-bus@0) | MCLK0, TLMM13, 19.2 MHz | TLMM28 | TLMM148 (`CAM_VANA_1`) | PM8150L GPIO2 (`CAM_VDIG_1`) switching PM8150 **SMPS4** 1.8 V | none (fixed focus) | **5 MP depth class, model UNKNOWN**; public 7 (non-Pro) knowledge says GC5035 — local evidence does not name it; no mainline driver |
| 2 | front | 2 | CCI1 master 0 (i2c-bus@0) | MCLK2, TLMM15, 19.2 MHz | TLMM12 (`CAM_RESET2`) | PM8150L GPIO12 (`CAM_VANA_2`) | PM8150L GPIO1 (`CAM_VDIG_2`) switching PM8150L SMPS8 | none (fixed focus, no pop-up on this board) | **IMX471** (INFERRED: 16 MP part shared with 7 Pro front module; 0x10, D-PHY 4-lane ~525 MHz) |

Rails (OBSERVED via the overlay fixups): `cam_vio` = PM8150L **LDO1** (1.8 V),
`cam_vana` = PM8150L **BOB** (3.0–3.96 V, sensor asks 3.3 V), `cam_vaf` =
PM8150L BOB through a GPIO load switch. All three rails already exist in the
base working DT (PM8150L LDO1/SMPS8/BOB); PM8150 SMPS4 is the one rail the
mainline `sm8150.dtsi` never described, so the draft adds it.

Slot 3/CSIPHY3 is unused. CCI block 0 uses TLMM 17/18 (bus 0) and 19/20
(bus 1); block 1 uses 31/32 and 33/34. The stock overlay gives 19.2 MHz MCLK
for all three slots (`clock-rates = <0x0124f800>`).

### 1.3 Confidence

| Conclusion | Label | Confidence |
|---|---|---|
| Exactly three cameras; two rear + front; no pop-up | OBSERVED (fragment@119 + `__symbols__`: `actuator_rear_0/1`, `ois_rear_0/1`, three `cam-sensor`) | high |
| Main slot = CSIPHY1 / CCI0 m1 / MCLK1 / 19.2 MHz / AF+OIS+flash | OBSERVED | high |
| Main sensor = IMX586 | INFERRED (7 Pro module family; 48 MP class; slot has OIS+AF+flash) | high, needs chip-ID read |
| Second rear = 5 MP depth class, fixed focus | INFERRED (1.8 V VDIG, no actuator, no OIS, second rear on the non-Pro) | medium |
| Second rear model = GC5035 (vs S5K5E9) | INFERRED from public device knowledge only | **low — unproven, must be read from the part** |
| Front = IMX471 | INFERRED (16 MP front part shared with 7 Pro) | medium-high |
| Main link is 3-trio C-PHY 698 MHz | REFPORT (working 7 Pro on same module family) | medium; verify by capture |
| VANA/VDIG/PVDD GPIO polarity (TLMM) | INFERRED (stock pinctrl only muxes; hotdog found PMIC enables active low) | low per pin; see plan M2 |

Gap to state explicitly: the vendor camera DTSI that would name the modules
(`sm8150-oem-camera-guacamoleb.dtsi`) is **not** in the partial vendor source
snapshot (`artifacts/ksrc/tmp/vendor24/` has only thermal/regulator dtsi —
`guacamoleb-overlay-t0.dts` includes the missing file by name). Only a
powered chip-ID read on hardware can settle slot 1 and confirm slot 0/2.

---

## 2. Kernel 7.0.0 baseline (UPSTREAM, exact evidence)

| Component | State in `build/kernel-src` | Evidence |
|---|---|---|
| CAMSS core | present, **no SM8150**: versions 8x16/8x39/8x53/8x96/2290/8300/8775P/660/845/6150/8250/8280XP/7280/8550/8650/X1E80100 only | `drivers/media/platform/qcom/camss/camss.c:5106–5335` |
| CAMSS binding | one YAML per SoC; `qcom,sdm845-camss.yaml` is `compatible: const`; **no `qcom,sm8150-camss.yaml`** | `Documentation/devicetree/bindings/media/` |
| CCI driver | present; CCI v2 table used by `qcom,sdm845-cci`; **no sm8150 compatible** | `drivers/i2c/busses/i2c-qcom-cci.c:832–845` |
| CCI binding | enum lists sdm670/sdm845/sm6350/sm8250/… but **not `qcom,sm8150-cci`** | `Documentation/devicetree/bindings/i2c/qcom,i2c-cci.yaml` (patch 0017 fixes this) |
| Camera clock controller | present and mainline: `camcc-sm8150.c`, `qcom,sm8150-camcc`, clock header with MCLK/CCI/CSIPHY/IFE ids and GDSC indices | `drivers/clk/qcom/camcc-sm8150.c`, `include/dt-bindings/clock/qcom,sm8150-camcc.h` |
| Camera DTS nodes | `sm8150.dtsi` has **no** camss/cci/csiphy nodes; camcc, camnoc-virt, mmss-noc, config-noc, mc-virt, apps-smmu exist | `arch/arm64/boot/dts/qcom/sm8150.dtsi:3838` (camcc only) |
| S5K3M5 | **present already** (`drivers/media/i2c/s5k3m5.c`), i.e. the reference sensor patch is upstream/reversed; patch 0035 of the nura series reports "Reversed (or previously applied)" | dry-run of `0025–0047` against 7.0 |
| IMX586 / IMX481 / IMX471 / LC898217XC / AK7374 | **absent** | `drivers/media/i2c/` listing |
| DSC / drm-msm GEM dma-buf fix | **already upstream** (`drm/msm: Fix GEM free for imported dma-bufs` reversed), so nura patch 0047 is not needed | dry-run of nura 0047 |
| GC5035 / S5K5E9 depth drivers | absent (no `gc5035.c`, no `s5k5e9.c`) | `drivers/media/i2c/` |
| Working base DT | no camss/cci/csiphy nodes at all in `dts/guacamoleb/base-working.dtb`; camcc/icc nodes are present but camcc has no phandle (path reference used) | `python tools/bringup/dt_query.py` |

Consequence: **the whole backend must be added** — driver patches + DT nodes +
CCI/CAMSS bindings. Nothing is already wired for SM8150.

---

## 3. Reference implementations, patch by patch

Source series: nura `device/testing/linux-postmarketos-qcom-sm8150/0025–0047`
(6.17, board DTS hunks stripped) and hotdog `linux-oneplus-hotdog-mainline616`
`0055–0139` (6.16, origin of the same work, contains the hardware journals).
Risk language: what breaks if the change is missing, from the reference
projects' own hardware results.

### 3.1 Ported into `patches/kernel/camera/` (apply order = `series`)

| # | Patch | What / why | Risk if missing |
|---|---|---|---|
| 0001 | camss: add SM8150 support | resource tables: 4 CSIPHY (3ph-1.0 initially), 2 CSID (gen2), 2 VFE (170), `qcom,sm8150-camss`, version `CAMSS_845`; lite instances omitted | no driver bind, no media graph |
| 0002 | camss: SM8150 own CSIPHY generation | adds `CAMSS_8150` = 845 everywhere but the lane table, which becomes the v1.1 (`lane_regs_sc8280xp`) sequence; vendor DT declares every SM8150 CSIPHY `qcom,csiphy-v1.1` vs SDM845's v1.0 (272 vs 440 register writes) | REFPORT symptom: sensor transmits, CSID configured correctly, but CSID latches per-lane receive errors and no frames decode |
| 0003 | camss: report VFE interrupt status | debug print of VFE status/bus registers, refcount-limited | none functional; needed for the reference diagnostic trail |
| 0004 | camss: keep SM8150 DMA in range | narrows the DMA mask so allocations stay inside the vendor IFE `iova-region-start 0x7400000 / len 0xd8c00000` | REFPORT: buffers land above 0xe0000000 outside the described region (not by itself the pixel-loss cause) |
| 0005 | camss: vote camera NoC bandwidth | `resources_icc` for `cam_ahb`, `cam_hf_0_mnoc`, `cam_sf_0_mnoc` | REFPORT: SM8150 templated from SDM845 declared no icc paths; kept as correct description even though it did not fix black frames |
| 0006 | camss: SM8150 CAMNOC QoS | programs CAMNOC QoS registers | quality-of-service; no regression noted |
| 0007 | camss: internal CAMNOC path vote | fourth path `cam_hf_0_camnoc` on `camnoc_virt` | same family as 0005 |
| 0008 | camss: HF AXI bridge clock | requests `gcc_camera_axi` (GCC_CAMERA_HF_AXI_CLK) in the VFE resource tables; downstream CPAS enables it before any client | REFPORT: HF path from CAMNOC to memory gated; "disconnected target" |
| 0009 | camss: SM8150 C-PHY support | C-PHY trio configuration/validation in CSIPHY + CSID for 3-lane trios; main camera on 7 Pro is C-PHY | main camera link cannot be described as C-PHY |
| 0010 | camss: unwind failed stream starts | unwinds partially-started pipelines instead of leaking them | a failed STREAMON leaves the graph unusable until reboot |
| 0011 | i2c: Sony IMX586 | new sensor driver (mode 4000×3000-ish, 4-lane, 10-bit, exposure/gain controls, power sequencing incl. vana/custom1/custom2/vdig load vote) | main camera cannot bind |
| 0012 | i2c: IMX586 userspace metadata | completes controls/metadata expected by libcamera | libcamera may not instantiate/controls missing |
| 0013 | i2c: IMX471 front | new sensor driver, 4-lane D-PHY | front camera cannot bind |
| 0014 | i2c: LC898217XC lens actuator | new VCM driver (`onnn,lc898217xc`, vdd/vio supplies) + ak7375 resume fix | main AF cannot move; V4L2 focus control missing |
| 0015 | lc898217xc: documented ready transaction | uses the documented READY transaction instead of the vendor shortcut | flaky AF moves |
| 0016 | camss: hold VFE required-opp only while domain is on | runtime resume/suspend cycle of each VFE genpd device once camss RPM is enabled | **MMCX corner hazard** (see §4.1): first session after display idles fails `CSID reset timeout`, graph dead until reboot |
| 0017 | dt-bindings: i2c: add `qcom,sm8150-cci` | one-line enum addition so the DT fragment passes `dtbs_check` | binding warning only |

### 3.2 Deliberately **not** ported (with reasons)

| Reference patch | Reason |
|---|---|
| nura 0035/0036 (S5K3M5 + geometry) | 7.0 already contains the S5K3M5 driver (0035 reversed); board has no telephoto |
| nura 0039/0040 (IMX481 ultra-wide) | physically absent on GM1901 |
| nura 0042 (hotdog telephoto AF) | no telephoto |
| nura 0045 (AK7374 init) | no AK7374 module on this board |
| nura 0047 (drm/msm GEM free fix) | already upstream in 7.0 (reversed) |
| nura 0025–0047 board DTS hunks | already stripped by nura; DT handled by `dts/drafts/camera.dtsi` |
| hotdog 0056/0057 DTS hunks (camss/cci into `sm8150.dtsi`), 0059–0073, 0082–0088 rail/sequence patches, 0103–0124 pop-up motor/Hall | board-specific to hotdog/7 Pro; GM1901 rails differ (see §1.2) and front camera is fixed, not pop-up |
| hotdog 0139 flash DT | GM1901 flash LED block added directly in the draft DT |

### 3.3 How the port was verified (offline)

The reference patches were authored against 6.16/6.17 and were CRLF in this
checkout; all were converted to LF first. Three hunks needed real re-porting to
7.0 (the rest apply with ordinary offset/fuzz):

1. **compatible-table hunk of 0001** — 7.0 inserted `qcom,sm6150-camss`
   between sdm845 and sm8250; the SM8150 line was re-inserted against the 7.0
   table.
2. **Makefile hunk of 0013** — 7.0's `drivers/media/i2c/Makefile` no longer has
   the `imx334/335/355/412/imx481/imx586` run the 6.17 context assumed; the
   `imx471.o` line was re-inserted after `imx412.o`.
3. **camss_probe hunk of 0016** — 7.0 replaced `camss_of_parse_ports()` with
   `camss_parse_ports()`; the genpd cycle loop was re-inserted directly after
   `pm_runtime_enable(dev)`.

All 17 patches are then verified by applying them **in order** into a pristine
copy of the touched 7.0 files (4 camss files, `drivers/media/i2c/{Kconfig,
Makefile,ak7375.c}`, the CCI binding): **17/17 exit 0, no rejects, no fuzz**.
Matrix (also in `patches/kernel/camera/README.md`):

| patch | applies standalone to 7.0 | applies in series |
|---|---|---|
| 0001, 0003, 0004, 0006, 0007, 0009, 0010, 0011, 0014, 0016, 0017 | PASS | PASS |
| 0002, 0005, 0008 | needs prior 0001 (edits the tables/struct it adds) | PASS |
| 0012, 0013, 0015 | needs prior file-creating patch (0011/0014) / Makefile line | PASS |

Build-time checks (Linux kernel config) that the user-space/board image needs:
`CONFIG_SM_CAMCC_8150=m` (without it CAMSS defers forever: "Failed to
configure power domains: -110" — REFPORT first hardware result), then
`VIDEO_IMX586`, `VIDEO_IMX471`, `VIDEO_LC898217XC`, `VIDEO_AK7375` (kept as
dependency of the actuator series) and `V4L2_FLASH_LED_CLASS` for the PM8150L
flash. The CCI driver binds through the `qcom,sdm845-cci` fallback, so no
driver change is required beyond patch 0017.

---

## 4. Known hazards from the reference journals

1. **MMCX corner / CSID reset timeout** (REFPORT, nura PLAN.md:295, hotdog
   camera journals). After the display pipeline idles, MMCX drops to low SVS
   (64) and the first camera session fails with `CSID reset timeout` /
   `Failed to power up pipeline: -5`; the media graph stays dead until reboot.
   Fix: `required-opps` on IFE0/IFE1 (nominal, level 0x100) and TITAN_TOP
   (low SVS, 0x40) plus patch 0016 to park the vote while a VFE domain is off.
   The draft DT carries exactly those OPP path references.
2. **PMIC rail ordering can reset the SoC.** hotdog spent five hardware
   hypotheses on it (PM8009 LDO1/3/4); the resolution (`r92`) was **ordering**:
   VDIG enabled before the module's analogue path was physically connected
   caused a PMIC UVLO reset with nothing in ramoops. Enable VIO/VANA, then the
   external analogue gate, then VDIG, then MCLK, then release reset — the
   draft regulators/pinctrl are arranged for that order and the hardware plan
   makes it an explicit acceptance point.
3. **IMX586 exact power sequence** (REFPORT): TLMM29 (CUSTOM_GPIO1) high →
   VDIG on (1 ms) → PM8150L GPIO1 (CUSTOM_GPIO2) high → VIO on (1 ms) →
   MCLK 19.2 MHz (1 ms) → reset released (1 ms). The GM1901 slot has no
   PM8150L GPIO on the main camera; the equivalent line is one of
   `CAM_PVDD`/`CAM_VDIG`, which is why the draft maps `custom2` to TLMM25 as
   an explicit assumption (§1.3).
4. **CCI bus numbering is not stable across boots** (REFPORT): the four CCI
   buses register dynamically (`i2c-4..7` may permute). Never script by bus
   number; resolve via `/sys/bus/i2c/devices/*/name` or the DT path.
5. **Stale capture processes** hold the video node (`REQBUFS` fails `EBUSY`);
   kill them before re-testing.
6. **libcamera EGL debayer + imported dma-bufs** used to corrupt drm/msm and
   wedge reboot (nura 0047); that fix is already in 7.0, but raw-only sessions
   are still the safer first bring-up path.
7. **Camera 30 fps but zero pixels** was the long hotdog saga: CSIPHY v1.1 vs
   v1.0 (patch 0002), HF AXI gating (0008), CSID/VFE clock rates (600/847 MHz
   in the 0001 tables), IOVA range (0004). All of those are folded into the
   ported series; if frames are black on GM1901, consult
   `hotdog-linux-bringup/docs/camera-port-plan.md` §"Everything checkable is
   correct" before inventing new theories.
8. **Flash/torch** is a PM8150L LED-class device, not an I2C driver: enabling
   `led-controller@d300` gives `/sys/class/leds` torch/flash; reference torch
   worked in Phosh. Flash use from libcamera is a follow-up, not a bring-up
   gate.

## 5. Missing pieces and dependency order

```
(1) kernel build: CONFIG_SM_CAMCC_8150 + CAMSS series 0001-0010
(2) CCI series: patch 0017 + DT cci nodes -> /dev/media0 + 4 i2c buses
(3) one sensor: 0011/0012 IMX586 + DT slot 0  -> subdev binds, raw capture
(4) AF: 0014/0015 + DT lens@72               -> focus control on the main camera
(5) front: 0013 IMX471 + DT slot 2           -> second capture node
(6) MMCX: DT required-opps + 0016             -> repeatable sessions
(7) libcamera: sensor helper/tuning + softISP -> viewable frames
(slot 1 depth: BLOCKED - no driver, identity unknown)
```

Still missing / open:

* **Depth sensor**: no driver in mainline 7.0, none in either reference project.
  A driver has to be written after a powered chip-ID read. Keep `port@0` and
  the slot-1 node `disabled` (the draft does) — CAMSS only exposes its graph
  once every live endpoint's sensor has bound, so a broken node must be
  disabled on **both** ends.
* **CAMSS DT binding** `qcom,sm8150-camss.yaml` does not exist (only the DT
  node is added). Not needed for the kernel build; needed for `dtbs_check`
  and upstream submission. Model on `qcom,sm8250-camss.yaml` (same 8 blocks,
  but SM8150 needs the `clock-names` list of the draft and `required-opps`).
* **Sensor bindings** for `sony,imx586` / `sony,imx471` (new drivers here have
  no YAML in 7.0): upstream submission gap, not a build gap.
* **libcamera IMX586 tuning/helper** (see §6).
* **OIS** (main camera) and **flash from libcamera** — follow-ups, not gates.

## 6. Firmware and userspace needs

* **Firmware: none for the sensors.** CAMSS/CSIPHY/CCI are AP-side; the
  IMX586/IMX471 have no firmware load. The flash LED is a PMIC LED class
  device. No SLPI/SEE involvement (unlike the sensor DSP path).
* **libcamera** (plausible stack, mirroring the working 7 Pro package):
  libcamera 0.8.x + `ipa/simple` + software ISP; `libcamera-tools` for `cam`,
  `v4l-utils` for `media-ctl`/`v4l2-ctl`. IMX471 sensor data is already in
  libcamera 0.8.0; IMX586 needs the reference sensor helper and tuning YAML
  (`guacamole_nura/device/testing/libcamera/0004-libcamera-add-Sony-IMX586-
  sensor-data.patch` + `imx586.yaml`); quad-Bayer CFA layout support
  (`0002`) matters for the 48 MP binned modes. The contrast-AF patch is
  optional (mainline libcamera 0.8 moved the IPA; the nura package documents
  the port; without it drop the `Af` entry from the tuning file or the SIP
  fails to instantiate).
* Expected capture path on 7.0 + this series: media graph `msm_csiphy1 ->
  msm_csid0 -> msm_vfe0_rdi0 -> /dev/videoN`, libcamera simple pipeline with
  the software ISP (ABGR8888 output with a padded stride — the 7 Pro saw
  16128 B/line for 3992 px; never assume width×4).
* No firmware extraction, no vendor blobs, no vendor userspace reuse
  (`camera.qcom.so` / `com.qti.sensor.*.so` are proprietary and architecturally
  incompatible with CAMSS).

## 2026-11-26 hardware result (session 002)

- **CAMSS probe fix (OBSERVED):** the whole `qcom-camss` probe failed with
  `-ENOTCONN` because the `ports` node had endpoints without a
  `remote-endpoint` (the disabled 5 MP depth port and the unused port 3).
  `v4l2_async_nf_add_fwnode_remote()` returns `-ENOTCONN` for such an endpoint,
  and `camss_parse_ports()` propagates it, so no `/dev/media0` was ever
  created. Removing those endpoint nodes makes CAMSS probe and create
  `/dev/media0` with CSIPHY/CSID/VFE entities.
- **Main camera (OBSERVED):** IMX586 at CCI0 bus 1 address 0x1a binds as
  `imx586 4-001a`; the async notifier links
  `msm_csiphy1 -> msm_csid0 -> msm_vfe0_rdi0` with `ENABLED` links.
  `cam --camera "/base/soc@0/cci@ac4a000/i2c-bus@1/camera@1a"
  --stream role=raw --capture=2 --file=/tmp/cam-test.raw` produced two
  4000x3000 SRGGB10 frames (15 024 000 B each, ~30 fps). Driver requires the
  exact link frequency 698 395 833 Hz; 698 000 000 fails its HW-config check.
- **Front camera (FAILED):** IMX471 at `3-0010` fails its chip-ID read with
  `-EIO` even after the CAMSS clocks/regulators are up, so either the reset/
  VANA GPIOs or the supplies in the inferred power sequence are wrong. Its
  endpoint was removed: a pending endpoint blocks the async notifier and
  therefore *all* cameras. Restore it only after a powered chip-ID read.
- **5 MP depth camera (UNTESTED):** no mainline driver and no confirmed part
  number; port 0 and the placeholder node are removed.
- **AF actuator:** `lc898217xc 2-0072` binds ("actuator ready") but autofocus
  itself is libcamera/userspace work and is untested.
