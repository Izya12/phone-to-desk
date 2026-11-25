# device-oneplus-guacamoleb — userspace for the OnePlus 7 (GM1901)

Target: postmarketOS/Nura edge, OpenRC, Sxmo on sway. This package is the
userspace half of Audio, Sensors + Brightness Sensor, Modem/cellular and
Cameras for `guacamoleb` (`SM8150`). The kernel/DT half is owned by the Lead
(`dts/guacamoleb/`, `patches/kernel/`); nothing here edits those trees.

Evidence labels: **OBSERVED** (this unit), **UPSTREAM** (mainline source),
**REFPORT** (guacamole_nura / hotdog OnePlus ports), **INFERRED** (basis
stated), **UNTESTED**, **FAILED**.

Read with: `docs/userspace/install-and-test.md` (owner-authorized install and
hardware gates), `docs/sensors/recon.md` + `docs/sensors/hardware-plan.md`
(sensor evidence and gates), `docs/debian-migration/qualcomm-services.md`
(service chain), `docs/userspace/debian-systemd-notes.md` (systemd track).

---

## 1. What is evidenced, what is not

| Item | State | Basis |
|---|---|---|
| Audio: 2x TFA9874, addresses 0x34/0x35, reset GPIO 37/100; QUAT MI2S 2 rx lines | **OBSERVED (stock DTBO)** | `artifacts/displayport/20261121-1640/stock-dtbo1.txt` fragment@93/94 |
| Audio: UCM control names, AMIC4 capture chain, PCM split 0/1 | **INFERRED** from REFPORT | REFPORT `HiFi.conf` + hotdog mic evidence; must be verified with `amixer`/`aplay` |
| Audio DT (sound card, I2S, SLIMbus, TFA nodes) | **WRITTEN** (`dts/guacamoleb/audio.dtsi`, compiled into the candidate DTB); UNTESTED boot | offline DT build evidence |
| Sensors: path SLPI → FastRPC → hexagonrpcd → libssc → iio-sensor-proxy | **UPSTREAM/REFPORT** | `docs/sensors/recon.md` |
| Sensors: served-tree layout, registry import, gate ordering | **REFPORT**, ported to OpenRC | REFPORT systemd units; hotdog gate script |
| Sensors: part identities (LSM6DSM accel/gyro, MMC5603NJ magnetometer, STK3x3x-family ALS) | **OBSERVED in OEM vendor configs (2026-11-25)**; final selection needs the persist registry read | sensors recon §7; extracted `guacamoleb-sensors-20261115` tree |
| Sensors: mount matrix `-1,0,0;0,-1,0;0,0,1` | **INFERRED, UNTESTED on GM1901** | REFPORT 7 Pro value; Gate S4 decides |
| Sensors: project number 18857 | **OBSERVED** (bootloader `prjname`) | `docs/evidence/2026-11-20-phase0/device-dump/README.md` |
| Modem: MPSS/rmtfs/tqftpserv/IPA/rmnet path | **OBSERVED** for Wi-Fi on this unit; data path **UNTESTED** | `docs/wifi/current-state.md`, qualcomm-services.md |
| Camera: main IMX586 + front IMX471 expected | **INFERRED**; depth sensor identity/支持 not established | OnePlus 7 variant knowledge; the Lead's camera DT decides |
| Camera: tuning files | **INFERRED from REFPORT/7 Pro** | shipped as data; needs a capture on GM1901 to validate |

---

## 2. Build the package

The package consumes a local tarball for the proprietary sensor data (same
pattern as the reference port's `guacamole-sensors-*.tar.gz` and as
`firmware-oneplus-guacamoleb`). The firmware/DSP images themselves go to
`firmware-oneplus-guacamoleb`, not here.

```sh
# 1. Generate the sensor tarball next to this APKBUILD from the LineageOS OTA
#    (runs in a Linux container: needs python3, mcopy, debugfs; read-only,
#    no network):
python3 tools/firmware/extract-subsystem-firmware.py \
    artifacts/lineageos/lineage-24.0-20261115/lineage-24.0-20261115-nightly-guacamoleb-signed.zip \
    --out packaging/device-oneplus-guacamoleb --sensors-only
# Optional per-unit registry snapshot (owner-authorized read-only dump of
# persist made earlier; never mounted read-write):
#   --persist-dump /path/to/read-only-persist-dump

# 2. In a pmaports checkout:
mkdir -p device/testing/device-oneplus-guacamoleb
cp packaging/device-oneplus-guacamoleb/* device/testing/device-oneplus-guacamoleb/
cd ~/.local/var/pmbootstrap
python3 pmbootstrap.py --as-root -y checksum device-oneplus-guacamoleb
python3 pmbootstrap.py --as-root -y build --force device-oneplus-guacamoleb
```

