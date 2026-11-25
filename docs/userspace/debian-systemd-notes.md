# Debian 13 (systemd) migration notes — Audio, Sensors, Modem, Cameras userspace

Status: offline notes, 2026-11-25. Companion to
`docs/debian-migration/qualcomm-services.md` (the authoritative service-chain
translation for the proven pmOS/Nura boot) and to
`docs/userspace/install-and-test.md` (the postmarketOS/OpenRC procedure).
Nothing here was executed on Debian.

Labels: **OBSERVED**, **UPSTREAM**, **REFORT**, **INFERRED**, **UNTESTED**.

Scope: the *userspace packaging* of the four subsystems on the staged Debian
trixie/glibc rootfs. Kernel/DT are the same; the differences are the init
system, the package set and the audio/camera userspace versions.

---

## 1. What ports unchanged

| Artifact | Debian path | Notes |
|---|---|---|
| ALSA UCM2 files | `/usr/share/alsa/ucm2/{OnePlus/guacamoleb/HiFi.conf,conf.d/sm8150/OnePlus 7.conf}` | Debian's `alsa-ucm-conf` uses the same layout. Verify the card short name with `aplay -l` exactly as on pmOS. |
| udev rules | `/usr/lib/udev/rules.d/{10-fastrpc,61-guacamoleb-accel-mount-matrix,70-guacamoleb-camera,90-guacamoleb-backlight}.rules` | `systemd-udevd` reads them; the `ACCEL_MOUNT_MATRIX` env is consumed by iio-sensor-proxy, not by a Debian package. |
| modules-load | `/etc/modules-load.d/guacamoleb.conf` | `systemd-modules-load.service` in `sysinit.target`, earlier than `multi-user.target`. |
| SSC served tree | `/usr/share/qcom/sm8150/oneplus/guacamoleb/` | Built by the same extractor; its registry points at `/var/lib/guacamoleb/sensors` (create the directory + symlinks in the image build, or let the registry script run as root). |
| Registry import | `/usr/libexec/guacamoleb-sensors-registry` | `debugfs` on `persist` is the same; Debian package is `e2fsprogs` (already present in a base system). |
| Session helpers | `guacamoleb-autorotate`, `guacamoleb-autobrightness` | Same scripts; run in the user session with the sway socket. On Debian, backlight access is usually granted by `systemd-logind` uaccess ACLs — the group-`video` udev rule is only a fallback. |

## 2. Sensor service ordering on systemd

REFORT shipped an udev `SYSTEMD_WANTS` trick plus a `iio-sensor-proxy`
drop-in. On Debian the *same gate* is better expressed as one oneshot unit, so
the "PD attach once, enumerate before the compositor" invariant is explicit:

```ini
# /etc/systemd/system/guacamoleb-sensors.service
[Unit]
Description=Bring up the SLPI SSC sensor chain (guacamoleb)
After=systemd-modules-load.service systemd-udevd.service dbus.service
Wants=dbus.service
Before=graphical.target
# non-fatal: never block boot on a sensor failure
[Service]
Type=oneshot
ExecStart=/usr/libexec/guacamoleb-sensor-chain
RemainAfterExit=yes
# The PD must not be torn down by a stop at shutdown; the DSP is reset by power.
[Install]
WantedBy=multi-user.target
```

* Keep `iio-sensor-proxy.service` **disabled** (`systemctl disable`) and let the
  chain start it with `systemctl start iio-sensor-proxy.service` (or run it as
  `PartOf`); do not rely on `After=` alone — the enumeration happens inside the
  daemon, not at exec.
* `hexagonrpcd-sdsp` needs a systemd unit too if the Debian package does not
  provide one; simplest is a unit whose `ExecStart=/usr/bin/hexagonrpcd -f
  /dev/fastrpc-sdsp -d sdsp -s -R /usr/share/qcom/sm8150/oneplus/guacamoleb`
  with `User=fastrpc`, started by the gate and `RemainAfterExit=yes`.
* The reference `iio-sensor-proxy` Debian build has **no libssc**. This is a
  hard blocker: rebuild it with `-Dssc-support=enabled` against libssc (and
  carry the REFORT patch that opens sensors before exporting the D-Bus name, or
  at least start it late via the gate). Verify with
  `systemctl cat iio-sensor-proxy` and by checking that
  `HasAccelerometer` becomes true.
* Stage the unit as `Wants`/`After` only (`multi-user.target`), never a
  `Requires=` chain: a sensor failure must not remove the USB recovery path
  (the same rule as the qualcomm-services stage model).

## 3. Modem / QRTR / IPA on systemd

