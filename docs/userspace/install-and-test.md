# Userspace install and hardware test procedure — Audio, Sensors, Brightness, Modem, Cameras

Status: **prepared offline 2026-11-25, not executed.** Every step below that
touches the phone is a separate owner-authorized hardware action. Nothing in
this document has been run against the device by the packaging work.

Target: OnePlus 7 (GM1901, `guacamoleb`, SM8150), postmarketOS/Nura edge,
OpenRC, Sxmo on sway. Packages: `packaging/device-oneplus-guacamoleb` and
`packaging/firmware-oneplus-guacamoleb` (plus the Lead's kernel/DT image and
the local `hexagonrpcd`/`iio-sensor-proxy`/`libcamera` builds).

Labels: **OBSERVED** (this unit), **UPSTREAM**, **REFPORT** (guacamole_nura /
hotdog), **INFERRED**, **UNTESTED**, **FAILED**.

---

## 0. Policy preconditions (read before any step)

From `AGENTS.md` and `docs/slot-b-preservation.md`; they are not optional:

1. **Verified serial `37d5a1f7`** only. Stop if the bootloader/USB identity is
   different.
2. **Slot A only.** Slot B is the protected Android recovery environment: never
   flash, erase, format, repurpose or boot it, never switch slots, never touch
   A/B metadata, retry counters or AVB. All commands below are slot-A
   (re)flashes via the project's established boot-image procedure.
3. **Rollback reference:** the last authorized `boot_a` image hash, recorded
   before the session. Rollback = re-flash that image; never a slot switch.
4. **One experimental variable per step.** Every boot/flash needs separate
   owner authorization; approval covers only the named operation.
5. **Preserve `persist`, `fsg`, `modemst1/2`, `fsc`.** The sensor registry
   import is a read-only `debugfs` read; `rmtfs` keeps `-r -P` (read-only EFS).
   Never mount `persist` read-write.
