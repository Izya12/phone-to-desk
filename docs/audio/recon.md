# Audio subsystem recon — OnePlus 7 GM1901 (guacamoleb, SM8150)

Status: **offline research + offline artifacts complete (2026-11-25). No hardware
action was taken.** Labels used throughout:

* **OBSERVED** — recorded from this unit (stock DTBO/FDT/rootfs/audit artifacts).
* **UPSTREAM** — from board/vendor source or mainline kernel source.
* **INFERRED** — derived from a sibling working port, with the basis named.
* **UNTESTED** — no physical result on GM1901 yet.
* **FAILED** — an actual attempt that failed (none in this subsystem yet).

Deliverables produced from this recon:

* `dts/drafts/audio.dtsi` — mainline-style DT fragment for `audio.dtsi`.
* `patches/kernel/audio/` — two ported kernel patches + `series` (dry-run clean,
  series applies in order).
* `docs/audio/hardware-plan.md` — the later, owner-authorized hardware procedure.

---

## 1. What the hardware is, per board evidence

**OBSERVED** (vendor OxygenOS DTBO captured from this unit,
`artifacts/displayport/20261121-1640/stock-dtbo1.txt`):

| Fragment | Content |
|---|---|
| `fragment@74` | `wcd9xxx-irq` with `qcom,gpio-connect = <&tlmm 123 0>`; `msm_cdc_pinctrl@143` with `qcom,cdc-rst-n-gpio = <&tlmm 143 0>` (WCD934x IRQ GPIO123, reset GPIO143); `audio_ext_clk_lnbb` enabled |
| `fragment@75` | `pahu_codec` (WCD9340 class, `qcom,pahu-slim-pgd`, elemental addr `00 01 c0 02 17 02`) and `tavil_codec`; only the `934x` sound card is configured on this board (see vendor source below) |
| `fragment@78` | `qcom,wsa-max-devs = <1>` base, overridden in `fragment@92` to **`<0>`** — **no WSA881x SoundWire amplifiers on this board** |
| `fragment@92` | board sound-card overrides: `oplus,speaker-pa = "nxp"`, `oplus,usbc-switch = <1>`, `oplus,mbhc-use-usbc-detect`, quat-MI2S pinctrl enable/disable, `qcom,msm-mbhc-usbc-audio-supported = <1>` |
| `fragment@93` | `tfa98xx_right@34` and `tfa98xx_left@35`, compatible `nxp,tfa98xx`, `reset-gpio` = `<&tlmm 0x25 0>` (= GPIO37) and `<&tlmm 0x64 0>` (= GPIO100), status okay |
| `fragment@94` | quaternary MI2S `qcom,msm-mi2s-rx-lines = <2>`, `tx-lines = <1>` (bit 1 set → data on **SD1**) |
| `fragment@77` | `oplus,audio-drv`: `oplus,speaker-vendor = "nxp"`, `oplus,speaker-i2s-id = <3>` (quaternary MI2S), `oplus,speaker-codec-name = "tfa98xx.0-0035", "tfa98xx.0-0034"`, `oplus,speaker-codec-dai-name = "tfa98xx-aif-0-35", "tfa98xx-aif-0-34"` |

**UPSTREAM** (vendor board source for OnePlus project **18857 = guacamoleb**,
`artifacts/ksrc/tmp/vendor24/arch__arm64__boot__dts__18857__sm8150-oem.dtsi`,
lines 125–297):

* `&snd_934x` is the active sound card; `&snd_9360`/`&wcd9360_cdc` are disabled.
  So the codec is the **WCD934x (WCD9340)**, not the WCD9360/9361 variant.
* Speaker amplifiers on **`&qupv3_se4_i2c`**:
  `tfa98xx_right@34 { compatible = "nxp,tfa98xx"; reg = <0x34>; reset-gpio = <&tlmm 37 0>; }`
  and `tfa98xx_left@35 { ... reg = <0x35>; reset-gpio = <&tlmm 100 0>; }`.
  Vendor `qupv3_se4_i2c` is the QUP0 SE4 I2C controller at **0x890000**
  (`arch__arm64__boot__dts__qcom__sm8150-qupv3.dtsi:112`), i.e. mainline **`i2c4`
  under `geniqup@8c0000`**.
* `&dai_mi2s3` (quaternary MI2S): `qcom,msm-mi2s-rx-lines = <2>`,
  `qcom,msm-mi2s-tx-lines = <1>`.
* All four `wsa881x_702xx` nodes are `status = "disabled"` and
  `qcom,wsa-max-devs = <0>`.
* Machine-card supplies in the vendor model: `vreg_ldo-supply = <&pm8150l_l10>`,
  `vreg_bob-supply = <&pm8150l_bob>` (vendor driver model; the mainline machine
  driver has no such properties — they are **not** used in our DT).
* Vendor audio routing (`qcom,audio-routing`, lines 198–226) assigns:
  `AMIC1→MIC BIAS1`, `AMIC2→MIC BIAS2` (Headset Mic), `AMIC3→MIC BIAS4`
  (ANCRight), `AMIC4→MIC BIAS1` (ANCLeft), `AMIC5→MIC BIAS1` (**Handset Mic**),
  plus DMIC0..5 bias rails and `SpkrLeft IN ← SPK1 OUT`, `SpkrRight IN ← SPK2 OUT`.