`docs/debian-migration/qualcomm-services.md` already defines the ordering and
the exact unit drop-ins (`rmtfs`, `tqftpserv`, `qcom-pd-mapper-check`,
`rfkill-unblock`, `nftables`). Userspace additions from this work:

* `modules-load.d/guacamoleb.conf` (`qcom_pd_mapper qrtr qrtr_smd`) must be in
  place before `rmtfs` starts; the Debian `modemmanager` package is D-Bus
  activated, so a boot-time modprobe race is the first thing to check if
  `mmcli -L` is empty.
* **Do not enable ModemManager at boot initially.** REFORT/hotdog evidence
  (2026-08-25 modemmanager-preonline-gate) shows D-Bus activation can start it
  before the radio bootstrap is ready. On Debian: `systemctl mask
  ModemManager.service`, verify the rproc/QRTR/rmnet state with
  `guacamoleb-modem-status --wait 30`, then `systemctl unmask && systemctl
  start ModemManager`.
* `rmtfs` must run `-s -P -r` (Debian package default is `-r -P -s`, same
  flags). Keep `-r`: it is the hardware-safety flag for the shared NV
  partitions. `/var/lib/rmtfs` must not be created (directory mode would write
  EFS images into the rootfs).
* No userspace `pd-mapper` is needed on the M2 kernel (in-kernel
  `qcom_pd_mapper`); if a Debian kernel lacks the SM8150 SLPI domains, install
  the userspace `pd-mapper` and order it before `rmtfs` per the qualcomm
  services doc.
* `/lib/firmware/qcom/sm8150/oneplus7/` is populated by the same firmware
  package content; Debian's `firmware-linux-free`/nonfree split differs, so
  ship the local files or a deb equivalent (paths identical).

## 4. Audio on Debian

* Same UCM files; Debian's `alsa-ucm-conf` version may be older than the
  pmOS one. The guacamoleb profile uses only standard UCM2 `Syntax 4`
  (`SectionVerb`, `SectionDevice`, `cset`, `TQ`), so it should load; validate
  with `alsaucm -c <card> list _verbs` before blaming the kernel.
* Session audio: choose one stack. Debian defaults to PipeWire + WirePlumber;
  the REFORT profile works there, but WirePlumber's libcamera monitor can race
  the camera graph (REFORT disables `monitor.libcamera` for CAMSS). Decide once
  and ship the corresponding config.
* TFA9874 speaker protection is still not implemented in userspace; keep the
  same conservative-volume rule as on pmOS.

## 5. Cameras on Debian

This is the largest gap, not a packaging detail:

* Debian trixie's `libcamera` is older than the 0.8.0 softISP series this
  project needs for SM8150 CAMSS + the OnePlus sensors. The OnePlus sensor
  data (IMX586/IMX471 gain/black level, `ipa/simple` tuning) and the softISP
  patches are not in Debian's package.
* Practical route: build the same local libcamera package used on pmOS in the
  Debian rootfs (or a chroot), install to `/usr/lib/libcamera` +
  `/usr/share/libcamera/ipa/softisp/`, and keep the device package's tuning
  files. Until then the camera row stays UNTESTED on Debian even if it works on
  pmOS.
* `v4l-utils` and `libcamera-tools` provide `media-ctl`/`cam`; udev video-group
  rules are identical.

## 6. Audio/sensor session integration on systemd

* Start the two session daemons from the compositor session (sway config
  `exec`/Sxmo hook), not from a system unit: they need `SWAYSOCK`/`WAYLAND_DISPLAY`
  and the user's D-Bus session.
* For Debian's XFCE track (the proven stage-3 desktop), auto-rotate is not
  wired to X; `xrandr` rotation would need a small consumer of
  `net.hadess.SensorProxy` (out of scope here). Auto-brightness similarly needs
  a consumer; the backlight sysfs path is the same.
* If logind grants backlight uaccess, the group-`video` rule can be dropped;
  keep it only if the session user has no logind seat ACL.

## 7. Validation order on Debian

1. Stage 1 (USB NCM SSH) and stage 2 (modem/Wi-Fi) per qualcomm-services.
2. Install the firmware payload files and verify hashes
   (`sha256sum` against `manifests/firmware-subsystems.lock`).
3. `systemctl start guacamoleb-sensors.service`; check `HasAccelerometer`,
   `monitor-sensor --accel/--light` (one client at a time).
4. Audio UCM checks and playback/mic.
5. ModemManager gate + `mmcli` + APN data (owner SIM).
6. Cameras only after building the patched libcamera.
7. Never mark a README row Working from Debian until the same physical
   acceptance criteria as `docs/userspace/install-and-test.md` §9 are met; the
   row is about the device, not the init system, and must state which rootfs
   was used.