`sha512sums=""` in the APKBUILD is filled by `pmbootstrap checksum`; the
generated tarball is not tracked (proprietary). If the tarball is missing,
abuild fails with `guacamoleb-sensors-20261115.tar.gz: No such file` — that is
intentional.

The package depends on the local `hexagonrpcd` and `iio-sensor-proxy` builds
with the reference patches (writable file service; SSC support + claim-race
patch). On a stock Alpine/pmOS build: `hexagonrpcd` is read-only (the DSP
rewrites ~200 registry files per boot → calibration updates are lost, sensors
still work), and `iio-sensor-proxy` must be built with `-Dssc-support=enabled`.
If those packages are not the patched local builds, see
`docs/userspace/install-and-test.md` §12 (package notes) before validating.

---

## 3. Audio (WCD934x + 2x TFA9874)

Files:
* `HiFi.conf` → `/usr/share/alsa/ucm2/OnePlus/guacamoleb/HiFi.conf`
* `guacamoleb.conf` → `/usr/share/alsa/ucm2/conf.d/sm8150/snd-sm8150.conf`
  (mainline `sound/soc/qcom/sm8150.c` sets driver `sm8150`, card `snd-sm8150`;
  ALSA UCM2 looks up `conf.d/<driver>/<card>.conf`)

What it provides: stereo Speaker (PCM 0, QUAT MI2S, 2ch) and internal Mic
(PCM 1, AMIC4 → ADC4 → DEC0 → SLIM TX0). It is a direct port of REFPORT's
profile, which is hardware-validated on the 7 Pro and 7T Pro. GM1901 shares
the amplifier count and addresses (OBSERVED in the stock DTBO) but the actual
mixer control names only exist after the Lead's audio DT + drivers boot.

Card-name caveat (**OBSERVED in source, UNTESTED on hardware**): the mainline
machine driver hardcodes driver `sm8150` and card name `snd-sm8150`; confirm
with `aplay -l` and, if the running kernel reports different names, rename the
installed file. The audio DT fragment (`dts/guacamoleb/audio.dtsi`) now exists
and enables the ADSP/SLIMbus/codec nodes; it is not yet booted.

```sh
aplay -l
# expected: card 0: sndsm8150 [snd-sm8150], device 0: ...
ls /usr/share/alsa/ucm2/conf.d/sm8150/
```

If the card is `snd-sm8150`, the installed `conf.d/sm8150/snd-sm8150.conf` is
the exact match. Do not symlink two names; UCM picks the exact match.

Not in this profile, by design:
* **Headset**: the OnePlus 7 has no 3.5 mm jack. USB-C headsets appear as a
  separate USB audio card.
* **Earpiece/receiver call path**: the top TFA9874 is also the call receiver;
  the mono `handset` use case and modem call audio are not implemented.
* **Speaker protection**: TFA9874 protection needs ADSP feedback (QUAT MI2S TX
  / VI sense). Until then keep volume conservative during tests.

Exact tests in `docs/userspace/install-and-test.md` §3 (aplay/listen, mic
capture and play-back, speaker left/right, no maximum-volume run).

---

## 4. Sensors (SLPI SSC) and Brightness Sensor (SSC ambient light)

Chain (**UPSTREAM/REFPORT**, must be re-proven on GM1901 — Gate S1..S3):

```
SLPI remoteproc (DT) → /dev/fastrpc-sdsp → hexagonrpcd -s (creates sensor PD,
file server) → QRTR QMI service 400 (Snapdragon Sensor Core) → libssc inside
iio-sensor-proxy → net.hadess.SensorProxy → Sxmo helpers (auto-rotate,
auto-brightness)
```

### 4.1 Served tree

`/usr/share/qcom/sm8150/oneplus/guacamoleb/` (built from the OTA vendor and dsp
partitions by the extractor):