* `pil_adsp_mem` is enlarged to `0x8be00000 + 0x1e00000` (30 MiB).

**Conclusion (UPSTREAM):** GM1901 audio = **WCD9340 on SLIMbus** (mic/headset) +
**two NXP TFA9874-class amps on i2c4 @0x34/0x35 driven by QUATERNARY_MI2S_RX
(SD1, stereo)** + ADSP/QDSP6. No WSA881x. No 3.5 mm jack is populated on the
OnePlus 7, so headset playback is not a target.

The sibling working port on the 7 Pro (guacamole) is **structurally identical**
and reports the amps as `TFA9874 revision 0x0c74` on the same addresses/bus and
the same `tfa98xx.cnt` profile (see §2), so the 7's amps are **INFERRED** to be
TFA9874 as well; hardware plan includes a revision probe as the first check.

---

## 2. How the reference projects did it

### 2.1 `guacamole_nura` (OnePlus 7 Pro, mainline) — the primary reference

Kernel base: **v6.17.0-sm8150** (pmOS `linux-postmarketos-qcom-sm8150`), plus a
local patch set (`device/testing/linux-postmarketos-qcom-sm8150/`). Audio is
reported **working**: stereo speakers + internal microphone, verified
2026-10-11 (`docs/PLAN.md:151–179`).

| Ref patch | What it does | Relevance to us |
|---|---|---|
| `0006-i2c-qcom-geni-fifo-mode` | keeps GENI I2C transfers in FIFO mode (diagnostic; SE-DMA wedged on ≥32-byte transfers) | **not needed** for audio: TFA/other regmap transfers are 2–3 bytes |
| `0007-asoc-codecs-add-tfa9874-speaker-amplifier-driver` | adds `tfa9874.c` (532 lines): OxygenOS 0x0c74 unlock + optimal-register profile, per-address TDM slot (0x34→slot 0, 0x35→slot 1), mute until playback, safe-off/shutdown, status logging, sysfs `diagnostics`; also drops `nxp,tfa9874` from `tfa9872.c` | **ported as 0001** (see §4.1) |
| `0008-asoc-sm8150-add-quaternary-mi2s-speaker-backend` | quat-MI2S 3.072 MHz BCLK startup/shutdown + BE fixup; and maps the WCD934x SLIMbus channel list on **every** SLIMbus link (capture was silent on the second link) | **partially upstream in 7.0.0**; only the SLIMbus-link hunk ported as 0002 |

Implementation facts from `docs/PLAN.md` / `dts/base_guacamole_working.dts`:

* ADSP remoteproc enabled with `firmware-name = "qcom/sm8150/oneplus7/adsp.mdt"`;
  `remoteproc1` (adsp) reaches `running` (PLAN:152–154, DTS:5264).
* Sound card `qcom,sm8150-sndcard`, `model = "OnePlus 7 Pro"`, pinctrl
  `quat_mi2s_active`/`sd0`/`sd1`, audio-routing `RX_BIAS←MCLK` + five AMIC bias
  routes; FE links MM1..MM6 (`q6asmdai 0..5`), BE links: `Speaker Playback`
  (`q6afedai 22` → both TFA), `SLIM Playback/Capture 1&2`
  (`q6afedai 2/3/4/5` → `wcd9340` AIF1/AIF2) (DTS:5941–6070).
* `q6afedai dai@22 { reg = <22>; qcom,sd-lines = <1>; }` (DTS:5295–5299).
* `q6asmdai dai@0..5` children (DTS:5319–5342); without them q6asm-dai probe
  fails `-EINVAL` ("No dais found in DT").
* SLIMbus: `slim-ngd@171c0000` enabled, `slim@1` with `ifd@0,0` + `codec@1,0`
  `"slim217,250"`, IRQ GPIO123, `reset-gpios = <&tlmm 143 0>`,
  `clocks = <&rpmhcc RPMH_LN_BB_CLK2>`, all five `vdd-*-supply` to the 1.8 V
  `pm8150-s4` fixed regulator, micbias 1.8 V ×4 (DTS:5167–5250, 6975–6984).
* Pinctrl: `qua_mi2s` function on gpio137/138 (clk, ws) and sd0=139, sd1=140
  (DTS:2504–2524).
* WCD934x SoundWire controller probe fails `-22`, documented **harmless** (no
  WSA amps) (PLAN:178).
* Userspace: `device-oneplus-guacamole/HiFi.conf` installed as
  `/usr/share/alsa/ucm2/OnePlus/guacamole/HiFi.conf` +
  `conf.d/sm8150/OnePlus 7 Pro.conf`; PA exposes `HiFi__Speaker__sink` /
  `HiFi__Mic__source` (APKBUILD:87–90, PLAN:171–172).
* Microphone: "handset-mic" path AMIC4 → ADC4 → DEC0 → SLIM TX0 →
  `SLIMBUS_0_TX` → MultiMedia2, MIC BIAS1 (PLAN:168–170, HiFi.conf).
* Remaining/open: earpiece/call audio, secondary/ANC mics, ADSP speaker
  protection (stock uses `QUAT_MI2S` TX/VI feedback), DP audio.

