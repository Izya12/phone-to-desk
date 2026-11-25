# systemd units for the GM1901 Debian 13 migration

Migration of the Qualcomm userspace/services stack from the working postmarketOS
(OpenRC, musl) boot to Debian 13 trixie (systemd, glibc) on the same M2 kernel
(`7.0.0-sm8150-panel`).  The analysis behind every ordering decision is in
`docs/debian-migration/qualcomm-services.md`; this directory only holds the
artifacts you install.

Everything is **staged**.  Stage 1 must work before anything else; stage 2/3
failures are never allowed to block stage 1 or the recovery SSH path.

| Stage | Purpose | Units in this tree |
|---|---|---|
| 1 | Boot systemd, USB NCM recovery SSH, matched modules, zram | `usb-gadget-ncm.service`, `zram-swap.service` (optional), `modules-load.d/*`, `networkd/10-usb0.network`, `NetworkManager/conf.d/10-unmanaged-usb0.conf`, `sysctl.d/90-zram.conf`, `initramfs/usb-gadget-early.sh` |
| 2 | Qualcomm QRTR/remoteproc stack, Wi-Fi/BT ordering, firewall | `qcom-pd-mapper-check.service`, `qcom-modem-status.service` (optional), `rfkill-unblock.service`, `rmtfs.service.d/*`, `tqftpserv.service.d/*`, `nftables/nftables.d/*` (optional), `firmware/sync-firmware.sh` |
| 3 | Desktop (XFCE via getty autologin) | `getty@tty1.service.d/*`, `xfce-autostart/*` |

## Why so few unit files? (deliberate)

Most of the OpenRC services have a **native Debian unit** that is already
correct; replacing those would be a maintenance hazard.  We only ship:

1. units for things Debian has no unit for (USB NCM gadget, zram-with-pmOS-sizing,
   PD-mapper guard, rfkill-unblock, post-rmtfs diagnostics);
2. **drop-ins** for the two Debian units that lack the Qualcomm ordering
   (`rmtfs.service`, `tqftpserv.service`);
3. one drop-in for console autologin.

| OpenRC original (observed runlevel) | Debian mechanism used here |
|---|---|
| `devfs`, `udev`, `udev-trigger`, `udev-settle`, `udev-postmount`, `dmesg` (sysinit) | native `systemd-udevd`/`systemd-udev-trigger`/`systemd-journald`; `udev-settle` intentionally **not** re-created (deprecated, and our preflight waits for the specific devices it needs) |
| `systemd-sysusers`, `systemd-tmpfiles-setup*` (sysinit/boot) | native Debian units |
| `modules` (boot) | `modules-load.d/*.conf` (native `systemd-modules-load`) |
| `tqftpserv` (boot) | Debian package `tqftpserv` + drop-in |
| `rmtfs` (default) | Debian package `rmtfs` + drop-in |
| `unudhcpd.usb0` (boot) | `networkd/10-usb0.network` (DHCPServer) |
| `postmarketos-zram-swap` (default) | `zram-swap.service` + `sysctl.d/90-zram.conf` |
| `dbus`, `sshd`, `chronyd`, `nftables`, `wpa_supplicant`, `networkmanager`, `elogind`, `haveged` | native Debian units (`dbus`, `ssh`, `chrony`, `nftables`, `wpa_supplicant`, `NetworkManager`, `systemd-logind`) |
| `bluetooth` (default) | native `bluetooth.service` (BlueZ) |
| `rfkill` (default) | `rfkill-unblock.service` |
| `routewrangler` (default) | **not ported** — its observed effect (usb0 must not become the default route) is obtained by networkd having no gateway on usb0 + NM `never-default` |
| `sleep-inhibitor` (default) | **not ported** — Nura-edge helper; systemd-logind inhibitors replace it |
| `haveged` (default) | **not ported** — Debian uses kernel jitter entropy + `systemd-random-seed`; install `haveged` only if you want it |
| `local`, `/etc/local.d/*.start` | `/etc/systemd/system/*.service`-style oneshots; the only reference script was a BlueZ start workaround that Debian does not need |
| `osclock`, `swclock-offset-boot` | Debian `fake-hwclock` (optional) + chrony `makestep`; no unit needed |
| `cgroups` (default) | native (systemd is the cgroup manager; unified hierarchy already active) |
| `logbookd` (crashed on reference boot) | **not ported** (journald) |
| `agetty -a pmos -J tty1` (inittab) | `getty@tty1.service` + drop-in + `xfce-autostart/*` dotfiles |

