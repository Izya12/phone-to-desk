# Audio hardware validation plan — OnePlus 7 GM1901 (guacamoleb)

Status: **plan only. Nothing in this document has been executed.** No agent may
touch the device. Every hardware step below is owner-authorized, owner-executed,
and performed separately with the arguments, target, hashes and recovery path
visible before it runs (AGENTS.md). This plan belongs to the phase after the
Lead has built and (separately) authorized a slot-A boot image.

Baseline to preserve: the validated slot-A state (UFS HS-G3, Bluetooth GPIO46,
Wi-Fi). **Never** touch any `_b` partition, never switch slots, never
repartition, never modify `persist`/`fsg`/`modemst*`.

Acceptance vocabulary (README): **Working** means physically validated on this
GM1901; **Partial** means one path works but stability/coverage is open;
**WIP**/**Not tested** make no claim. Audio must stay **Not tested** until
§7 passes in full.

---

## 0. Artifacts to identify and hash before any boot

Owner/Lead records in `docs/evidence/<date>-audio/` (create the folder then;
do not pre-create artifacts). Commands are host-side unless marked device-side.

| Artifact | Command | Record |
|---|---|---|
| Boot image to be used | `sha256sum boot.img` (or PowerShell `Get-FileHash -Algorithm SHA256`) | file name, size, sha256 |
| Kernel image inside it | extract `Image.gz` from the boot image (same tool that built it) and hash | sha256, kernel release (`uname -r` later must match) |
| DTB | hash the combined DTB produced by `dts/guacamoleb/sm8150-oneplus-guacamoleb.dts` and the DTB appended to the boot image | sha256 both, they must be equal |
| Module tree | hash `modules/lib/modules/<release>/` tarball | sha256, module count (`find … -name '*.ko*' \| wc -l`) |
| ADSP firmware set | `sha256sum adsp.mdt adsp.b*` (after §2) | per-file sha256 + total count |
| Boot slot / battery | `fastboot getvar current-slot`, battery ≥ **60 %**, device identity serial | record before authorizing |

Stop if any hash is missing, mismatched between the DTB built and the DTB
deployed, or the battery is below 60 %.

The kernel config used for the build must contain at least:

```
CONFIG_SND=m
CONFIG_SND_SOC=m
CONFIG_SND_SOC_QCOM=m
CONFIG_SND_SOC_QDSP6=m
CONFIG_SND_SOC_SM8150=m
CONFIG_SND_SOC_WCD934X=m
CONFIG_SND_SOC_TFA9874=m
CONFIG_SLIMBUS=y
CONFIG_SLIM_QCOM_NGD_CTRL=m
CONFIG_QCOM_Q6V5_PAS=m
CONFIG_QCOM_APR=y
```

(`grep -E 'CONFIG_SND_SOC_(TFA9874|WCD934X|SM8150)|CONFIG_SLIM_QCOM_NGD_CTRL|CONFIG_QCOM_Q6V5_PAS' build/bringup-kernel/config-final.aarch64`).

The DT fragment must be present in the built DTB — host-side check before boot:

```
docker run --rm -v "C:/AI/phone-to-desk:/w" -w /w dtc:local \
  fdtdump /w/<path>/sm8150-oneplus-guacamoleb.dtb | grep -E \
  'sm8150-sndcard|tfa9874|slim-ngd|adsp.mdt|sd-lines'
```

Expected: `compatible = "qcom,sm8150-sndcard"`, two `nxp,tfa9874` nodes,
`firmware-name = "qcom/sm8150/oneplus7/adsp.mdt"`, `qcom,sd-lines = <0x01>`.

---

## 1. ADSP firmware prerequisite

OBSERVED (2026-11-21 audit): the rootfs has **no** `adsp.mdt` / `adsp.bNN`.
Audio cannot enumerate without them.

1. Obtain the firmware set from a stock OxygenOS `modem` partition image
   (`image/adsp.mdt`, `image/adsp.b00…`) or the M1DNYT3 firmware repository —
   offline copy, owner-provided. Do not fetch on the device.
2. Install (rootfs only, **no partition write**):
   `/lib/firmware/qcom/sm8150/oneplus7/adsp.mdt` + `adsp.b*`
   (same directory as `modem.mdt`).
3. `sync`; `sha256sum` every file and store the list next to the boot-image
   hashes. Firmware can be removed again without touching any partition.

Checkpoints after boot (device-side, read-only):

```
cat /sys/class/remoteproc/remoteproc1/firmware        # qcom/sm8150/oneplus7/adsp.mdt
cat /sys/class/remoteproc/remoteproc1/state           # running
dmesg | grep -i -E 'remoteproc|qcom_q6v5|adsp'
```

Expected lines: `Booting fw image qcom/sm8150/oneplus7/adsp.mdt, size …`,
`remote processor adsp is now up`. If the file is missing the kernel logs
`Direct firmware load … failed` / `-ENOENT`: stop, add firmware, reboot (each
boot is separately authorized).

---

## 2. Boot the audio image (owner-authorized)

One boot at a time, one experimental variable at a time (kernel+DT+firmware is
the first audio variable set; do not combine with other subsystem changes).
Prefer the non-destructive `fastboot boot` path if available for this image;
flashing `boot_a` requires its own authorization and the verified rollback image.

After boot, collect (device-side, read-only; SSH or local terminal):

```
uname -r
cat /proc/device-tree/model
ls /proc/device-tree/sound
cat /proc/device-tree/remoteproc@17300000/status          # "okay"
cat /proc/device-tree/remoteproc@17300000/firmware-name
cat /proc/device-tree/slim-ngd@171c0000/status            # "okay"
cat /proc/asound/cards
cat /proc/asound/devices
ls /sys/bus/i2c/devices/ | grep -E '0-0034|0-0035'        # both amps bound
```

**Pass gate A:** `remoteproc1` = `running`, `/proc/asound/cards` lists the
`OnePlus 7` card, both `0-0034`/`0-0035` I2C devices exist.

### 2.1 `dmesg` greps (save raw output to the evidence folder)

```
dmesg | grep -i -E 'slim|wcd934|wcd934x|tfa987|snd|asoc|sound|q6|apr'
dmesg | grep -i -E 'probe.*(fail|error)|-ENODEV|-EINVAL|-ENOENT|-EPROBE_DEFER'
```

Expected positives:

* `slim-ngd` controller probe, `slimbus` device add for `slim217,250`;
* `WCD934X Minor:0x… Version:0x…` then the codec registers (AIF1/AIF2);
* `TFA9874 revision 0x0c74 detected on TDM slot 0/1; amplifier remains disabled`
  (once per amp, slot 0 = 0x34 right/top, slot 1 = 0x35 left/bottom);
* one ALSA card `OnePlus 7` with 6 playback + 6 capture PCMs;
* no `q6asm-dai: No dais found in DT`, no `Failed to get supplies`, no
  `ASoC: … failed`.

Known/benign: WCD934x SoundWire controller messages are absent in our DT (the
`swm` node is intentionally omitted); if a `soundwire`/`wsa` `-22` appears it is
harmless.

**Pass gate B:** card + both amps bound + no unexpected probe error.

---

## 3. Mixer and routing checks (device-side)

Capture the control list first — it is the source of truth for names:

```
amixer -c 0 scontrols            > mixer-controls.txt
amixer -c 0 contents             > mixer-contents.txt
```

Reference names from this tree's 7.0.0 drivers (see `docs/audio/recon.md` §8):

* routing: `QUAT_MI2S_RX Audio Mixer MultiMedia1`,
  `MultiMedia2 Mixer SLIMBUS_0_TX`;
* WCD934x: `AIF1_CAP Mixer SLIM TX0`, `CDC_IF TX0 MUX Mux`,
  `ADC MUX0 Mux`, `AMIC MUX0 Mux`, `AMIC4_5 SEL Mux`,
  `ADC4 Volume`, `DEC0 Volume`.

If `amixer` reports different names, record the real ones and update
`docs/audio/recon.md` before writing the UCM profile.

Speaker path:

```
amixer -c 0 sset 'QUAT_MI2S_RX Audio Mixer MultiMedia1' 1
```

**Pass gate C:** control exists and reads back `on` (`amixer -c 0 sget …`).

---

## 4. Speaker validation (the main hardware gate)

Safety before sound:

* Start at the lowest practical level. The reference TFA9874 driver exposes no
  ALSA volume control (fixed OxygenOS profile); use `speaker-test`'s default
  low-amplitude sine, not a full-scale file. Do not loop for minutes.
* Keep the device on a stable surface, battery ≥ 60 %, room temperature.
* If you hear distortion, buzzing, popping, or smell/heat from the top or
  bottom speaker area — stop immediately, power down, record the observation.

Commands (device-side, SSH is fine):

```
speaker-test -D hw:0,0 -c 2 -t sine -l 1 -p 1     # both channels, 1 period, 48 kHz 2ch
speaker-test -D hw:0,0 -c 2 -t sine -l 1 -s 1     # left channel only
speaker-test -D hw:0,0 -c 2 -t sine -l 1 -s 2     # right channel only
```

Owner records which physical speaker emits sound in each case (top/earpiece end
vs bottom end). The expected mapping from the reference port: **0x34 = slot 0 =
right/top**, **0x35 = slot 1 = left/bottom**; if the mapping is mirrored,
record it — it is a DT/DAI-slot question, not a hardware fault.

**Pass gate D (speakers):**

1. both channels audible from the two different speaker openings;
2. left/right commands hit different speakers and the mapping is recorded;
3. no clipping, no sustained pop, no reboot, no `arm-smmu` fault, no thermal
   shutdown during the test;
4. `dmesg` free of TFA9874 errors after playback
   (`audio clocks did not become stable`, `status read failed`).

---

## 5. Microphone validation

The vendor board routing says the handset mic is **AMIC5** selected on the
shared `AMIC4_5` mux; the 7 Pro port used **AMIC4**. Test vendor order first,
then the alternative, and keep the one that records speech (one variable at a
time).

Enable capture (vendor order):

```
amixer -c 0 sset 'MultiMedia2 Mixer SLIMBUS_0_TX' 1
amixer -c 0 sset 'AIF1_CAP Mixer SLIM TX0' 1
amixer -c 0 sset 'CDC_IF TX0 MUX Mux' DEC0
amixer -c 0 sset 'ADC MUX0 Mux' AMIC
amixer -c 0 sset 'AMIC MUX0 Mux' ADC4
amixer -c 0 sset 'AMIC4_5 SEL Mux' AMIC5        # vendor routing; try AMIC4 if silent
amixer -c 0 sset 'ADC4 Volume' 20
amixer -c 0 sset 'DEC0 Volume' 96
```

Record while the owner speaks a known phrase 2 s from the mic:

```
arecord -D hw:0,1 -f S16_LE -r 48000 -c 1 -d 5 /tmp/mic-amic5.wav
aplay /tmp/mic-amic5.wav
```

Then switch only the mux (`AMIC4_5 SEL Mux` = `AMIC4`), record
`/tmp/mic-amic4.wav`, and compare. Objective extra check: capture noise floor
and speech peak with `arecord -V mono` (VU meter) or `sox`/`python` if
available; record the numbers.

Disable in reverse order after the test.

**Pass gate E (microphone):** intelligible speech, no continuous hiss/hum, level
well above noise floor, no dropouts, and the chosen mux/bias values recorded.

---

## 6. Persistence and desktop path

1. Reboot once (separately authorized). After reboot confirm Gate A–C again
   without manual module loading, and record whether mixer state survived
   (expected: no — mixer state is not persisted by default).
2. Optional, only after D/E pass: install/enable a UCM2 profile for the card
   (speaker + mic) and let the UI's sound settings select it. Do not install a
   sound server as part of hardware debugging — test `aplay`/`arecord` first.
3. Record whether the card name/PCM numbering changed between boots.

**Pass gate F:** after reboot the card, both amps and the speaker/mic gates pass
again unchanged.

---

## 7. Acceptance criteria before claiming Audio "Working"

All of the following must be true and recorded with evidence links:

| # | Criterion | Result |
|---|---|---|
| 1 | ADSP firmware present and `remoteproc1` running after boot | ☐ |
| 2 | ALSA card `OnePlus 7` present with 6 playback/6 capture PCMs | ☐ |
| 3 | Both TFA9874 bound on I2C 0x34/0x35 with expected revision | ☐ |
| 4 | Left-only and right-only playback hit different physical speakers; mapping recorded | ☐ |
| 5 | Internal microphone records intelligible speech; mux and bias values recorded | ☐ |
| 6 | Gates A–E reproduce after a reboot with no manual steps | ☐ |
| 7 | No new `dmesg` errors/oops/SMMU faults attributable to audio across the test boots | ☐ |
| 8 | Mixer control dump and all raw logs stored in `docs/evidence/<date>-audio/` | ☐ |

Only then may `README.md` (audio row), `docs/hardware-support-roadmap.md` (audio
row) and `docs/bringup-journal.md` be updated — and the claim must name exactly
what was validated (speakers L/R, internal mic), keeping headset, call audio,
secondary mics and DP audio explicitly unclaimed. Any failure keeps the status
**Not tested**/**Partial** with the failure attached.