### 2.2 `oneplus7pro-postmarketos` (extended 7 Pro port)

Near-identical aports tree: same `0006`/`0007`/`0008`, same device package and
HiFi.conf, kernel base v6.17.0-sm8150. Notably its `docs/PORTING.md:173–201`
contains a **dry-run rebase table to v7.0.0-sm8150** that we reused:

* `0007` TFA9874: "applies (some with offset)" → keep;
* `0008`: "2 of 4 hunks fail; `sm8150.c` already handles QUATERNARY_MI2S_RX in
  `hw_params`" → "rebase the remaining half";
* `0006` geni I2C FIFO: "2 of 3 hunks fail; driver's DMA/FIFO selection was
  reworked" → rebase or drop.
* Firmware table: `adsp.mdt`/`adsp.bNN` "Audio DSP — OxygenOS" (PORTING.md:113).

### 2.3 `hotdog-linux-bringup` (OnePlus 7T Pro) — origin of the driver/topology

Patches `0035`–`0045` in `aports/device/testing/linux-oneplus-hotdog-mainline616/`:

* `0035` internal audio card: minimal MM1 + WCD9340 AIF1 playback/capture card,
  plus adding `qcom,sm8150-sndcard` to `qcom,sm8250.yaml` bindings.
* `0036` headphone SLIMbus route (not needed: no jack on the 7).
* `0037` FSA4480 discovery (Type-C analog switch; DP-audio related).
* `0038`/`0039`/`0041` TFA9874: read-only silicon probe, bounded speaker
  output, OxygenOS sample format — all folded into the nura/7 Pro `0007`.
* `0040` speaker clock backend; `0045` "map every SLIMbus link".
* `0042` both TFA amps on one BE link (`sound-dai = <&speaker_top>,
  <&speaker_bottom>`).