## Install — STAGE 1 (mandatory, do this first)

Assume `$R` is the mounted Debian rootfs (for example `/mnt/debian-root`) and you
are root inside a chroot or with `--root`-style paths adapted.

```sh
# --- files ---------------------------------------------------------------
install -Dm0644 modules-load.d/10-qcom-pd-mapper.conf  "$R/etc/modules-load.d/10-qcom-pd-mapper.conf"
install -Dm0644 modules-load.d/10-qcom-core.conf       "$R/etc/modules-load.d/10-qcom-core.conf"
install -Dm0644 networkd/10-usb0.network               "$R/etc/systemd/network/10-usb0.network"
install -Dm0644 NetworkManager/conf.d/10-unmanaged-usb0.conf \
                                                        "$R/etc/NetworkManager/conf.d/10-unmanaged-usb0.conf"
install -Dm0644 sysctl.d/90-zram.conf                  "$R/etc/sysctl.d/90-zram.conf"       # optional with zram
install -Dm0755 helpers/usb-gadget-ncm.sh              "$R/usr/local/libexec/usb-gadget-ncm.sh"
install -Dm0644 units/stage1/usb-gadget-ncm.service    "$R/etc/systemd/system/usb-gadget-ncm.service"
# optional zram:
install -Dm0755 helpers/zram-swap.sh                   "$R/usr/local/libexec/zram-swap.sh"
install -Dm0644 units/stage1/zram-swap.service         "$R/etc/systemd/system/zram-swap.service"

# --- packages (inside the staged system, e.g. chroot) --------------------
apt-get install -y systemd openssh-server network-manager iproute2 util-linux \
                   kmod udev chrony rfkill
#   systemd           : PID 1, udev, journald, systemd-networkd, logind
#   network-manager   : Wi-Fi fallback (and wlan0 in stage 2)
#   openssh-server    : recovery SSH
#   chrony            : time; matches pmOS chronyd (makestep 1 -1)
#   rfkill            : the rfkill tool used by rfkill-unblock.sh (stage 2)

# --- enable --------------------------------------------------------------
systemctl enable systemd-networkd.service
systemctl enable usb-gadget-ncm.service
systemctl enable ssh.service
systemctl enable NetworkManager.service
systemctl enable chrony.service
systemctl enable zram-swap.service          # optional
systemctl disable systemd-timesyncd.service # if present: never run two NTP clients
```

Stage 1 is **complete** when, after boot: `usb0` has `172.16.42.1/16`, a PC on the
USB port receives a `172.16/16` lease, and `ssh pmos@172.16.42.1` reaches the
Debian rootfs.  Only then touch stage 2.

Optional but strongly recommended for stage 1: also install the initramfs hook
(`initramfs/usb-gadget-early.sh`) into the custom initramfs that mounts the
Debian image, so USB recovery exists even when userspace never starts.

## Install — STAGE 2 (hardware integration)

```sh
# firmware first (operator, root, during staging — see firmware/sync-firmware.sh)
./firmware/sync-firmware.sh "$R" /path/to/firmware-all.sha256

install -Dm0755 helpers/qcom-pd-mapper-check.sh    "$R/usr/local/libexec/qcom-pd-mapper-check.sh"
install -Dm0755 helpers/qcom-rmtfs-preflight.sh    "$R/usr/local/libexec/qcom-rmtfs-preflight.sh"
install -Dm0755 helpers/qcom-modem-status.sh       "$R/usr/local/libexec/qcom-modem-status.sh"
install -Dm0755 helpers/rfkill-unblock.sh          "$R/usr/local/libexec/rfkill-unblock.sh"

install -Dm0644 units/stage2/qcom-pd-mapper-check.service "$R/etc/systemd/system/qcom-pd-mapper-check.service"
install -Dm0644 units/stage2/qcom-modem-status.service    "$R/etc/systemd/system/qcom-modem-status.service"
install -Dm0644 units/stage2/rfkill-unblock.service       "$R/etc/systemd/system/rfkill-unblock.service"
install -Dm0644 units/stage2/rmtfs.service.d/10-qcom-ordering.conf \
        "$R/etc/systemd/system/rmtfs.service.d/10-qcom-ordering.conf"
install -Dm0644 units/stage2/tqftpserv.service.d/10-qcom-ordering.conf \
        "$R/etc/systemd/system/tqftpserv.service.d/10-qcom-ordering.conf"

apt-get install -y rmtfs tqftpserv bluez firmware-atheros
#   rmtfs/tqftpserv : Debian trixie packages (both ship a systemd unit; the
#                     trixie rmtfs unit already runs exactly `rmtfs -r -P -s`)
#   bluez           : bluetoothd (stage 2; kernel does the QCA firmware upload)
#   firmware-atheros: not used if you transplanted the verified tree — skip it
#                     unless you intentionally want Debian's blobs

systemctl enable qcom-pd-mapper-check.service
systemctl enable qcom-modem-status.service   # optional diagnostics
systemctl enable rfkill-unblock.service
systemctl enable tqftpserv.service
systemctl enable rmtfs.service
systemctl enable bluetooth.service
systemctl enable wpa_supplicant.service      # only if NetworkManager does not pull it
```