---

## 8. Stop and rollback rules

**Stop immediately and do not retry blindly** when any of these occurs:

* no sound card after the firmware fix (one controlled retry with new evidence
  at most — anti-loop policy: maximum 2 failed experiments per root cause);
* kernel oops / SMMU fault / watchdog bite during boot or playback;
* the device gets hot near either speaker, or emits distortion/pop/mechanical
  noise from the amps;
* speaker plays at full volume uncontrollably (TFA profile blunder);
* battery drops below 60 % during a session;
* any slot metadata/`_b` partition is touched by mistake (stop all work).

**Rollback for a bad boot image:** re-flash the previously authorized, verified
`boot_a` image (hash recorded in `docs/recovery…`/`docs/matched-kernel-deploy.md`)
with one authorized `fastboot flash boot_a <verified-image>`; never
`fastboot set_active`, never flash `_b`, never repartition. Rollback for a
firmware-only mistake: remove `adsp.mdt`/`adsp.b*` from `/lib/firmware` — no
partition write is involved.

**Do not:**

* raise TFA boost/DCDC values or add a volume control without a measurement
  plan (stock relies on ADSP speaker protection that this port does not have);
* combine audio changes with display/charger/sensor changes in one boot;
* loop `speaker-test` unattended;
* claim "Working" from a single short test without the reboot gate.