* `0043` microphone routing; contains an important hardware reading: on the 7T
  Pro the **handset mic is AMIC5**, selected on the shared `AMIC4_5` mux, and
  **AMIC4 is an ANC input** ("picking it produces a running but silent
  capture"). This matches the vendor guacamoleb routing (§1) and is flagged as
  an open question for GM1901 in §9.
* `0050`–`0052` DisplayPort audio link/DAI — **out of scope** here (no DP audio
  claim for this phase).

### 2.4 `oneplus7-postmarketos` (GM1903 headless port)

`grep` for `sndcard|tfa98|adsp|WCD934|mi2s|HiFi|ucm` returns **no matches**:
the GM1903 port has **no audio work**. No reuse.

---

## 3. What the project's kernel 7.0.0 tree already has

Tree: `build/kernel-src` (Linux 7.0.0; matches the running kernel family
`7.0.0-sm8150`, `docs/SESSION_HANDOFF.md:39`).

### 3.1 Machine driver — `sound/soc/qcom/sm8150.c`

* Matches **`qcom,sm8150-sndcard`** (line 477), card name from `model`
  (`sound/soc/qcom/common.c:26–45`), DAI links parsed from child nodes
  (`link-name`, `cpu`, `platform`, `codec`; `common.c:85–119`).
* BE ops fix the hardware format to **48 kHz / 2 ch / S24_LE**
  (`sm8150_be_hw_params_fixup`, lines 47–62).
* **Already handles quaternary MI2S**: `case QUATERNARY_MI2S_RX` in
  `sm8150_snd_hw_params` (line 203), `sm8150_snd_startup` sets
  `Q6AFE_LPASS_CLK_ID_QUAD_MI2S_IBIT` to **3072000**, `SND_SOC_DAIFMT_BP_FP`
  for the CPU DAI and `BC_FC|NB_NF|I2S` for the codec DAI (lines 311–322), and
  `sm8150_snd_shutdown` releases the clock (lines 360–362). → **no patch
  needed** for the Mi2S backend.
* SLIMbus: `sm8150_dai_init` maps the WCD934x channel list only for the
  **first** SLIMbus link (`if (pdata->slim_port_setup || !link->no_pcm)
  return 0;`, lines 263–267) and registers the headset jack per component.
  Later SLIMbus links therefore capture silence → **patch 0002**.
* Jack: `"Headset Jack"` with 4 buttons (lines 241–261).

### 3.2 Codecs

* `sound/soc/codecs/wcd934x.c` — WCD9340/9341 codec driver (SLIMbus DAIs
  AIF1..AIF4, mixers, MBHC). Its MFD parent is
  `drivers/mfd/wcd934x.c`, which binds the **SLIM device manf 0x217 /
  prod 0x250** ("slim217,250" in DT), reads `extclk`, IRQ, optional `reset`
  GPIO and the supplies **`vdd-buck`, `vdd-buck-sido`, `vdd-tx`, `vdd-rx`,
  `vdd-io`** (mfd lines 212–246, 282–301).
* `sound/soc/codecs/tfa9872.c` — **already matches `nxp,tfa9874`** (line 300–
  305) and accepts revision `0x0c74` (lines 235–245). It only programs a
  single-slot TDM configuration (16-bit, 1 slot), has no OxygenOS register
  profile and no stereo slot selection, so two amps would both use slot 0 and
  the output would not be the verified stereo profile. That is why reference
  patch `0007` adds the dedicated driver and removes the compatible.
* `sound/soc/codecs/wsa881x.c` exists but is **not used** on this board.
* `wsa881x`/`wcd934x` need no firmware in mainline (`grep request_firmware`
  in `wcd934x.c`: none); the WCD DSP images are a vendor-driver concept and are
  not loaded by mainline.

### 3.3 QDSP6 / APR

* `sound/soc/qcom/qdsp6/{q6afe,q6asm,q6adm,q6routing,q6core}.c` present;
  `sm8150.dtsi` already defines the APR services under
  `remoteproc@17300000/glink-edge/apr` (`apr-service@3/4/7/8`) with
  `q6afedai`, `q6asmdai`, `q6routing` labels.
* `q6asm-dai.c` requires at least one `dai@N` child with `reg < n <
  MAX_SESSIONS`, otherwise probe fails (`q6asm-dai.c:1258–1262`); no child in
  the base DT → must be added by the board DT (this is the "probe -22" the 7 Pro
  port fixed).
* `q6afe-dai.c` parses **`qcom,sd-lines`** for MI2S DAIs into a bitmask
  (`q6afe-dai.c:1021–1057`); `qcom,sd-lines = <1>` → SD1.

### 3.4 Device tree in the tree

* `arch/arm64/boot/dts/qcom/sm8150.dtsi`:
  * `slim: slim-ngd@171c0000` — present, **disabled** (line 4399–4411);
  * `remoteproc_adsp: remoteproc@17300000` — present, **disabled**, no
    firmware-name (line 4413–4437); APR subtree present (line 4445–4493);
  * `sound: sound { };` — empty node (line 4763);
  * reserved memory `adsp_mem` at `0x8be00000 + 0x1e00000` (30 MiB) — matches
    the vendor board's enlarged ADSP region; no change needed;
  * **no** quaternary-MI2S pinctrl states (the TLMM `qua_mi2s` function exists
    in `drivers/pinctrl/qcom/pinctrl-sm8150.c:1254`, gpio136–142 are qua_mi2s).
* `arch/arm64/boot/dts/qcom/sm8150-wcd9340.dtsi` — the reference codec template
  (`slim@1`/`ifd@0,0`/`codec@1,0`, IRQ GPIO123, RPMH_LN_BB_CLK2, micbias,
  wcdgpio + swm children).
* DaT bindings: `include/dt-bindings/sound/qcom,q6dsp-lpass-ports.h`
  (`QUATERNARY_MI2S_RX = 22`, `SLIMBUS_0_RX/TX = 2/3`, `SLIMBUS_1_RX/TX = 4/5`)
  and `qcom,q6afe.h` (compat wrapper only).
* `sm8150-oneplus-common.dtsi` (7 Pro) contains **no audio nodes**; there is no
  upstream guacamoleb DTS at all. The quaternary-MI2S machine-driver support
  came in with the Xiaomi vayu/`sm8150-xiaomi-vayu-common.dtsi` speaker path
  (`QUATERNARY_MI2S_RX` + two `tas2562/tas2564` amps), which is why the driver
  half is already present.

### 3.5 Kernel configuration (`build/kernel-src/.config`)

Already enabled: `CONFIG_SND=m`, `CONFIG_SND_SOC=m`,
`CONFIG_SND_SOC_QCOM=m`, `CONFIG_SND_SOC_QCOM_COMMON=m`,
`CONFIG_SND_SOC_QDSP6{,_COMMON,_CORE,_AFE,_AFE_DAI,_AFE_CLOCKS,_ADM,_ROUTING,_ASM,_ASM_DAI}=m`,
`CONFIG_SND_SOC_SM8150=m`, `CONFIG_SND_SOC_WCD934X=m`,
`CONFIG_SND_SOC_WCD_CLASSH=m`, `CONFIG_SND_SOC_TFA9872=m`,
`CONFIG_SLIMBUS=y`, `CONFIG_SLIM_QCOM_NGD_CTRL=m`,
`CONFIG_QCOM_Q6V5_PAS=m`, `CONFIG_QCOM_Q6V5_ADSP=m`, `CONFIG_QCOM_APR=y`,
`CONFIG_SOUNDWIRE=m`.

Missing only: **`CONFIG_SND_SOC_TFA9874`** (does not exist in Kconfig yet;
added by patch 0001). `tools/bringup/config-fragment.aarch64:30–41` already
requests it, and `tools/bringup/verify_kernel_build.py:37–39` already asserts
`CONFIG_SND_SOC_SM8150/WCD934X/TFA9874`, so the build pipeline is prepared.

### 3.6 Current working DT (base of the audio fragment)

From `dts/guacamoleb/base-working.dtsi` (decompiled installed DTB, semantically
identical to the running one):

* `/soc@0/slim-ngd@171c0000` — **disabled**, no children (4515–4525).
* `/soc@0/remoteproc@17300000` — **disabled**, APR services present, no
  `firmware-name` (4527–4539).
* `/sound` — **empty** (5125–5126).
* `/soc@0/geniqup@8c0000` — **disabled** wrapper; `/soc@0/geniqup@8c0000/i2c@890000`
  disabled, with `pinctrl-0` already pointing at `qup-i2c4-default-state`
  (gpio51/52, function `qup4`) (1022–1031, 1161–1174, 2300–2306).
* `/soc@0/pinctrl@3100000` — TLMM, enabled.
* `/pm8150-s4` — fixed 1.8 V regulator, always-on (6001–6010) — usable as the
  WCD934x supply rail.
* `/soc@0/rsc@18200000/clock-controller` — RPMH clock controller.

### 3.7 OBSERVED state of the running system

* `docs/debian-migration/kernel-systemd-audit.md:433`: `SND_SOC_SM8150=m`,
  `SND_SOC_WCD934X=m`, QDSP6 present, **`&remoteproc_adsp { status=disabled }`**,
  `/proc/asound/cards` = **"no soundcards"**, ADSP firmware absent →
  **audio is NOT functional today**.
* Device `/lib/firmware` audit (`artifacts/wifi/20261121-151417/audit-10-state.txt`,
  lines 271–319): contains `ath10k/`, `qca/crbtfw21.tlv`, `crnv21.bin`,
  `qcom/sm8150/oneplus7/modem.*`, `modemr.jsn`, `modemuw.jsn`,
  `wlanmdsp.mbn` — **no `adsp.mdt`/`adsp.bNN`**.
* `artifacts/firmware/guacamoleb-bundle/` likewise contains no adsp images.

---

## 4. What was ported / drafted

### 4.1 Kernel patches (`patches/kernel/audio/`)

| Patch | Hunk summary | Dry-run |
|---|---|---|
| `0001-asoc-codecs-add-tfa9874-speaker-amplifier-driver.patch` | `Kconfig`: add `SND_SOC_TFA9874`; `Makefile`: build `tfa9874.o`; `tfa9872.c`: drop `nxp,tfa9874` compatible; new `tfa9874.c` (532 lines, byte-identical to the reference driver) | **applies, rc=0** |
| `0002-asoc-sm8150-map-every-slimbus-link.patch` | `sm8150_dai_init()`: map the WCD934x channel list on every SLIMbus link; jack only once | **applies, rc=0** |

Verification performed (offline, 2026-11-25):

```
docker run --rm -v "C:/AI/phone-to-desk:/w" -w /w pmos-kbuild:7.0 \
  patch -p1 --dry-run --binary -d /w/build/kernel-src \
  -i /w/patches/kernel/audio/0001-...patch     # → "checking file ...", rc=0
  .../0002-...patch                            # → rc=0
```
Additionally the two patches were applied in order to a scratch copy of the
affected files (`patch -p1 --batch --forward`): `SERIES_OK`, no rejected hunk.
`patches/kernel/audio/series` lists them in apply order (`audio/…` entries, so
they can be appended to `patches/kernel/series` unchanged).

Not ported, deliberately:
* reference `0006` (i2c-geni FIFO diagnostic) — no audio dependency, 2 of 3
  hunks fail on 7.0.0, and TFA register traffic is 2–3 bytes;
* the quaternary-MI2S half of reference `0008` — already upstream in this tree;
* `Documentation/devicetree/bindings/sound/qcom,sm8250.yaml` addition of
  `qcom,sm8150-sndcard` (hotdog `0035`) — only needed for `dtbs_check`, which
  this project does not run (optional follow-up).

### 4.2 DT fragment (`dts/drafts/audio.dtsi`)

Plain DTS fragment (bare `dtc`, no `#include`, numeric constants with comments,
LF). It enables/creates:

| Node | Change | Evidence |
|---|---|---|
| `/soc@0/pinctrl@3100000` | add `quat-mi2s-active-state` (gpio137/138, `qua_mi2s`, output-high), `quat-mi2s-sd0-active-state` (139), `quat-mi2s-sd1-active-state` (140), `wcd-intr-default-state` (gpio123, pull-down, input) | UPSTREAM nura DTS:2504–2524; mainline `sm8150-wcd9340.dtsi` pinctrl |
| `/soc@0/geniqup@8c0000` | `status = "okay"` (wrapper disabled in base) | needed for SE4 I2C; vendor/bootstate |
| `/soc@0/geniqup@8c0000/i2c@890000` | `status = "okay"`, `clock-frequency = <100000>`, two `nxp,tfa9874` nodes `audio-codec@34` / `@35` with `#sound-dai-cells = <0>` | OBSERVED DTBO 93; vendor `qupv3_se4_i2c`; INFERRED nura DTS:1171–1182 |
| `/soc@0/slim-ngd@171c0000` | `status = "okay"`, `slim@1` → `ifd@0,0` + `codec@1,0` (WCD9340): IRQ tlmm123 LEVEL_HIGH, `reset-gpios` tlmm143 active-high, 9.6 MHz from RPMH_LN_BB_CLK2, five `vdd-*` to `/pm8150-s4`, micbias 1.8 V ×4 | UPSTREAM mainline `sm8150-wcd9340.dtsi` + `drivers/mfd/wcd934x.c`; OBSERVED DTBO 74; INFERRED nura DTS:5167–5250 |
| `/soc@0/remoteproc@17300000` | `status = "okay"`, `firmware-name = "qcom/sm8150/oneplus7/adsp.mdt"` | UPSTREAM nura DTS:5264; LEAD base-DT fact (mpss uses the same dir) |
| `…/apr-service@4/dais` | `dai@22 { reg = <22>; qcom,sd-lines = <1>; }` (QUATERNARY_MI2S_RX, SD1) | bindings `q6dsp-lpass-ports.h:27`; OBSERVED DTBO 94; nura DTS:5295 |
| `…/apr-service@7/dais` | `dai@0..5` (MultiMedia1..6) | `q6asm-dai.c:1258`; nura DTS:5319 |
| `/sound` | `compatible = "qcom,sm8150-sndcard"`, `model = "OnePlus 7"`, quat-MI2S pinctrl, vendor AMIC1..5 bias routing, FE links `MultiMedia1..6`, BE links `Speaker Playback` (q6afe 22 → both TFA), `SLIM Playback/Capture 1` (q6afe 2/3 → wcd9340 AIF1), `SLIM Playback/Capture 2` (q6afe 4/5 → AIF2) | UPSTREAM `sm8150.c` + nura DTS:5941–6070; OBSERVED vendor routing |

Deliberately **not** in the fragment:
* `wcdgpio` (`qcom,wcd9340-gpio`) and `swm` (`qcom,soundwire-v1.3.0`) children —
  no WSA881x on this board (`wsa-max-devs = 0`), so the SoundWire controller is
  not needed; upstream sibling logs a harmless `-22` probe for it. Optional.
* vendor TFA `reset-gpio` properties — mainline TFA9874 driver does not claim
  them; vendor-only equivalent is documented as a contingency in the hardware
  plan (GPIO37 right, GPIO100 left).
* vendor-only props (`qcom,msm-mi2s-master`, `qcom,pahu-ext-clk-freq`,
  `vreg_ldo/-bob`, mbhc props, `oplus,*`): the mainline machine driver and
  codec drivers do not consume them; `qcom,msm-mi2s-rx-lines` is replaced by
  `qcom,sd-lines` on the q6afe DAI.

Verification performed: the fragment compiles with the project's `dtc:local`
image against the source-of-record base tree, and the resulting DTB was
decompiled and checked node-by-node:

```
dtc -I dts -O dtb  audio-check.dts   → rc=0 (no warnings/errors)
dtc -I dtb -O dts  audio-check.dtb  → inspected:
  i2c@890000 status=okay, clock-frequency=100000, audio-codec@34/@35 present
  slim-ngd@171c0000 status=okay, codec@1,0 clocks=<rpmhcc 2>, reset <tlmm 143 0>,
    5 supplies → /pm8150-s4, micbias 1.8 V, IRQ <tlmm 123 4>
  remoteproc@17300000 status=okay, firmware-name=...adsp.mdt
  q6afe dai@22 sd-lines=1; q6asm dai@0..5
  sound: 11 DAI links, speaker codec = both TFA phandles, SLIM links = wcd9340 AIF1/2
```
(The temporary wrapper `dts/drafts/audio-check.dts` was removed after the
check; the integrator copies `audio.dtsi` into `dts/guacamoleb/`.)

---

## 5. What is missing (checklist)

| Area | Missing | Owner action |
|---|---|---|
| Kernel | nothing else in the 7.0.0 tree for this board; config must include `CONFIG_SND_SOC_TFA9874=m` (fragment already does) | build pipeline (Lead) |
| DT | integrator must copy `dts/drafts/audio.dtsi` → `dts/guacamoleb/audio.dtsi` (top-level dts already `/include/`s it) | Lead |
| Firmware | **resolved 2026-11-25**: `adsp.mdt` + `adsp.b00..b13` + squashed `adsp.mbn` were extracted offline from the local LineageOS 24.0 OTA (ADSP.HT.5.0.1-00196-SM8150-1) and are packaged by `firmware-oneplus-guacamoleb` (`adsp.mdt` sha256 `dceba834…`); still UNTESTED on the unit | install the firmware package, then run the owner-authorized audio gate |
| Userspace | ALSA card is not registered today; `alsa-utils` for validation; UCM2 profile is now written and packaged as `/usr/share/alsa/ucm2/conf.d/sm8150/snd-sm8150.conf` (mainline machine driver: driver `sm8150`, card `snd-sm8150`) | verify control names with `alsaucm`/`amixer` on the first authorized boot |
| Hardware | **all** audio validation UNTESTED on GM1901 | owner-authorized hardware plan |

---

## 6. Port risk assessment

| Risk | Likelihood | Impact | Mitigation / basis |
|---|---|---|---|
| ADSP firmware absent → no sound card, q6 services never probe | **high** (firmware known absent) | blocks everything | check `/sys/class/remoteproc/remoteproc1/firmware` and `dmesg`; install firmware before first audio boot |
| TFA9874 revision differs on the 7 (not 0x0c74) | medium | driver refuses probe (`-ENODEV`) | driver logs revision; dmesg check is stage 2; fallback: mainline `tfa9872` also accepts TFA9872/9874 revisions but mono only |
| Amplifier reset line not released (no driver owns GPIO37/100) | medium | I2C probe may work but amp stays muted/silent or probe fails | both vendor lines exist; contingency: add pinctrl-hog states or extend driver with `reset-gpios` (documented in plan). Sibling port works without touching them → **INFERRED** low risk |
| Left/right channels swapped | medium | cosmetic but acceptance-blocking | amp slot is derived from I2C address; verify with per-channel sine (`speaker-test -c2`) against known top/bottom orientation |
| Internal mic is AMIC4 on 7 Pro (nura) but vendor guacamoleb routing says AMIC5 = handset | **medium** | capture silent on first try | hardware plan tests both `AMIC4_5 SEL Mux` settings and records levels (§9 Q1) |
| Micbias level 1.8 V (mainline/nura) vs vendor 2.7 V on biases 1/2/4 | low | lower mic level / noise | plan records level and compares; value is a one-line DT change |
| BE link ordering / UCM PCM indices differ (capture on `hw:0,1`) | medium | UCM/PulseAudio routes wrong PCM | plan validates `arecord -D hw:0,1` first; exact mixer names derived from this tree (see below) |
| Speaker protection absent (no ADSP VI feedback, no `tfa98xx.cnt` at runtime) | medium | loud output could stress amps/speakers | nura driver applies "bounded" OxygenOS profile and keeps volume conservative; start tests at low volume; do not raise boost values without evidence |
| WCD934x mfd/SLIMbus ordering vs ALSA registration | low | probe order flakiness | all drivers are modules autoloaded by udev; plan checks `dmesg` order |
| I2C SE4 DMA wedge (nura `0006`) on larger transfers | low | amp probe/register writes fail | all TFA transfers are ≤3 bytes (FIFO path); if a failure shows `geni_i2c` DMA errors, revisit `0006` |

No build was run (Lead owns kernel builds; this task forbids compile/docker
builds). Patch application and DT compilation are the only verifications here.

---

## 7. Firmware needs

* **ADSP (required):** `adsp.mdt` + `adsp.b00..bNN`, from the OxygenOS `modem`
  partition image (`image/adsp*`), installed at
  `/lib/firmware/qcom/sm8150/oneplus7/adsp.mdt` (the DT `firmware-name` path).
  The PAS (TrustZone) only accepts the signed stock image. **Extracted
  2026-11-25** from the LineageOS 24.0 OTA `modem` image into the local
  firmware bundle (15 split files, squashed 13 906 192 B, version
  `ADSP.HT.5.0.1-00196-SM8150-1`); packaged as
  `qcom/sm8150/oneplus7/adsp.mdt` + `adsp.b00..b13` + `adsp.mbn`. UNTESTED boot.
  `adsp_mem` reserved region is already 30 MiB in the base DT.
  `qcom_q6v5_pas` driver binds `qcom,sm8150-adsp-pas` with
  `sm8150_adsp_resource` (`drivers/remoteproc/qcom_q6v5_pas.c:1582`).
* **WCD934x:** no firmware file needed by mainline. `drivers/mfd/wcd934x.c` and
  `sound/soc/codecs/wcd934x.c` contain no `request_firmware()`. The vendor
  `wcd9340` "wcd-dsp" images (`wcd-dsp-mgr` + `cpe_9340`) are only used by the
  vendor audio DSP manager and are not part of the mainline path.
* **TFA9874:** no runtime firmware. The OxygenOS `tfa98xx.cnt` container is
  not loaded by the reference driver — its 0x0c74 register profile is compiled
  into `tfa9874.c` (patch 0001). Nothing to install.
* **No** additional `adsp_audio_svc`/`adsp_avs_cfg` userspace data is needed for
  playback/capture; ADSP audio does not go through FastRPC in this design
  (unlike sensors).

## 8. Userspace needs

* **ALSA card name (corrected 2026-11-25):** the mainline machine driver
  `sound/soc/qcom/sm8150.c` hardcodes `card->driver_name = "sm8150"` and
  `card->name = "snd-sm8150"`; it does not read the DT `model`. ALSA's UCM2
  lookup therefore expects
  `/usr/share/alsa/ucm2/conf.d/sm8150/snd-sm8150.conf`, which is what the
  device package installs. PCM layout: playback `hw:CARD,0..5` (MM1..MM6),
  capture `hw:CARD,0..5`.
* **UCM2 profile:** `HiFi.conf` + verb file. The reference 7 Pro layout is a
  starting point:
  * `/usr/share/alsa/ucm2/OnePlus/oneplus7/HiFi.conf`
  * `/usr/share/alsa/ucm2/conf.d/sm8150/OnePlus 7.conf`
  Reference package paths: nura `device-oneplus-guacamole/APKBUILD:87–90`
  (`OnePlus/guacamole/HiFi.conf`, `conf.d/sm8150/OnePlus 7 Pro.conf`).
  **Caveat found during recon (INFERRED):** the reference `HiFi.conf` uses
  shortened control names (`"AMIC4_5 SEL"`, `"CDC_IF TX0 MUX"`), but the 7.0.0
  driver registers them with the `Mux` suffix:
  `AMIC4_5 SEL Mux` (`wcd934x.c:3708`), `CDC_IF TX0 MUX Mux`
  (`wcd934x.c:3738–3739`), `AMIC MUX0 Mux`, `ADC MUX0 Mux`
  (`wcd934x.c:3680–3681`, 3711). Verify/ship the exact names (hardware plan
  contains the full working list).
* **Mixer sequence for speakers** (BE/FE routing is via `q6routing` controls):
  `QUAT_MI2S_RX Audio Mixer MultiMedia1` = on (name generated as
  `<BE widget> <control>`, `q6routing.c` DAPM mixer).
* **Mixer sequence for internal mic:** `MultiMedia2 Mixer SLIMBUS_0_TX` = on,
  `AIF1_CAP Mixer SLIM TX0` = on, `CDC_IF TX0 MUX Mux` = `DEC0`,
  `ADC MUX0 Mux` = `AMIC`, `AMIC MUX0 Mux` = `ADC4`,
  `AMIC4_5 SEL Mux` = `AMIC5` (vendor routing) or `AMIC4` (7 Pro port),
  `ADC4 Volume`, `DEC0 Volume`.
* **No system service is required for audio.** ADSP is brought up by the
  kernel remoteproc driver from `/lib/firmware`; OpenRC needs no audio daemon.
  `rmtfs`/`pd-mapper`/`tqftpserv` are for modem/sensors, not for ADSP audio
  (the 7 Pro port runs audio without extra services).
* Optional (later, not for acceptance): PipeWire/WirePlumber or PulseAudio with
  the UCM profile, so desktop/mobile apps can select Speaker/Mic. The project's
  Debian-migration notes intentionally defer this until hardware validation
  (`docs/debian-migration/desktop-anydesk.md:738`).

## 9. Open questions (resolve on hardware, in this order)

1. **Handset microphone input:** vendor guacamoleb routing says AMIC5 (with
   AMIC4 = ANCLeft); the working 7 Pro port uses AMIC4. Test `AMIC4_5 SEL Mux`
   = `AMIC5` first (vendor evidence), compare captured level with `AMIC4`; keep
   the one that records speech and suppress the other.
2. **Mic bias voltage:** 1.8 V (mainline dtsi + 7 Pro port) vs 2.7 V (vendor
   guacamoleb). Decide by capture level/noise; DT-only change.
3. **TFA reset lines:** vendor drives GPIO37 (right) / GPIO100 (left); the
   reference driver never touches them. Determine whether the bootloader leaves
   them deasserted on GM1901 (sibling evidence says yes); if an amp does not
   answer on I2C, add a reset-gpios path to the driver.
4. **Amplifier silicon revision** — expect 0x0c74; record what actually answers.
5. **Speaker protection/thermal margin** — stay at conservative volume; don't
   enable boost/DCDC overrides without a measurement plan.
6. Out of scope for this phase: earpiece ("receiver") path, call audio,
   secondary/ANC mics, DisplayPort audio (`DISPLAY_PORT_RX`, hotdog `0050–0052`),
   UCM packaging, PipeWire integration, ADSP speaker-protection feedback.

---

## 10. Evidence index

| Fact | Evidence path |
|---|---|
| GM1901 board audio wiring | `artifacts/displayport/20261121-1640/stock-dtbo1.txt` fragments 74/75/77/78/92/93/94; `artifacts/ksrc/tmp/vendor24/arch__arm64__boot__dts__18857__sm8150-oem.dtsi:125–297` |
| Vendor I2C SE mapping | `artifacts/ksrc/tmp/vendor24/arch__arm64__boot__dts__qcom__sm8150-qupv3.dtsi:112` |
| 7 Pro reference implementation | `artifacts/ksrc/tmp/github/guacamole_nura/docs/PLAN.md:151–179`; `.../device/testing/linux-postmarketos-qcom-sm8150/0007-*.patch`, `0008-*.patch`; `.../dts/base_guacamole_working.dts` ranges cited in §2 |
| 7 Pro rebase guidance to 7.0.0 | `artifacts/ksrc/tmp/github/oneplus7pro-postmarketos/docs/PORTING.md:173–201` |
| 7T Pro origin patches | `artifacts/ksrc/tmp/github/hotdog-linux-bringup/aports/device/testing/linux-oneplus-hotdog-mainline616/0035…0045` |
| GM1903 port has no audio | `grep -r` over `artifacts/ksrc/tmp/github/oneplus7-postmarketos` |
| Kernel drivers/DT | `build/kernel-src/sound/soc/qcom/sm8150.c`, `sound/soc/codecs/wcd934x.c`, `drivers/mfd/wcd934x.c`, `sound/soc/codecs/tfa9872.c`, `sound/soc/qcom/qdsp6/q6asm-dai.c`, `q6afe-dai.c`, `arch/arm64/boot/dts/qcom/sm8150.dtsi`, `sm8150-wcd9340.dtsi`, `include/dt-bindings/sound/qcom,q6dsp-lpass-ports.h` |
| Base DT / current state | `dts/guacamoleb/base-working.dtsi` (ranges in §3.6); `dts/guacamoleb/inventory-subsystems.txt` |
| Current audio status / missing firmware | `docs/debian-migration/kernel-systemd-audit.md:433`; `artifacts/wifi/20261121-151417/audit-10-state.txt:271–319`; `artifacts/firmware/guacamoleb-bundle/` listing |
| Build config expectations | `tools/bringup/config-fragment.aarch64:30–41`; `tools/bringup/verify_kernel_build.py:37–39` |