Ordering is enforced by the drop-ins, not by install order:
`systemd-modules-load` (qcom_pd_mapper) → `qcom-pd-mapper-check` →
`tqftpserv` → `rmtfs -s` (publishes QMI, then starts the modem) → modem firmware
→ PD maps (`qcom_common.pd-mapper.0`) + TFTP firmware fetch.

Optional firewall (only if you actually install `nftables`):

```sh
install -Dm0644 nftables/nftables.d/10_dhcp.nft      "$R/etc/nftables.d/10_dhcp.nft"
install -Dm0644 nftables/nftables.d/51_usb_inet.nft  "$R/etc/nftables.d/51_usb_inet.nft"
install -Dm0644 nftables/nftables.d/50_sshd.nft      "$R/etc/nftables.d/50_sshd.nft"
# and make sure /etc/nftables.conf contains:  include "/etc/nftables.d/*.nft"
systemctl enable nftables.service
```

## Install — STAGE 3 (desktop)

```sh
install -Dm0644 units/stage3/getty@tty1.service.d/10-autologin.conf \
        "$R/etc/systemd/system/getty@tty1.service.d/10-autologin.conf"
install -o 10000 -g 10000 -m0644 xfce-autostart/dot-profile      "$R/home/pmos/.profile"
install -o 10000 -g 10000 -m0755 xfce-autostart/dot-xinitrc      "$R/home/pmos/.xinitrc"
install -o 10000 -g 10000 -m0755 xfce-autostart/dot-xfce-session "$R/home/pmos/.xfce-session"

apt-get install -y xfce4 xorg xinit xterm dbus-x11 polkitd upower xfce4-power-manager
systemctl enable getty@tty1.service
systemctl disable lightdm.service 2>/dev/null || true   # never install both
# create the user if it does not exist yet (uid 10000 keeps /home ownership
# compatible with a copied pmOS home directory):
useradd -m -u 10000 -s /bin/bash -G sudo,netdev pmos
install -d -o pmos -g pmos -m0700 "$R/home/pmos/.ssh"
# copy the reference authorized_keys (observed: one key, 94 bytes)
```

## Verify after boot

```sh
systemctl --failed
journalctl -b -u usb-gadget-ncm -u qcom-pd-mapper-check -u rmtfs -u tqftpserv --no-pager
systemctl status usb-gadget-ncm.service rmtfs.service tqftpserv.service
ip -brief addr show usb0                 # expect 172.16.42.1/16
cat /sys/class/remoteproc/remoteproc0/state   # expect: running
cat /sys/bus/auxiliary/devices/qcom_common.pd-mapper.0/driver  # expect a link
networkctl status usb0                   # networkd side
rfkill list                              # expect nothing soft-blocked
```

## Removing / rollback

All files are additive; nothing patches pmOS files.  To roll back a stage:

```sh
systemctl disable --now usb-gadget-ncm.service zram-swap.service \
        qcom-pd-mapper-check.service qcom-modem-status.service rfkill-unblock.service \
        tqftpserv.service rmtfs.service
rm -f /etc/systemd/system/usb-gadget-ncm.service /etc/systemd/system/zram-swap.service \
      /etc/systemd/system/qcom-*.service /etc/systemd/system/rfkill-unblock.service
rm -rf /etc/systemd/system/rmtfs.service.d /etc/systemd/system/tqftpserv.service.d \
       /etc/systemd/system/getty@tty1.service.d
systemctl daemon-reload
```