---

## 9. Failure triage (expected first failures)

| Symptom | First checks | Likely cause / next action |
|---|---|---|
| `/proc/asound/cards` = "no soundcards" | firmware present? `dmesg` adsp; `q6asm` probe; DT nodes (`/proc/device-tree/sound/compatible`) | ADSP firmware missing (§1) or DT not applied (`sm8150-sndcard`) |
| Card exists, no speaker output | `amixer` route on; TFA probe lines; `dmesg` TFA status; `aplay -D hw:0,0` exit code | BE route cset missing, amp in reset (GPIO37/100), or slave slot mismatch |
| One speaker only | per-channel tests; which amp bound; slot mapping | one amp missing on I2C (reset line), or both amps on the same TDM slot |
| Amp not on I2C (`0-0034` absent) | `i2cdetect -y 4` (bus 4 = i2c@890000), `dmesg` geni-i2c errors | SE4/DMA issue or reset line; contingency: pinctrl-hog the vendor reset GPIOs / extend driver |
| Capture runs but silent | SLIMbus link mapping patch applied? `AMIC4_5 SEL Mux` set? bias route present? | patch 0002 missing, wrong mux (AMIC5 vs AMIC4), or bias not routed |
| Capture too quiet | micbias 1.8 V vs vendor 2.7 V; ADC4/DEC0 volumes | DT micbias change + volume; re-test |
| Distortion/clipping | stop; check profile/volume | do not continue at higher volume |

---

## 10. Commands that must NOT be run by an agent

Any `adb`, `fastboot`, `ssh` to the device, reboot, flash, slot change, firmware
write, module unbind/rebind of DSP/WLAN drivers, or mixer change on a live
device is outside this plan's agent scope. The owner runs them interactively,
one at a time, after seeing the exact command and its rollback.