| Path the DSP opens | Backed by | Origin |
|---|---|---|
| `/persist/sensors/registry/registry/*` | `<root>/sensors/registry/` → symlink to `/var/lib/guacamoleb/sensors/registry` | first boot: read-only `debugfs` import from `persist`; packaged snapshot only if `--persist-dump` was used; otherwise an empty registry that the DSP regenerates |
| `/persist/sensors/registry/{sns_reg_version,file1,file2}` | writable files under `/var/lib/guacamoleb/sensors` | pre-created |
| `/vendor/etc/sensors/config/*.json` | `<root>/sensors/config/` | LineageOS vendor partition `/etc/sensors/config` |
| `/vendor/etc/sensors/sns_reg_config` | `<root>/sensors/sns_reg.conf` | LineageOS vendor `/etc/sensors/sns_reg_config` |
| `/sys/devices/soc0/*` | `<root>/socinfo/` | constants: `MTP`, `339`, `Unknown`, `0`, `65536`, `2.2` |
| `/sys/project_info/project_name` | `<root>/project_info/project_name` | `androidboot.prjname` (OBSERVED 18857) |

The registry import never mounts or writes `persist`: it uses `debugfs -R
"rdump ..."` on the block device. If the partition is unreadable it falls back
to the packaged snapshot or to an empty registry (the DSP regenerates it; the
factory calibration of this unit is then lost until persist is readable again).

### 4.2 Services and ordering

OpenRC wiring is one gate service instead of the reference port's systemd
`SYSTEMD_WANTS` udev trick:

* `guacamoleb-sensors` (default runlevel, `need localmount`, `after dbus`)
  runs `/usr/libexec/guacamoleb-sensor-chain`, which:
  1. waits ≤60 s for the SLPI remoteproc to be `running`;
  2. waits ≤30 s for `/dev/fastrpc-sdsp`;
  3. imports the registry (script above);
  4. starts `hexagonrpcd-sdsp` **once** (never restarts it);
  5. waits ≤30 s for QRTR service 400 (`qrtr-lookup`, optional);
  6. starts `iio-sensor-proxy` (removed from all runlevels by post-install);
  7. waits ≤30 s for `HasAccelerometer=true` (positive proof of enumeration).
* `guacamoleb-sensors.initd` is non-fatal for boot; failures are in
  `/var/log/guacamoleb-sensors.log` and `rc-status`.
* `hexagonrpcd-sdsp` gets its served root from
  `/usr/share/hexagonrpcd/hexagonrpcd-sdsp.conf` (`hexagonrpcd_fw_dir`).
* udev: `10-fastrpc.rules` (fastrpc user/group on `/dev/fastrpc-*`),
  `61-guacamoleb-accel-mount-matrix.rules` (matrix, INFERRED).
* modules: `90-guacamoleb-modules.conf` → `/etc/modules-load.d/guacamoleb.conf`
  (`qcom_pd_mapper qrtr qrtr_smd` early).
* The in-kernel `qcom_pd_mapper` is used; **no userspace pd-mapper is started**
  (OBSERVED on this kernel: docs/debian-migration/qualcomm-services.md). If a
  future kernel lacks the SM8150 SLPI domains, install `pd-mapper-openrc` and
  start it before `hexagonrpcd-sdsp` (sensor core registration needs the PD
  map; hotdog evidence).

### 4.3 Session consumers (Sxmo/sway)

Sway/wlroots has no rotation or brightness consumer; both helpers are session
(user) daemons started from `~/.config/sxmo/hooks/sxmo_hook_start.sh`
(example: `sxmo_hook_start.sh.example`):

* `guacamoleb-autorotate` polls
  `net.hadess.SensorProxy.AccelerometerOrientation` and runs
  `swaymsg output DSI-1 transform <t>`. Mapping (normal/90/180/270) is a first
  guess — **UNTESTED**; Gate S5 decides it and requires touch agreement.
* `guacamoleb-autobrightness` polls `AmbientLightLevel`, applies a log-ish lux
  → percent curve with 2 s debounce + floor (never 0), writes
  `/sys/class/backlight/ae94000.dsi.0/brightness`. `90-guacamoleb-backlight.rules`
  gives group `video` write access; add the Sxmo user to `video`.
  Manual override: `touch /run/guacamoleb-autobrightness.off`.