## Integration with the other migration deliverables (read before installing)

This tree overlaps deliberately with two other workstreams; install only **one** of each
pair, and keep the account name identical everywhere.

1. **Firmware** — the rootfs-build agent has already extracted the verified tree to
   `artifacts/debian-migration/firmware/lib-firmware/` with
   `artifacts/debian-migration/firmware/SHA256SUMS`.  Spot-checked against this audit's
   manifest: `qcom/sm8150/oneplus7/modem.mdt` =
   `a7051126…38be4d` in both.  **Use that tree** for the image build; keep
   `firmware/sync-firmware.sh` for the on-device/re-verification path.  Never install
   Debian `firmware-atheros`/`firmware-qcom-*` on top.
2. **tty1 getty override** — `units/stage3/getty@tty1.service.d/10-autologin.conf` and
   `tools/debian-migration/rootfs-build/rootfs-config/getty-tty1-override.conf` both
   replace the same vendor unit.  They differ in the autologin **user** (`pmos` here vs
   `debian` there).  Rules:
   * stage 1 (bring-up console, no desktop): use the rootfs-build override — no X starts
     because `~/.profile`'s XFCE autostart is stage 3 and is not installed yet;
   * stage 3: install exactly one file, with the same user the image actually created.
     If the image user is `debian`, edit `--autologin debian` in this drop-in instead of
     adding a second file.
   * do not duplicate the `ExecStart=` lines in two drop-ins — systemd would apply both
     and the last one wins unpredictably.
3. **Host keys** — `rootfs-build/rootfs-config/ssh-hostkeys.service` generates fresh host
   keys on first boot when missing.  With the operator's
   `StrictHostKeyChecking=yes` that means a one-time `known_hosts` update, unless the
   owner copies the reference `ssh_host_*` keys as root during staging (the transparent
   option — see §8.5 of the analysis document).  Decide before the first boot; do not
   copy `ssh_host_mldsa44_ed25519_key` (Debian trixie's OpenSSH 10.0p1 is not expected to
   support that key type).
4. **User account** — reference account is `pmos` (uid 10000).  The stage-1 rootfs
   creates `debian`.  Pick one for the recovery path and use it in: this drop-in,
   `authorized_keys`, `sudo` group membership, and `/home/<user>/.profile`.
5. **Modules and kernel** — this tree assumes the M2 module tree
   (`/lib/modules/7.0.0-sm8150-panel`, 825 `.ko.zst`) is present and `depmod` run, exactly
   as `rootfs-build/rootfs-config/modules-README` describes.  Without it, stage-2 units
   fail with "module not found" and no Debian kernel may be installed as a substitute.

## Static validation of this tree (no container, no systemd needed)

```sh
python3 validate-units.py
#   -> parses every unit/drop-in, resolves every ExecStart/ExecStartPre target to a
#      shipped helper, detects After=/Before= cycles, enforces the "stage 1 never
#      hard-requires stage 2/3" rule, checks the networkd DHCP pool arithmetic
#      (must yield 172.16.42.2 first) and the nftables/sysctl structure.
for f in helpers/*.sh initramfs/*.sh; do bash -n "$f"; done
```

Expected result: `RESULT: OK — structure, ordering graph and stage rules valid`.
This is a *static* check; it does not replace the on-hardware experiments listed in
`docs/debian-migration/qualcomm-services.md` §15 (E1–E10).

## Two hard constraints that shaped this tree

1. **No local input on the device.** The internal touchscreen is not bound by the
   M2 kernel DT; the only inputs are BlueTooth HID (stage 2) or USB HID through
   the dock.  Therefore stage 1's USB NCM SSH is the *only* guaranteed recovery
   path, it must come up before anything that can fail, and no stage 2/3 unit may
   use a hard `Requires=` that could keep it from coming up.
2. **`rmtfs -s` is the modem's starter.** The modem remoteproc has
   `auto_boot = false` (kernel source `qcom_q6v5_pas.c`, MPSS/PAS descriptors);
   rmtfs publishes its QMI service and then writes `start`, so the PD mapper and
   tqftpserv must both be listening before `rmtfs.service` runs.  That is why the
   only hard edges in this tree are `tqftpserv` → `rmtfs` (soft `Wants`/`After`).