6. **Recovery path ready before any boot:** USB NCM `usb0` 172.16.42.1 with SSH
   (and the dock's USB HID / Bluetooth HID as fallbacks). A missing USB device
   is not proof of boot and not proof of failure.
7. **Battery:** read `/sys/class/power_supply/qcom-battery/capacity` and
   `status` before flashing/booting; keep the phone on the 5 V DCP charger when
   the screen will be on for long tests.
8. **Stop rules** are in §9. Two failed experiments for the same root cause end
   the investigation until new evidence exists.

Record for every step: date/time, boot ID, kernel version, image/DTB sha256,
commands, raw output, outcome, next step. Raw logs stay under `artifacts/`, not
in this doc.

---

## 1. Build inputs to have ready (host side)

> **Hard prerequisite:** `adsp.*`, `slpi.*` and `ipa_fws.mbn` are proprietary
> and **not shipped by this repository**. You must generate the firmware bundle
> locally with `tools/firmware/extract-subsystem-firmware.py` (see the firmware
> package README) before the audio, sensor and cellular-data gates. Without
> them: Audio has no ADSP, sensors have no SLPI (and no SSC), and the modem has
> no IPA data path — those gates cannot pass, no matter what the userspace does.
>
> **Status 2026-11-25: the bundle has been generated offline and both packages
> have been built.** Bundle `firmware-oneplus-guacamoleb-20261125.tar.gz`
> (92 files, sha256 `197ac65c…`): ADSP.HT.5.0.1-00196-SM8150-1,
> SLPI.HY.2.2-00121-SM8150AZL-1, CDSP.HT.2.0.1-00172-SM8150-2, `ipa_fws.mbn`
> (`492fac9524f37f92…`), 5 PD `.jsn`, verified Wi-Fi/modem merged. Built APKs:
> `firmware-oneplus-guacamoleb-20261125-r0.apk` sha256 `30820824…`,
> `device-oneplus-guacamoleb-1-r0.apk` sha256 `0c57ea3a…`. All files are hashed
> in `manifests/firmware-subsystems.lock` (176 entries). The LineageOS SLPI is
> 2.2-00121 (REFORT saw that generation fail to instantiate the LSM6DSM on the
> 7T Pro); if sensors do not enumerate, regenerate from an OOS 11 OTA
> (2.2-00083). Everything is still UNTESTED at runtime.

```sh
# 0. use the prebuilt APKs (artifacts/pmos/2026-11-25/) or rebuild offline:
#    the recipes' sha512sums are already filled, tarballs live in
#    artifacts/firmware/bundle-20261125/; copy them next to the APKBUILDs and run
#    python3 tools/userspace/fill-apkbuild-checksums.py <pkgdir>
#    pmbootstrap --as-root --offline -y build --force <pkg>   (privileged
#    container with binfmt_misc mounted; no network needed)

# 1. firmware package: 107 package entries incl. adsp.mdt/slpi.mbn/ipa_fws.mbn
apk info -L firmware-oneplus-guacamoleb

# 2. device package: UCM2, sensor tree, udev rules, daemons
apk info -L device-oneplus-guacamoleb

# 3. kernel/DT image from the Lead: build/... boot image whose DTB contains
#    sound/q6afe/q6asm/WCD934x/TFA9874 (audio), SLPI remoteproc + fastrpc pool +
#    qcom,vmids (sensors), IPA node (data), camss/cci (cameras).
#    Candidate: build/bringup-kernel/boot-subsystems.img sha256 4a497653…
#    Record its sha256 and the DTB sha256.

# 4. local userspace packages (REFORT patches):
#    hexagonrpcd 0.4.0-r4 (writable file service patches 0001-0004)
#    iio-sensor-proxy 3.9 (SSC/libssc + claim-race patch)
#    libcamera with OnePlus sensor data + softISP patches (camera only)
```

Have the APKs on the host; install over the USB NCM link (the phone reaches
the host at 172.16.42.2, or `adb push` to /tmp if adbd is available). Example:

```sh
scp firmware-oneplus-guacamoleb-*.apk device-oneplus-guacamoleb-*.apk \
    pmos@172.16.42.1:/tmp/
ssh pmos@172.16.42.1
sudo apk add --allow-untrusted /tmp/firmware-oneplus-guacamoleb-*.apk
sudo apk add --allow-untrusted /tmp/device-oneplus-guacamoleb-*.apk
sync
```

Do **not** reboot immediately after the first install: verify file placement
first (§2.4). If a local package repository is configured on the host
(`python3 -m http.server` on 172.16.42.2), `apk add pkg=version` also works and
keeps pins consistent; keep the pinned versions (a large upstream `apk add` can
replace them).

---

## 2. Expected state after install (no hardware action beyond this)

### 2.1 Kernel and DT (must be OK before any subsystem test)

```sh
uname -r                                     # the authorized kernel
cat /proc/device-tree/model                  # OnePlus 7
cat /proc/device-tree/compatible | tr '\0' '\n'
# remote processors: expect modem, adsp, slpi (cdsp optional)
for r in /sys/class/remoteproc/remoteproc*; do
    echo "$r $(cat $r/name) $(cat $r/state) $(cat $r/firmware)"
done
ls -l /dev/fastrpc-*                         # adsp + sdsp once the DSPs are up
dmesg | grep -iE 'qcom_q6v5_pas|fastrpc|slpi|adsp|wcd934|tfa9874|snd|ipa'
```

Expected for the audio DT: a sound card in `/proc/asound/cards`, WCD934x on
SLIMbus, TFA9874 at I2C addresses 0x34/0x35. Expected for sensors: SLPI
`running`, `/dev/fastrpc-sdsp`, and `assigned reserved memory node
fastrpc-shared-pool` in dmesg. Expected for data: the IPA node probes and
`rmnet_ipa0` appears after the modem starts.

### 2.2 Installed files

```sh
# firmware
ls -l /lib/firmware/qcom/sm8150/oneplus7/ | grep -E 'modem|adsp|slpi|cdsp|ipa|\.jsn'
ls -l /lib/firmware/ath10k/WCN3990/hw1.0/
ls -l /lib/firmware/tfa98xx.cnt 2>/dev/null    # reference only, not loaded
# device package
ls -l /usr/share/alsa/ucm2/OnePlus/guacamoleb/ /usr/share/alsa/ucm2/conf.d/sm8150/
ls -l /usr/share/qcom/sm8150/oneplus/guacamoleb/{sensors,sdsp,socinfo}
cat /usr/share/qcom/sm8150/oneplus/guacamoleb/socinfo/{hw_platform,soc_id}
ls -l /etc/init.d/guacamoleb-* /usr/lib/udev/rules.d/*guacamoleb* \
      /usr/lib/udev/rules.d/10-fastrpc.rules
```

### 2.3 Services installed but not yet trusted

```sh
rc-status -a | grep -E 'guacamoleb|hexagonrpcd|iio-sensor|rmtfs|tqftpserv|modemmanager'
# expected after post-install:
#   guacamoleb-sensors  default
#   guacamoleb-radio    default
#   iio-sensor-proxy and hexagonrpcd-sdsp NOT in any runlevel
```

### 2.4 Record install integrity

```sh
sha256sum /lib/firmware/qcom/sm8150/oneplus7/modem.mdt
sha256sum /usr/share/qcom/sm8150/oneplus/guacamoleb/sensors/sns_reg.conf
apk info -L firmware-oneplus-guacamoleb | wc -l
```
Compare with `manifests/firmware-subsystems.lock`. On any mismatch stop: the
next boot would run with unattested firmware.

---

## 3. Audio (speakers + internal microphone)

**Precondition:** the Lead's audio DT is booted and the kernel has the TFA9874
driver (`CONFIG_SND_SOC_TFA9874=m`) and the QDSP6/WCD934x stack.

```sh
# 3.1 Card and controls
aplay -l
amixer -c 0 controls | grep -E 'QUAT_MI2S|AMIC|SLIM TX|QUAT_MI2S_RX Volume'
# UCM sanity without playing:
alsaucm -c <card-name> list _verbs
alsaucm -c <card-name> set _verb HiFi
alsaucm -c <card-name> list _devices

# 3.2 Speaker playback at SAFE volume (never max: no speaker protection yet)
alsaucm -c <card-name> set _verb HiFi
alsaucm -c <card-name> set _enadev Speaker
speaker-test -D hw:0,0 -c 2 -t sine -f 440 -l 1
# left/right identification: play a stereo test file or
#   speaker-test -D hw:0,0 -c 2 -t wav -w /usr/share/sounds/... (left/right naming)
aplay -D plughw:0,0 /usr/share/sounds/alsa/Front_Left.wav
aplay -D plughw:0,0 /usr/share/sounds/alsa/Front_Right.wav

# 3.3 Microphone capture then playback
arecord -D hw:0,1 -f S16_LE -r 48000 -c 1 -d 5 /tmp/mic.wav
aplay -D plughw:0,0 /tmp/mic.wav

# 3.4 Sound server route (if PipeWire/PulseAudio is the session server)
wpctl status ; pactl list cards short
# play a file through the session, select "HiFi__Speaker" sink, then set source
```

**Acceptance (Audio row):** both speakers produce sound at low volume, left and
right are distinct, the internal mic records intelligible speech that plays
back, and the same routes work after a reboot from desktop applications. Record
HDMI/Bluetooth/call audio separately; do not claim them. Earpiece/call audio is
NOT in this profile (documented gap) and must not be claimed.

Failure triage: card absent -> DT/driver; card present but controls missing ->
UCM/DT mismatch (update mixer names); playback silent but controls set ->
TFA9874 not powered/unmuted or wrong MI2S backend; mic silent -> wrong AMIC pad
or MIC BIAS; card probe failure when opening capture -> PCM split violated.

---

## 4. Sensors / auto-rotate (SLPI SSC)

**Do not start `hexagonrpcd` by hand if the gate service is enabled.** The PD is
created on the first attach; a failed attach requires a reboot, and the SLPI
cannot be restarted hot (REFORT/hotdog).

```sh
# 4.1 Gate status and log
rc-service guacamoleb-sensors status
cat /var/log/guacamoleb-sensors.log
pgrep -a hexagonrpcd ; pgrep -a iio-sensor-proxy
cat /usr/share/qcom/sm8150/oneplus/guacamoleb/project_info/project_name  # 18857

# 4.2 SSC/QRTR
qrtr-lookup | grep -E '^ *400 '           # Snapdragon Sensor Core
# 4.3 D-Bus proxy properties (system bus)
gdbus introspect --system --dest net.hadess.SensorProxy \
    --object-path /net/hadess/SensorProxy | grep -E 'HasAccel|HasAmbient|HasProx'
# or: busctl --system get-property net.hadess.SensorProxy /net/hadess/SensorProxy \
#       net.hadess.SensorProxy HasAccelerometer

# 4.4 Sensor samples — ONE client at a time (REFPORT wedged with three)
sudo monitor-sensor --accel
sudo monitor-sensor --light
sudo monitor-sensor --proximity
```

**Orientation + mount matrix (Gate S4):** phone flat, screen up, portrait:
accelerometer should read x~=0, y~=0, z~=+9.8 with the correct matrix. Rotate
through portrait, landscape-left, portrait-inverted, landscape-right, then
face-down and two tilts; `AccelerometerOrientation` must match reality within
~3 s. The shipped matrix (`-1,0,0;0,-1,0;0,0,1`) is REFPORT's 7 Pro value and is
**INFERRED/UNTESTED** for GM1901. If it is wrong:

```sh
sudo vi /usr/lib/udev/rules.d/61-guacamoleb-accel-mount-matrix.rules
udevadm control --reload-rules
udevadm trigger --subsystem-match=misc
sudo rc-service iio-sensor-proxy restart      # never restart hexagonrpcd
```

**Auto-rotate in Sxmo/sway (Gate S5):** install the example hook
(`/usr/share/guacamoleb/sxmo/sxmo_hook_start.sh.example`) as
`~/.config/sxmo/hooks/sxmo_hook_start.sh`, start a session, and confirm:
DSI-1 transforms within ~1 s in all four orientations, touch input follows the
UI, DP-1 keeps its own orientation, no SMMU/DPU fault in dmesg over 10
rotations, and no blanking (the legacy `WLR_DRM_NO_ATOMIC=1` path does not
resume scanout after a blank). The orientation-to-transform table in
`/usr/libexec/guacamoleb-autorotate` is UNTESTED; fix the table from observed
results, do not paper over touch mismatch with a manual matrix.

---

## 5. Brightness Sensor (SLPI SSC ambient light) + auto-brightness

```sh
# 5.1 Raw ALS response (Gate S6a), one client only, 10 s per stimulus:
sudo monitor-sensor --light
# sequence: hand-covered -> lights off -> normal indoor -> desk lamp ->
#           direct lamp -> (short) direct sunlight
# expect a monotonic non-decreasing lux sequence with a clear span.
# REFPORT reference: ~20 lux dim room, ~262 lux under a lamp.

# 5.2 Backlight actuator
cat /sys/class/backlight/ae94000.dsi.0/{max_brightness,brightness,actual_brightness}
# the Sxmo user must be in group video (udev rule); test:
id -nG | tr ' ' '\n' | grep -x video
echo 300 | sudo tee /sys/class/backlight/ae94000.dsi.0/brightness   # root sanity
echo 300 > /sys/class/backlight/ae94000.dsi.0/brightness           # user sanity

# 5.3 Auto-brightness daemon (Gate S6c)
/usr/libexec/guacamoleb-autobrightness &        # or start via the Sxmo hook
tail -f /var/log/messages | grep guacamoleb-autobrightness
# cover/uncover, lamp on/off: brightness follows with ~2 s debounce, never 0
touch /run/guacamoleb-autobrightness.off        # manual hold
rm /run/guacamoleb-autobrightness.off           # resume
```

**Acceptance (Brightness Sensor row):** lux responds monotonically to physical
stimuli (S6a), the daemon applies a value within 10 s of the first sample,
tracks cover/light changes with no oscillation over 30 s holds, manual override
holds, killing `iio-sensor-proxy` keeps the last value and recovery does not
need a reboot, and no new backlight/DCS warnings over 20 changes. Proximity is
a secondary item (S6b): record near/far transitions or mark PARTIAL.

---

## 6. Modem / cellular data (owner SIM required)

**Preconditions:** Wi-Fi/modem path is the proven baseline; this step adds the
IPA data path and ModemManager. Use a SIM the owner explicitly provides.

```sh
# 6.1 Read-only preflight via the package helper
sudo guacamoleb-modem-status --wait 30
# expect: modem remoteproc running, rmnet_ipa0 present, QRTR nodes/services,
#         ModemManager process absent until explicitly started.

# 6.2 Enable ModemManager only after 6.1 looks good
sudo rc-update add modemmanager default
sudo rc-service modemmanager start
mmcli -L
mmcli -m 0 | sed -n '1,40p'        # IMEI, revision, state, SIM

# 6.3 APN + data (NetworkManager; adjust APN to the owner's carrier)
nmcli connection add type gsm ifname '*' con-name cellular apn '<APN>'
nmcli connection up cellular
ip -4 addr show rmnet_ipa0
ip route

# 6.4 Interface-bound data check with Wi-Fi disconnected
#     (USB NCM stays up for recovery; do NOT disable usb0)
sudo nmcli radio wifi off
curl --interface rmnet_ipa0 -sS -m 20 https://example.com -o /dev/null -w '%{http_code}\n'
getent hosts example.com
# then restore Wi-Fi and confirm it reconnects and MPSS did not crash:
sudo nmcli radio wifi on
sudo guacamoleb-modem-status
```

**Protection rules:** never restart a running modem (`rmtfs` stop/start,
`echo stop > .../remoteproc*/state`) to "fix" data; a modem stop with WLAN
firmware active has caused hard resets/crashdump on sibling ports. Never
disable/remove `usb0` during a test: it is the recovery path. Keep `rmtfs`
arguments `-s -P -r`; `-r` prevents writes to shared NV partitions. If
ModemManager must be restarted, prefer `rc-service modemmanager restart` and
verify `rmnet_ipa0` still exists.

**Acceptance (Modem row):** registration on the owner's SIM, APN/bearer
session, assigned route on `rmnet_ipa0`, DNS+HTTPS over cellular specifically
(interface-bound check above), repeat after a restart/logout and after a
reboot, Wi-Fi reconnects, no MPSS crash/recovery in dmesg. Calls/SMS are
separate rows and are not claimed here. If SIM is absent: record state
`failed: sim-missing` and the exact QMI/UIM output; do not mark the row.

---

## 7. Cameras (one sensor at a time)

**Precondition:** Lead's CAMSS/CCI DT and drivers; package rules installed; user
in group `video`.

```sh
# 7.1 Enumeration
ls -l /dev/media* /dev/video*
media-ctl -p -d /dev/media0 | sed -n '1,120p'
cam -l                                   # libcamera simple pipeline
v4l2-ctl --list-devices

# 7.2 Raw capture through the graph (main sensor example; select by path,
#     camera numbering changes between boots)
cam --camera '/base/soc@0/cci@ac4a000/i2c-bus@1/camera@1a' \
    --stream role=raw --capture=5 --file=/tmp/raw.bin
# or a single frame with v4l2-ctl on the selected /dev/videoN

# 7.3 Processed capture via libcamera (software ISP)
cam --camera '<path>' --stream role=viewfinder --capture=1 --file=/tmp/frame.bin
```

Tuning data: `imx586.yaml` + `imx471.yaml` are installed under
`/usr/share/libcamera/ipa/softisp/` and are REFPORT-derived (**INFERRED for
GM1901** until a capture is visually validated). `Af` is omitted on purpose so
the stock softISP can instantiate; add it only with the contrast-AF libcamera
build. The 7 Pro-only sensors (S5K3M5/IMX481) are not tuned here; the Lead's
camera DT decides which sensors are enabled — if it enables one without tuning
data, add the matching file and re-test.

**Acceptance (Cameras row):** at least one sensor produces a real image (raw
sequence, then a viewable processed frame), stable across app reopen and reboot;
repeat per physically present sensor. One working sensor = Partial, not
Working, until the remaining in-scope sensors pass. Never write more than a few
frames to `/tmp` (3.6 GB tmpfs; a full processed run fills it and breaks other
tools).

---

## 8. Debian / systemd migration track

The same userspace data and udev rules apply, but the service layer changes.
Read `docs/userspace/debian-systemd-notes.md` before porting. Key differences:
systemd ordering replaces the OpenRC gate; `iio-sensor-proxy` still needs the
SSC/libssc build; ModemManager's D-Bus activation must be gated per
`docs/debian-migration/qualcomm-services.md`; the camera path needs a patched
libcamera (Debian's build has no libssc and no OnePlus tuning).

---

## 9. Stop rules, rollback, and when a row becomes "Working"

**Stop immediately (no retry without new instrumentation)** on:

1. SMMU context fault for SLPI streams `0x5a1..0x5a3`, SLPI crash loop, or a
   watchdog/hard reset right after a sensor step.
2. Phone unreachable on USB for > 60 s during a test (disappearance is not
   success, and not proof of failure either).
3. The sensor PD attach kills/wedges the SLPI twice in a row.
4. Two consecutive failed experiments for one root cause (project rule).
5. Any hint that a shared NV partition (`persist`, `fsg`, `modemst*`, `fsc`)
   could be written.
6. A new display/SMMU fault signature during audio/rotation/brightness tests.

**Rollback:** re-flash the previously authorized `boot_a` image (recorded
sha256). Never switch slots, never write any `_b` partition. After rollback,
verify USB SSH, display and battery, and record the result; keep the failed gate
marked FAILED with its signature.

**Row acceptance** (mirrors `docs/hardware-support-roadmap.md` and
`README.md`; a row is only "Working" with the owner's observation recorded):

| Row | Becomes Working only when |
|---|---|
| Audio | Speakers (stereo, left/right) and internal mic pass after reboot from desktop apps; HDMI/BT/call audio recorded separately and not implied |
| Sensors / auto-rotate | Gate S4 + S5 pass in all four orientations, touch agrees, DP-1 unaffected, no fault over 10 rotations |
| Brightness Sensor (ambient light) | Gate S6a + S6c pass; proximity is recorded separately (PARTIAL if silent) |
| Modem / cellular data | registration + APN/bearer + interface-bound DNS/HTTPS + repeat after restart and reboot, with no MPSS crash |
| Cameras | each in-scope sensor yields a real image; one sensor only = Partial |

If a row cannot reach its criteria, record exactly which leg failed and the raw
evidence pointer; do not relax the criterion.

---

## 10. Quick diagnostic appendix

```sh
# one-shot health
sudo guacamoleb-modem-status
rc-service guacamoleb-sensors status; rc-service guacamoleb-radio status
tail -n 50 /var/log/guacamoleb-sensors.log
for r in /sys/class/remoteproc/remoteproc*; do echo "$r $(cat $r/name) $(cat $r/state)"; done
ls -l /dev/fastrpc-* /dev/media* 2>&1
dmesg | grep -iE 'fault|slpi|fastrpc|ipa|tfa9874|wcd934|snd|imx586|imx471|camss'
# sensor D-Bus dump (one client at a time!)
gdbus call --system --dest net.hadess.SensorProxy --object-path /net/hadess/SensorProxy \
    --method org.freedesktop.DBus.Properties.GetAll net.hadess.SensorProxy
```

Do not restart `hexagonrpcd`/`hexagonrpcd-sdsp` after it attached; reboot
instead. Do not stop a running modem. Do not test rotation/backlight with a
blanking timeout active.