The 8 s fixed delay of the reference systemd drop-in is replaced by the gate's
actual `HasAccelerometer` wait, which is robust against SLPI boot-time variance
(75 ms warm vs ~15 s cold on REFPORT).

---

## 5. Modem / cellular data

Chain (**OBSERVED for Wi-Fi on this unit**, data path **UNTESTED**):
`tqftpserv` (boot) → `rmtfs -s -P -r` (default; `-s` is what starts MPSS) →
MPSS `running` → in-kernel `qcom_pd_mapper`/servreg → IPA (`ipa_fws.mbn`,
`qcom,gsi-loader="self"`) → `rmnet_ipa0` → ModemManager over QRTR.

Package pieces:
* `guacamoleb-radio` (default runlevel, `after rmtfs tqftpserv`) runs the
  **read-only** `guacamoleb-modem-status --wait 30` and always succeeds.
* No ModemManager config is shipped: defaults plus `msm-modem` are what REFPORT
  needed. Enable the daemon only after the preflight looks good:
  `rc-update add modemmanager default` (or start it manually for a test).
* `pd-mapper` userspace is not used (see above).
* `rmtfs` must keep `-r -P`. `-P` serves raw `/dev/disk/by-partlabel`
  partitions read-only; without `-r` it could write the shared `modemst*`/`fsg`
  NV partitions. Never test by restarting a running modem: stopping MPSS with
  WLAN firmware active has caused hard resets/crashdump on sibling ports.

Status helper (safe before any gate):

```sh
guacamoleb-modem-status            # snapshot
guacamoleb-modem-status --wait 30  # bounded wait for rproc + rmnet_ipa0
guacamoleb-modem-status --hash     # also sha256 the installed firmware
```

ACCEPTANCE (owner SIM required): registration, APN/bearer, interface-bound
data check with Wi-Fi disconnected (USB recovery path ready), DNS/HTTPS over
`rmnet_ipa0`, then repeat after logout/restart and after reboot; confirm Wi-Fi
reconnects and MPSS did not crash. Exact steps: `docs/userspace/install-and-test.md`
§5. Calls/SMS are separate and not claimed.

---

## 6. Cameras

Package pieces:
* `70-guacamoleb-camera.rules`: `/dev/media*`, `/dev/video*`,
  `/dev/v4l-subdev*` in group `video`, mode 0660. Add the session user to
  `video`.
* libcamera softISP tuning data installed next to `libcamera-ipa`:
  `/usr/share/libcamera/ipa/softisp/{imx586,imx471}.yaml`.
  * `imx586.yaml`: main rear sensor (expected on every OnePlus 7 variant).
    `Af` is deliberately omitted so the stock simple pipeline can instantiate;
    add it when a libcamera with the contrast-AF patch is installed.
  * `imx471.yaml`: front sensor.
  * These are REFPORT/hotdog-derived and **INFERRED for GM1901** until a
    capture is validated. The 7 Pro files for `s5k3m5`/`imx481` are NOT
    installed: those sensors are 7 Pro-only.
* The depth sensor (5 MP class) has no mainline driver in the reference
  series; do not claim it. The Lead's `dts/guacamoleb/camera.dtsi` decides the
  actual sensor set and slots; if it enables a sensor we do not ship tuning
  for, add the file from the matching libcamera/REFPORT source and label it.

No camera firmware is required by mainline CAMSS on SM8150 (REFPORT runs
IMX586/S5K3M5/IMX481 with no camera firmware package). The firmware package
therefore does not install camera blobs; vendor EEPROM/calibration data stays on
the vendor partition.

Validation: `cam -l` must list the enabled cameras under the simple pipeline;
then a raw capture through the V4L2 subdevices and a processed capture through
libcamera. Camera numbers change between boots; select by device path. Never
write more than a few frames into `/tmp` (3.6 GB tmpfs; a full run can fill it).

---

## 7. Uninstall / rollback

`apk del device-oneplus-guacamoleb device-oneplus-guacamoleb-openrc` removes
only packaged files. It does not touch: `persist` registry (import is
read-only), the served tree state under `/var/lib/guacamoleb`, partitions,
boot slots or firmware. Remove `/etc/modules-load.d/guacamoleb.conf` and the
two `conf.d` UCM files if a stock UCM must win again. Rollback of a failed
kernel/DT image is always re-flashing a previously authorized `boot_a` image —
never a slot switch and never any `_b` partition.
