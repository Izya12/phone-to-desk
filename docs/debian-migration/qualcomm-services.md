# Qualcomm userspace / services migration — OnePlus 7 GM1901 → native Debian 13 (systemd)

Status: written 2026-11-22 by the services auditor (subagent `services-auditor`).
Scope: translate the **working** postmarketOS/Nura (OpenRC, musl) service stack of the
proven M2 boot into systemd units for the staged Debian 13 (trixie, glibc) rootfs.
Companion deliverables: `tools/debian-migration/systemd/` (installable units, drop-ins,
helpers, README with exact install commands).

Evidence labels used throughout (project rule, `AGENTS.md`):

| Label | Meaning |
|---|---|
| **OBSERVED** | read directly from the running device over read-only SSH on 2026-11-22 (see §14) |
| **UPSTREAM** | from the M2 kernel source tree in this repo (`build/kernel-src`) or from public upstream source/packaging (cited) |
| **INFERRED** | logical consequence of OBSERVED/UPSTREAM, not directly measured |
| **UNTESTED** | designed but never executed on hardware; the experiment that would settle it is named |
| **FAILED** | an attempt that did not produce the expected result |

Nothing was written to the device. No reboots, no sudo, no package installs, and (per
owner instruction during this task) no containers or emulated builds were run.

---

## 0. TL;DR for the lead

* **Total services that matter:** 36 inventoried OpenRC service entries (sysinit 8, boot 11,
  default 18, overlapping) map onto **20 fully native Debian units**, 4 native units that
  only need shipped config/snippets, 3 service areas replaced by shipped units/config,
  and 8 deliberately not ported. This tree ships **5 custom units + 3 drop-ins**. Stage-1
  installable pieces: **2 services (one optional), 2 modules-load.d files, 2 network
  configs, 1 sysctl file** (§2, §5).
* **The stack is a chain, not a set of independent daemons** (§3): kernel modules →
  `qcom_pd_mapper` (in-kernel QRTR *servreg* server) → `tqftpserv` (QRTR-TFTP
  firmware server) → `rmtfs -s -P -r` (**`rmtfs` is what starts the modem
  remoteproc**) → MPSS firmware → `ath10k`/`hci0` bring-up. Every ordering claim in
  §4 has an OBSERVED or UPSTREAM citation.
* **HIGH-risk items:** (1) USB NCM recovery link, (2) `rmtfs` invocation and timing,
  (3) `qcom_pd_mapper` load timing, (4) `tqftpserv` ordering, (5) SSH host-key/user
  continuity, (6) WCN3990 Wi-Fi firmware transparency. See §11.
* **Battery/charging reality (the facts file's open question, now ANSWERED):**
  there is **no `/sys/class/power_supply/battery/`** on this kernel. The real nodes are
  **`/sys/class/power_supply/qcom-battery`** (fuel gauge: `capacity`, `status`,
  `voltage_now`, `current_now`, `temp`, `present`, `constant_charge_*`) and
  **`/sys/class/power_supply/pm8150b-charger`** (SMB2 charger: `status`,
  `voltage_now`, `current_now`, `online`, `usb_type`, `health`), plus a third
  Type-C source PS. **No `charge_control_limit` / `charge_control_*_threshold`
  exists anywhere in `/sys/class/power_supply/`** → the owner's "≥60 % battery"
  gate can only be *read and enforced procedurally*; the kernel cannot cap charging.
  See §9.
* **Genuinely cannot be ported 1:1:** `unudhcpd.usb0` (replaced by
  systemd-networkd DHCP server), `routewrangler` (not needed — its observed effect is
  reproduced by routing config), `sleep-inhibitor` (Nura helper → logind), `haveged`
  (not needed), `logbookd` (journald), `elogind` (systemd-logind), OpenRC per-user
  services, `qrtr-ns` (in-kernel now). See §10.
* **No local input device exists on this unit.** The internal touchscreen is not bound
  by the M2 kernel DT; the only inputs are BlueTooth HID (stage 2) or USB HID via the
  dock. Therefore USB NCM SSH is **stage 1 and must precede anything that can fail**
  (§2, §8).

---

## 1. Method, and what the evidence can and cannot show

### 1.1 Device state at capture

OBSERVED 2026-11-22, latest captures 12:36–12:52 UTC; boot at 11:01:13 UTC
(`uptime` 6666 s at the last capture), i.e. one single boot for all facts:

| Item | Value |
|---|---|
| Board / kernel | `gm1901`, `7.0.0-sm8150-panel #5 SMP PREEMPT Sun Nov 22 06:56:08 UTC 2026 aarch64` (M2 kernel) |
| Userland | Nura edge / Alpine-like, OpenRC (BusyBox init), 629 apk packages |
| init | `/sbin/init -> /bin/busybox`; `/etc/inittab` drives `openrc sysinit/boot/default` |
| Loaded modules | 61 (`/proc/modules`), 825-module tree at `/lib/modules/7.0.0-sm8150-panel` |
| Remoteproc | exactly **one**: `remoteproc0` = **modem**, `qcom/sm8150/oneplus7/modem.mdt`, state `running` |
| Cgroup | cgroup2 unified already mounted, controllers `cpuset cpu io memory hugetlb pids` |
| Network | `wlan0` 10.187.1.109/24 (default route metric 600), `usb0` 172.16.42.1/16 |

### 1.2 Evidence channels used

* Full read-only inventory scripts (saved under `artifacts/debian-migration/services/`,
  listed in §14), executed over the canonical SSH invocation from the facts file §9.
* `/proc/<pid>/stat` field 22 (boot-relative start ticks, `CLK_TCK=100`) for the **exact
  service start order** — this is immune to the clock being stepped by chrony
  (the `rc-status` human timestamps on this boot read `01:34:xx`, which is clearly
  pre-chrony clock, so they were not used).
* OpenRC init scripts and `/etc/conf.d` dumps (`artifacts/.../openrc-scripts-20261122.txt`).
* M2 kernel source in this repo: `build/kernel-src` (drivers, DT, net/qrtr, Kconfig).
* Debian packaging/units for trixie via `packages.debian.org` / `sources.debian.org`
  (cited inline; fetched 2026-11-22).

### 1.3 Evidence limitations (important — do not over-claim)

| Limitation | Consequence |
|---|---|
| `/var/log/dmesg` is `-rw-r----- root:root`; the auditor is `pmos` (uid 10000, no sudo). The live `dmesg` ring had **wrapped** (2144 lines, earliest at t=4177 s). | **Boot-time kernel messages are unavailable.** Early-boot ordering is established from the OpenRC runlevel inventory + boot-relative process start times, not from dmesg. Kernel-level claims are established from the kernel **source**, labelled UPSTREAM. |
| `/etc/NetworkManager/system-connections/*.nmconnection` are `0600 root` (two Wi-Fi profiles). | Wi-Fi credentials cannot be read; they must be recreated on Debian or copied as root during staging. |
| `nft list ruleset` needs root. | Firewall analysis uses the on-disk `/etc/nftables.nft` + `/etc/nftables.d/*.nft` (all world-readable). |
| `packages.debian.org` began answering scripted requests with a JavaScript proof-of-work challenge after several pages. | Debian package facts below were obtained before that and are cited; no attempt was made to bypass the challenge. Re-verify package contents inside the staged rootfs (`apt-file`, `dpkg -L`) before relying on them. |
| `sshd -V`, `/etc/pam.d/sshd`, `/etc/user.d` are root-only or absent as `pmos`. | SSH behaviour is taken from the running listener (`/proc`), the world-readable `sshd_config`, and the host-key `.pub` files. |

---

## 2. Staged acceptance model (owner decision, applied here)

The Debian migration is **staged**. Units in this deliverable are tagged and installed
per stage; stage 2/3 failures must never block stage 1.

| Stage | Contract | Units / config (from `tools/debian-migration/systemd/`) | Fatal on failure? |
|---|---|---|---|
| **1 — first boot** | systemd reaches `multi-user.target`; **USB NCM SSH works**; matched modules load; basic networking + logging | `units/stage1/usb-gadget-ncm.service` **(mandatory)**, `initramfs/usb-gadget-early.sh` (preferred earlier layer), `modules-load.d/10-qcom-pd-mapper.conf`, `modules-load.d/10-qcom-core.conf`, `networkd/10-usb0.network`, `NetworkManager/conf.d/10-unmanaged-usb0.conf`, native `ssh`/`NetworkManager`/`systemd-networkd`/`systemd-journald`/`systemd-udevd`; optional `zram-swap.service` + `sysctl.d/90-zram.conf`; optional native `chrony` | No unit is allowed to block boot. A gadget failure costs the recovery path (see §8.6) but does not abort boot. |
| **2 — hardware integration** | MPSS/QRTR stack, Wi-Fi, BlueTooth, thermal/power visibility, optional firewall | `qcom-pd-mapper-check.service`, `rmtfs.service.d/10-qcom-ordering.conf`, `tqftpserv.service.d/10-qcom-ordering.conf`, `rfkill-unblock.service`, `qcom-modem-status.service` (optional diagnostics), `nftables/nftables.d/*` (optional), `firmware/sync-firmware.sh`; native `bluez`, `wpa_supplicant`, `NetworkManager` | All are `Wants`/`WantedBy=multi-user.target` only — a failure degrades function and logs, it cannot keep the box from booting or from being reached over USB. |
| **3 — desktop** | XFCE on tty1 via the proven getty→startx chain | `getty@tty1.service.d/10-autologin.conf`, `xfce-autostart/{dot-profile,dot-xinitrc,dot-xfce-session}`; native `polkitd`, `dbus`, `upower`, `xfce4-power-manager` | `~/.profile` contains an escape hatch: a failed X start drops to a shell and creates `~/.xfce-autostart-disabled` (no getty respawn loop). |

**Hard rule encoded in the units:** the only ordering dependencies are *soft*
(`Wants=` + `After=`), never `Requires=`, except where the dependency is a native unit
that is always present. There is no `Requires=` on a stage-2 unit anywhere.

**Why this rule exists:** with no bound local input, the device is reachable only
through USB NCM SSH (stage 1), BlueTooth HID (stage 2), or the dock's USB HID. A
stage-2/3 unit that failed a `Requires=` chain could remove the only way back in.

---

## 3. The observed live stack (what actually matters)

### 3.1 OpenRC services on the reference boot

OBSERVED (`rc-status -a`, `/etc/runlevels/*`):

```
sysinit : devfs udev dmesg udev-trigger systemd-sysusers udev-settle
          systemd-tmpfiles-setup-dev-early systemd-tmpfiles-setup-dev
boot    : osclock modules swclock-offset-boot sysctl tmpfs bootmisc
          systemd-tmpfiles-setup hostname tqftpserv logbookd(CRASHED) unudhcpd.usb0
default : cgroups swapfile postmarketos-zram-swap rfkill dbus haveged
          wpa_supplicant udev-postmount bluetooth rmtfs nftables networkmanager
          routewrangler chronyd sleep-inhibitor sshd local
```

`logbookd` is **crashed** on the reference boot, yet the desktop and SSH work — it is
not on any critical path and is replaced by journald.

### 3.2 Exact start order (OBSERVED, boot-relative seconds)

Computed from `/proc/<pid>/stat` field 22 with `CLK_TCK=100`; independent of the
clock step that confused `rc-status` timestamps.

| t (s) | Process (argv truncated) | OpenRC service | Stage |
|---:|---|---|---|
| 5.62 | `[jbd2/loop0p2-8]` — Debian-relevant: root ext4 mounted | (initramfs hand-off) | — |
| 6.16 | `/sbin/udevd` | `udev` | 1 |
| **9.82** | `/usr/bin/tqftpserv` (under `supervise-daemon`, respawn-delay 2) | `tqftpserv` (boot) | **2** |
| **9.86** | `/usr/bin/unudhcpd -i usb0 -s 172.16.41.1 -c 172.16.42.2` | `unudhcpd.usb0` (boot) | **1** |
| 10.22 | `/usr/bin/dbus-daemon --system --nofork --nopidfile --syslog-only` | `dbus` | 1 (native) |
| 10.34 | `/usr/lib/bluetooth/bluetoothd` | `bluetooth` | 2 |
| **10.46** | `/usr/bin/rmtfs -s -P -r` | `rmtfs` | **2** |
| 10.92 | `/usr/sbin/haveged --Foreground` | `haveged` | — (not ported) |
| 11.00 | `/sbin/wpa_supplicant -u -Dnl80211,wext` | `wpa_supplicant` | 2 |
| 11.07 | `/usr/sbin/NetworkManager -n` | `networkmanager` | 1/2 |
| 11.15 | `/usr/sbin/chronyd -f /etc/chrony/chrony.conf -F 1` | `chronyd` | 1 (native) |
| 11.30 | `/usr/bin/routewrangler` | `routewrangler` | — (not ported) |
| 11.37 | `/usr/bin/python3 /usr/bin/sleep-inhibitor` | `sleep-inhibitor` | — (not ported) |
| 11.53 | `sshd.pam [listener]` | `sshd` | **1 (native)** |
| 11.75 | `/sbin/getty 38400 tty2` … `tty6` | inittab | — |
| 59.02 | `elogind-daemon` (D-Bus activated, not in a runlevel) | — | replaced by logind |
| 866.34 | `login -- pmos` → `-ash` → `startx -- :0 -nolisten tcp vt1` → `xinit` → `Xorg` → `xterm -e ~/.xfce-session` → `dbus-run-session -- xfce4-session` | inittab tty1 + `~/.profile` | **3** |

Two consequences that matter:

1. **The whole Qualcomm userspace group starts within ~1.7 s of each other**
   (9.82 → 11.53 s). OpenRC's dependency resolver, not luck, produces this; systemd
   must reproduce the same *edges*, not the same timings (§4).
2. **The XFCE session was started 866 s after boot**, at 11:15:39 — exactly one second
   after `/etc/inittab` was modified (mtime 11:15:38) and SIGHUP'd. The autologin line
   was therefore added **mid-boot** and has **never been exercised from a clean boot**
   on the reference image. Marked OBSERVED (mechanism) / UNTESTED (clean-boot
   reliability). §7 keeps every escape hatch the owner built for this reason.

### 3.3 What each service actually is (OBSERVED `/etc/init.d` + `/etc/conf.d` + `/proc`)

* **`rmtfs`** — `/usr/bin/rmtfs -s -P -r`, supervised with `respawn_delay=1`.
  Init script builds args from `conf.d/rmtfs`: `-s` always, `-P` unless
  `rmtfs_files_path` is set, `-r` when `rmtfs_avoid_writing="true"` (it is).
  Declared deps: `before networkmanager ofono modemmanager`, `after udev-settle`,
  `use qrtr-ns` (**`qrtr-ns` does not exist on this system** — dangling soft dep).
* **`tqftpserv`** — `/usr/bin/tqftpserv`, supervised; deps: `before rmtfs`,
  `use qrtr-ns`.
* **`bluetooth`** — `/usr/lib/bluetooth/bluetoothd`, pidfile `/run/bluetoothd.pid`;
  deps: `after coldplug udev-postmount`, `need dbus localmount hostname`. A local
  workaround `/etc/local.d/bluetooth-autostart.start` exists because *"the bluetooth
  service did not start at boot on this image (runlevel entry present, OpenRC start not
  observed)"* — an OpenRC-specific race, see §11.
* **`networkmanager`** — `/usr/sbin/NetworkManager -n`, `need dbus`, `provide net`.
* **`unudhcpd.usb0`** — `/usr/bin/unudhcpd -i usb0 -s 172.16.41.1 -c 172.16.42.2`
  (see §8.2 for the 172.16.41.1 typo).
* **`postmarketos-zram-swap`** — calls `/usr/sbin/zramstart`; `need localmount`,
  `after bootmisc modules`, `provide swap`. Observed result: `zram0` 11 556 860 kB,
  prio 300, algo `[zstd]`, and sysctls `vm.swappiness=180`, `vm.page-cluster=0`,
  `vm.min_free_kbytes=100000`.
* **`modules`** — loads `/lib/modules-load.d/*.conf`, then `/etc/modules`, then
  `/etc/modules-load.d/*.conf`. OBSERVED `/etc/modules`: `af_packet ipv6 uhid
  qcom_pd_mapper`; OBSERVED `/usr/lib/modules-load.d/bluez.conf`: `uinput uhid`.
  `/etc/modules-load.d/` is **empty** on pmOS (the facts file's wording implied
  otherwise; the effective loader was `/etc/modules`).
* **`udev`/`udev-trigger`/`udev-settle`/`udev-postmount`** — stock Alpine eudev
  scripts. `udev-settle` runs `udevadm settle`; `rmtfs` waits for it.
* **`rfkill`** — restores `/var/lib/rfkill` state at start, saves at stop
  (`RESTORE_ON_START=yes`, `SAVE_ON_STOP=yes`). Observed live state: all unblocked.
* **`chronyd`** — `/usr/sbin/chronyd -f /etc/chrony/chrony.conf -F 1`; `need net`,
  `after firewall`, `provide ntp-client`; config has `makestep 1 -1` (step the clock
  as soon as it is >1 s wrong) and `rtcsync`.
* **`nftables`** — loads `/etc/nftables.nft` (default-drop input, includes
  `/etc/nftables.d/*.nft` and `/var/lib/nftables/*.nft`); `need localmount`,
  `after sysctl`, `before net`, `provide firewall`.
* **`routewrangler`** — `/usr/bin/routewrangler` (Nura package 0.3.1), `need dbus
  networkmanager`. Observed routing table: default only via `wlan0 metric 600`, `usb0`
  has only `172.16.0.0/16 … scope link`.
* **`sleep-inhibitor`** — `/usr/bin/python3 /usr/bin/sleep-inhibitor` (Nura package
  1.25-r2), `after bootmisc`.
* **`haveged`**, **`sshd`**, **`dbus`**, **`local`**, **`cgroups`**, **`swapfile`** —
  standard Alpine/pmOS scripts; `cgroups` is obsolete on systemd.
* **`osclock` / `swclock-offset-boot`** — clock stubs; the latter sets the clock from
  an offset file *before fsck* to avoid filesystem-check time inconsistency.

### 3.4 Modules, QRTR and remoteproc (OBSERVED + UPSTREAM)

```
/proc/modules (relevant, 61 total):
  qcom_pd_mapper  qcom_q6v5_pas  qcom_q6v5  qcom_sysmon  qcom_pil_info
  qcom_common  qcom_glink_smem  qrtr  qrtr_smd  rpmsg_ctrl
  ath10k_snoc  ath10k_core  ath  mac80211  cfg80211
  hci_uart  btqca  btbcm  bluetooth  rfkill  zram  zsmalloc  qcom_wdt
```

* **Kernel config** (OBSERVED live `/proc/config.gz`): `CONFIG_QCOM_PD_MAPPER=m`,
  `CONFIG_QCOM_RMTFS_MEM=y`, `CONFIG_QCOM_Q6V5_PAS=m`, `CONFIG_QCOM_Q6V5_MSS=m`,
  `CONFIG_QRTR=m`, `CONFIG_QRTR_SMD=m`, `CONFIG_FW_LOADER_COMPRESS_ZSTD=y`,
  `CONFIG_USB_CONFIGFS_NCM=y`, `CONFIG_USB_DWC3_QCOM=y`, `CONFIG_ZRAM=m`,
  `CONFIG_ZRAM_DEF_COMP_ZSTD=y`, `CONFIG_TYPEC_MUX_FSA4480=y`,
  `CONFIG_BATTERY_QCOM_FG=y`, `CONFIG_CHARGER_QCOM_SMB2=y`,
  `CONFIG_BT_HCIUART_SERDEV=y`, `CONFIG_BT_QCA=m`, `CONFIG_ATH10K_SNOC=m`.
* **`qcom_pd_mapper`** (UPSTREAM `modinfo`): *"Qualcomm Protection Domain Mapper"*,
  `intree: Y`, alias `auxiliary:qcom_common.pd-mapper`, file
  `drivers/soc/qcom/qcom_pd_mapper.ko`. It implements the QRTR/QMI **servreg**
  service (`TMS_SERVREG_SERVICE "tms/servreg"`).
* **Remoteproc**: `ls /sys/class/remoteproc` shows **only `remoteproc0`**:
  `name=modem`, `firmware=qcom/sm8150/oneplus7/modem.mdt`, `state=running`,
  `recovery=enabled`, `device/modalias=of:NremoteprocT(null)Cqcom,sm8150-mpss-pas`,
  driver `qcom_q6v5_pas`. The other three DT remoteproc nodes are **`status =
  disabled`**: `remoteproc@17300000` (`qcom,sm8150-adsp-pas`), `remoteproc@2400000`
  (`qcom,sm8150-slpi-pas`), `remoteproc@8300000` (`qcom,sm8150-cdsp-pas`). The facts
  file's "remoteproc0 is the ADSP instance" is **corrected**: it is the **modem/MPSS**.
* **PD mapper is live-bound** (OBSERVED): `/sys/bus/auxiliary/devices/qcom_common.pd-mapper.0`
  → `driver=/sys/bus/auxiliary/drivers/qcom_pd_mapper.qcom-pdm-mapper`, parented under
  `.../4080000.remoteproc/remoteproc/remoteproc0`.
* **QRTR has no userspace component** (OBSERVED): no `/usr/bin/qrtr-ns`, no
  `/usr/sbin/pd-mapper`, no `/dev/qrtr*`, no `/sys/bus/qrtr`, no `/run/qrtr*`.
  `/proc/net/protocols` lists `QIPCRTR … qrtr`, and `net/qrtr/ns.c` exists in the
  kernel tree → the QRTR **name service is in-kernel**. The OpenRC `use qrtr-ns`
  dependencies are dead code on this kernel; there is nothing to port.
* **`qcom_rmtfs_mem`** (OBSERVED): driver bound to `f2901000.memory`, exposes
  `/sys/bus/platform/drivers/qcom_rmtfs_mem/f2901000.memory/rmtfs/qcom_rmtfs_mem1`
  and the char device **`/dev/qcom_rmtfs_mem1` (crw------- root root 240,1)**.
  `sm8150.dtsi` declares `rmtfs_mem: memory@89b00000 { compatible="qcom,rmtfs-mem";
  qcom,client-id=<1>; }` → the `1` in the device name is expected (UPSTREAM).

---

## 4. Ordering analysis — the evidence for every edge

### 4.1 The chain (this is the whole migration)

```
 M2 kernel (built-in)                      userspace (this document)
 ────────────────────                      ────────────────────────
 usb_dwc3_qcom (USB_DWC3_QCOM=y)  ──► UDC a600000.usb exists at boot
                                   ──► [S1] usb-gadget-ncm (configfs)  ──► usb0
                                   ──► [S1] networkd DHCPServer 172.16.42.1/16
                                   ──► [S1] sshd  ◄──── recovery console (only input!)

 qrtr + qrtr_smd (m)               ──► AF_QIPCRTR (in-kernel name service)
 qcom_common + qcom_q6v5_pas (m)   ──► remoteproc0 registers MPSS, auto_boot=false
                                   ──► [S2] qcom_pd_mapper loaded (modules-load.d + guard)
                                   ──► [S2] tqftpserv listening  (QRTR-TFTP)
                                   ──► [S2] rmtfs -s publishes QMI, writes "start"
                                             │
                                             ▼  (kernel, rproc prepare callback)
                                   qcom_common.pd-mapper.0 aux device
                                   qcom_pd_mapper binds → "tms/servreg" published
                                             │
                                             ▼  MPSS firmware executes
                                   PD-map queries  → qcom_pd_mapper
                                   firmware fetches→ tqftpserv (/lib/firmware)
                                   EFS reads       → rmtfs -P -r (/dev/disk/by-partlabel)

 ath10k_snoc (m, udev modalias)    ──► WCN3990 firmware from /lib/firmware
                                   ──► wlan0 → wpa_supplicant/NetworkManager
 hci_uart+btqca (m, udev modalias) ──► hci0 → bluetoothd (QCA firmware upload is kernel-side)

 DRM/DSI/DP, Type-C, FSA4480, fuel gauge, charger, thermal: kernel built-in/driver-side.
 Nothing to order in userspace.
```

### 4.2 Each edge, with its evidence

**E1. `qcom_pd_mapper` must be loaded before the modem rproc is started (stage 2).**

* **UPSTREAM** `drivers/remoteproc/qcom_common.c` — the `pd-mapper` auxiliary device is
  created in `pdm_notify_prepare()`, which is a **remoteproc subdev *prepare*
  callback**, i.e. it runs only when the rproc is started, immediately before the
  firmware is executed:
  `adev->name = "pd-mapper"; adev->id = rproc->index; auxiliary_device_add(adev);`
  and the comment on the registration helper says *"Protection Device mapper service is
  started when the DSP is started too"*.
* **Consequence:** the kernel creates the device, but the **driver** must already be
  present for the servreg service to exist at that instant. Loading the module later
  cannot retroactively answer the firmware's first PD-map request.
* **OBSERVED** the binding exists on the live system
  (`qcom_common.pd-mapper.0` → `qcom_pd_mapper.qcom-pdm-mapper`, parent `remoteproc0`).
* **OBSERVED** pmOS loads it from `/etc/modules` in the `boot` runlevel, and `rmtfs`
  runs in the `default` runlevel — i.e. **~0.6 s earlier** in this boot (modules before
  9.82 s, rmtfs at 10.46 s).
* **systemd mapping:** `modules-load.d/10-qcom-pd-mapper.conf` (sysinit.target) is
  >1 target before `multi-user.target`; plus `qcom-pd-mapper-check.service` as guard and
  ordering anchor.

**E2. `tqftpserv` must be listening before the modem firmware runs (stage 2).**

* **UPSTREAM** `tqftpserv` README: *"serve files from the Linux file system to other
  processors … requests to `/readonly/firmware/image/` are translated to
  `/lib/firmware/`"*, with example requests **grabbed from the tqftpserv log during
  modem bootup**. The binary (OBSERVED strings) confirms
  `/readonly/firmware/image/`, `/readonly/firmware/modem_pr`, `/readwrite/`,
  `/lib/firmware/`, and `/sys/module/firmware_class/parameters/path`.
* **OBSERVED** pmOS's `tqftpserv` init script declares `before rmtfs` and it really does
  start first (9.82 s vs 10.46 s).
* **systemd mapping:** `tqftpserv.service.d/10-qcom-ordering.conf` with
  `Before=rmtfs.service`; `rmtfs.service.d` with `Wants=`/`After=tqftpserv.service`.
* **Residual uncertainty (UNTESTED):** systemd `After=` orders *exec*, not
  *readiness*. tqftpserv publishes its QRTR service within milliseconds of exec, and the
  modem only asks for firmware after `rmtfs` writes `start` and the firmware executes
  (~1 s later), so the margin is large — but there is no readiness protocol
  (tqftpserv does not implement `sd_notify`). The experiment that settles it is E4 in
  §13.2.

**E3. `rmtfs` must publish its QMI service before it starts the modem — and it is the
only thing that starts the modem.**

* **UPSTREAM** `qcom_q6v5_pas.c` device descriptors: every `modem.mdt` entry has
  **`auto_boot = false`** (verified at 7 sites in the file). The kernel registers
  `remoteproc0` but does **not** start it.
* **UPSTREAM** `rmtfs` `rmtfs.c:main()`/`run_rmtfs()`: `-s` calls `rproc_init()`;
  after `qrtr_open()` + `qrtr_publish(RMTFS_QMI_SERVICE=14)` it calls `rproc_start()`,
  which writes `"start"` to the rproc `state` attribute from a detached thread; on
  `SIGINT/SIGTERM` it writes `"stop"`. `rproc.c:rproc_init_by_modalias()` matches a
  remoteproc whose `device/modalias` contains **`-mpss-pas`** or `-mss-pil`; the
  observed modalias is `of:NremoteprocT(null)Cqcom,sm8150-mpss-pas` → match.
* **OBSERVED** `/sys/class/remoteproc/remoteproc0/state = running` while
  `/usr/bin/rmtfs -s -P -r` is running, with the module's `auto_boot=false`.
* **systemd mapping:** `rmtfs.service` (Debian package) with the ordering drop-in.
  There must be **no separate "start modem" unit** — adding one would race with rmtfs.

**E4. Udev must have created the by-partlabel nodes before rmtfs serves EFS (stage 2).**

* **OBSERVED** `rmtfs` opens `/dev/disk/by-partlabel/<name>` for each EFS request
  (binary strings: `[storage] failed to open '%s' (requested '%s')`,
  `/dev/disk/by-partlabel`, `[RMTFS storage] request for unknown partition '%s',
  rejecting`).
* **OBSERVED** the links exist: `modemst1→sdf2`, `modemst2→sdf3`, `fsg→sdf4`,
  `fsc→sdf5`, `mdm1m9kefs1..3→sdf6..8` (plus 100+ other Android partitions).
* **OBSERVED** pmOS declared `after udev-settle` for rmtfs. On systemd,
  `systemd-udev-settle` is deprecated; the deliverable instead runs
  `qcom-rmtfs-preflight.sh` as `ExecStartPre`, which waits (bounded 10 s) for
  `/dev/qcom_rmtfs_mem*` and the four EFS links and **never fails the unit**.

**E5. `udev` before everything device-dependent (stage 1/2).**

* **OBSERVED** `udevd` starts at 6.16 s, before every other service.
* **UPSTREAM** systemd guarantees `systemd-udevd`/`systemd-udev-trigger` in
  `sysinit.target`; all our stage-2 units are `multi-user.target` and ordered after it.

**E6. USB gadget before anything that can fail (stage 1).**

* **OBSERVED** the reference gadget was created by the **initramfs** (pmOS
  `init_functions.sh:setup_usb_network_configfs()` writes `g1/UDC`), and the configfs
  state **survives switch_root** — the running system still shows
  `UDC = a600000.usb`, `state = configured`, `function = g1`.
* **OBSERVED** the initramfs also assigns the address (`ifconfig usb0 $HOST_IP`,
  `HOST_IP=172.16.42.1`) and starts `unudhcpd` before switch_root.
* **systemd mapping:** `usb-gadget-ncm.service` is `Before=network-pre.target` and
  `Before=sysinit.target` (the same early-oneshot pattern as
  `systemd-tmpfiles-setup.service`), so the interface exists before networkd, NM, sshd.
  The **preferred** mechanism is the initramfs hook (`initramfs/usb-gadget-early.sh`),
  which also removes the dependency on userspace ever starting.

**E7. `rfkill` before Wi-Fi/BlueTooth (stage 2).**

* **OBSERVED** pmOS's `rfkill` service is in the `default` runlevel before
  `wpa_supplicant`/`bluetooth`; live state all unblocked. `phy0`/`hci0` appear
  asynchronously (firmware upload), so a fixed ordering edge alone is insufficient —
  the helper waits for `/sys/class/rfkill/*` (bounded) and then unblocks.

**E8. `nftables` before `net` if adopted (stage 2, optional).**

* **OBSERVED** pmOS: `nftables` has `before net`, `provide firewall`; the ruleset is
  default-drop input with explicit accepts for DHCP on `usb*` (`10_dhcp.nft`), all
  traffic from `usb*` (`51_usb_inet.nft`) and TCP/22 (`50_sshd.nft`).
* **UPSTREAM (Debian)** `nftables.service` already establishes `Before=network-pre.target`
  and NetworkManager/networkd are `After=network-pre.target`, so **no custom unit is
  needed** — but the three snippets **must** be transplanted or DHCP/SSH over usb0
  will be dropped.
* Re-verify inside the staged rootfs: `systemctl cat nftables | grep -E
  'Before|After|Wants'`.

**E9. Nothing to order for display, Type-C and power/thermal (all kernel-side).**

* **UPSTREAM/OBSERVED** `CONFIG_DRM_MSM=y`, `DRM_MSM_DSI=y`, `DRM_MSM_DP=y`,
  `DRM_FBDEV_EMULATION=y` → framebuffer console and KMS exist before init; the observed
  DRM driver is `msm_dpu`, `card0-DSI-1 connected`, `card0-DP-1 disconnected`.
  `CONFIG_TYPEC_QCOM_PMIC=y`, `CONFIG_TYPEC_MUX_FSA4480=y` (i2c `0-0042` = `fsa4480`),
  TCPM built-in, `typec_displayport` module autoloaded by udev; `CONFIG_BATTERY_QCOM_FG=y`,
  `CONFIG_CHARGER_QCOM_SMB2=y`, thermal zones in kernel. A `display-report` helper is
  shipped for manual triage only — **no ordering unit is required**.

### 4.3 Where things sit relative to systemd's default targets

| Must happen | Target / ordering | Unit |
|---|---|---|
| modules loaded (`qcom_pd_mapper`) | `sysinit.target` (`systemd-modules-load.service`) | `modules-load.d/10-qcom-pd-mapper.conf` |
| USB gadget exists, before any network daemon | `local-fs.target` → **usb-gadget-ncm** → `sysinit.target`, `Before=network-pre.target` | `usb-gadget-ncm.service` |
| usb0 addressed + DHCP server | after `network-pre.target`, via `systemd-networkd.service` | `networkd/10-usb0.network` |
| SSH reachable over usb0 | `network.target` → `ssh.service` (Debian native, `After=network.target`) | native |
| firewall (optional) loaded | `Before=network-pre.target` (Debian native) | native `nftables.service` + snippets |
| PD-mapper guard | after `systemd-modules-load`, before `rmtfs` | `qcom-pd-mapper-check.service` |
| tqftpserv listening | before `rmtfs` | drop-in |
| rmtfs starts modem | `multi-user.target`, after tqftpserv + pd-mapper guard + `systemd-udevd` | drop-in |
| Wi-Fi/BT | after `multi-user.target` services, udev modalias + rfkill | native + `rfkill-unblock.service` |
| desktop | `getty@tty1` → `.profile` → startx (stage 3) | drop-in + dotfiles |

**What must NOT wait for `network.target`:** the USB gadget and the usb0 address/DHCP
server. `network.target` is a passive anchor reached after network daemons start; if the
gadget were ordered after it, a networkd/NM failure would take the recovery link with it.

---

### 4.4 `rmtfs` storage model — does it need persistent storage inside the loop image?

**Short answer: NO. Nothing rmtfs needs lives in (or is written to) the Debian ext4
loop image.**

* **UPSTREAM** `rmtfs.c:main()` → `storage_init(storage_root, read_only, use_partitions)`.
  With `-P` (use raw partitions) and no `-o`, the storage root defaults to
  `/dev/disk/by-partlabel` (string present in the shipped binary and in upstream
  `storage.c`); each EFS request is translated to a partition name and opened there.
  With `-r` all opens are read-only.
* **OBSERVED** the reference unit runs exactly `-s -P -r`, and **`/var/lib/rmtfs` does
  not exist** on the reference image — confirming that directory-mode storage is unused.
* **OBSERVED** the partitions it serves are **raw Android block devices**:
  `modemst1→/dev/sdf2`, `modemst2→/dev/sdf3`, `fsg→/dev/sdf4`, `fsc→/dev/sdf5`,
  `mdm1m9kefs1..3→/dev/sdf6..8` (plus ~100 other `by-partlabel` links).
* **OBSERVED** the shared-memory side is a kernel char device
  `/dev/qcom_rmtfs_mem1` (devtmpfs, `0600 root`), backed by a reserved-memory region —
  also not a file.

Consequences for the loop-image design:

1. **No directory or file for rmtfs may be created in the Debian image.** If a future
   edit removes `-P`, rmtfs would fall back to directory mode and start creating/renaming
   EFS image files under `/var/lib/rmtfs` **inside the Debian image** — that is *not* the
   reference configuration and must be rejected. Keep the packaged
   `ExecStart=/usr/bin/rmtfs -r -P -s` and assert it after staging
   (`systemctl cat rmtfs`).
2. **`-r` is a hardware-safety flag, not a convenience flag.** Without it, rmtfs writes
   the modem's EFS views into the shared Android NV partitions (`modemst1/2`, `fsg`,
   `fsc`). Those partitions are shared with the protected Android slot B and are not
   ours to modify; a bad write can break the modem calibration and cannot be undone from
   this project. Treat `-r` as mandatory.
3. **The only Qualcomm-related writable state inside the image is
   `/var/lib/tqftpserv`** (OBSERVED: directory exists on the reference image, root 0700),
   used by tqftpserv for `/readwrite/` TFTP requests from the DSP. It must therefore sit
   on the **writable ext4** layer of the Debian image (not on a read-only squashfs or in
   the initramfs), and it must be excluded from any "read-only rootfs" experiment.
   `/var/lib/rmtfs` must **not** be pre-created (rmtfs would keep using `-P` anyway, and
   an empty directory invites a mistaken directory-mode run).
4. **Corruption analysis for the image itself:** because rmtfs writes nothing, it cannot
   corrupt the ext4 loop image. Any other writes (journal, /var/log, tqftpserv scratch)
   go through the ext4 filesystem and the loop block device, so the *image file* is never
   written out-of-band; a power loss is a normal ext4 journal-recovery case, and the
   image remains a self-contained file on the pmOS root ext4. This also means the
   recovery rule "reboot → pmOS returns untouched" stays valid: the Debian image file is
   the only artifact that can be damaged, and it can be re-staged.

---

## 5. OpenRC → systemd mapping, service by service

Legend: **N** = native Debian unit (nothing shipped), **D** = shipped drop-in,
**U** = shipped full unit, **X** = intentionally not ported.

| # | OpenRC service (runlevel) | Debian systemd equivalent | Kind | Stage | Notes |
|---:|---|---|---|---|---|
| 1 | `devfs` (sysinit) | `systemd-udevd` + devtmpfs (already in M2 kernel) | N | 1 | `/dev` is devtmpfs at boot |
| 2 | `udev` (sysinit) | `systemd-udevd.service` | N | 1 | Debian ships udev via `systemd` package |
| 3 | `dmesg` (sysinit) | `systemd-journald` + kernel log level | N | 1 | no console spam needed |
| 4 | `udev-trigger` (sysinit) | `systemd-udev-trigger.service` | N | 1 | coldplug, incl. QCA/ath10k modalias autoload |
| 5 | `systemd-sysusers` (sysinit) | `systemd-sysusers.service` | N | 1 | |
| 6 | `udev-settle` (sysinit) | — (deliberately not re-created) | X | — | deprecated; `qcom-rmtfs-preflight.sh` waits for the 4+1 devices that matter |
| 7 | `systemd-tmpfiles-setup-dev-early/-dev` (sysinit) | `systemd-tmpfiles-setup-dev*.service` | N | 1 | |
| 8 | `osclock` (boot) | `systemd-timesyncd`/`chrony` + kernel RTC (`rtc_pm8xxx`) | N | 1 | stub service in OpenRC |
| 9 | `modules` (boot) | `systemd-modules-load.service` + `modules-load.d/*.conf` | N+conf | 1/2 | `10-qcom-pd-mapper.conf`, `10-qcom-core.conf` |
| 10 | `swclock-offset-boot` (boot) | `fake-hwclock` package (optional) + chrony `makestep 1 -1` | N | 1 | see §6.9 |
| 11 | `sysctl` (boot) | `systemd-sysctl.service` | N | 1 | + `90-zram.conf` |
| 12 | `tmpfs` (boot) | `/tmp` in the Debian image (`/etc/fstab`) or `tmp.mount` | N | 1 | pmOS mounted tmpfs on `/tmp`; decide in the rootfs plan |
| 13 | `bootmisc` (boot) | `systemd-tmpfiles-clean` etc. | X | — | OpenRC housekeeping, no equivalent needed |
| 14 | `systemd-tmpfiles-setup` (boot) | `systemd-tmpfiles-setup.service` | N | 1 | |
| 15 | `hostname` (boot) | `systemd-hostnamed` / `/etc/hostname` | N | 1 | reference hostname `gm1901` |
| 16 | **`tqftpserv` (boot)** | Debian package `tqftpserv` (trixie 1.1-4, ships unit) + ordering | N+D | **2** | `Before=rmtfs.service` |
| 17 | `logbookd` (boot, **CRASHED**) | `systemd-journald` | X | — | journald replaces it; crash on reference is harmless |
| 18 | **`unudhcpd.usb0` (boot)** | `networkd/10-usb0.network` (`DHCPServer=yes`) | U(conf) | **1** | replaces the daemon; see §8.2 |
| 19 | `cgroups` (default) | systemd cgroup manager (cgroup2 already mounted) | N | 1 | nothing to do |
| 20 | `swapfile` (default) | `swap.target` + `/etc/fstab` | N | 1 | no swapfile on the reference image; zram covers swap |
| 21 | `postmarketos-zram-swap` (default) | `zram-swap.service` + `sysctl.d/90-zram.conf` | U | 1 (opt) | pmOS sizing 150 %/zstd/prio 300 |
| 22 | `rfkill` (default) | `rfkill-unblock.service` | U | 2 | unblock-only, deliberately no persistence |
| 23 | `dbus` (default) | `dbus.service` / `dbus.socket` | N | 1 | |
| 24 | `haveged` (default) | — (kernel jitter + `systemd-random-seed`) | X | — | install `haveged` only if you want it (native unit) |
| 25 | `wpa_supplicant` (default) | Debian `wpa_supplicant.service` (NetworkManager pulls it) | N | 2 | reference ran `-u -Dnl80211,wext`, no config file: NM drives it over D-Bus |
| 26 | `udev-postmount` (default) | — | X | — | persists udev rules generated during boot; systemd udev handles it |
| 27 | `bluetooth` (default) | `bluetooth.service` (BlueZ) | N | 2 | reference needed `/etc/local.d` workaround; Debian unit has no such race |
| 28 | **`rmtfs` (default)** | Debian package `rmtfs` (trixie 1.1-4, ships unit) + ordering | N+D | **2** | `-r -P -s` already correct in the packaged unit |
| 29 | `nftables` (default) | `nftables.service` + transplanted snippets | N+conf | 2 (opt) | ordering already correct in Debian's unit |
| 30 | `networkmanager` (default) | `NetworkManager.service` | N | 1/2 | |
| 31 | `routewrangler` (default) | — | X | — | not needed; see §10 |
| 32 | `chronyd` (default) | `chrony.service` | N | 1 | disable `systemd-timesyncd` if present |
| 33 | `sleep-inhibitor` (default) | `systemd-logind` inhibitor locks + `xfce4-power-manager` | X | — | Nura helper; see §10 |
| 34 | `sshd` (default) | `ssh.service` | N | **1** | host keys/user continuity: §8.5 |
| 35 | `local` + `/etc/local.d/*.start` | oneshot units (only the BlueZ workaround existed) | X | — | its cause is an OpenRC race that does not exist under systemd |
| 36 | inittab `tty1::respawn:/sbin/agetty -a pmos -J tty1 …` | `getty@tty1.service` + drop-in + `~/.profile` | D+dotfiles | **3** | §7 |

Counts across the 36 rows: **20 fully native** (nothing shipped, just enabled),
**3 drop-ins** (`rmtfs`, `tqftpserv`, `getty@tty1`), **4 native units extended only by
shipped config/snippets** (rows 9, 16, 28, 29), **3 service areas replaced by shipped
units/config** (`unudhcpd` → networkd DHCP server, `zram-swap`, `rfkill-unblock`), and
**8 deliberately not ported** (rows 6, 13, 17, 24, 26, 31, 33, 35). The five custom units
in this tree are `usb-gadget-ncm`, `zram-swap`, `qcom-pd-mapper-check`, `rfkill-unblock`,
`qcom-modem-status`; the first has no OpenRC original (it came from the pmOS initramfs)
and the last is diagnostics-only.

---

## 6. Unit catalogue (what is shipped, and why each directive exists)

All files live in `tools/debian-migration/systemd/`; exact install commands are in its
`README.md`. Nothing here patches a pmOS file.

### 6.1 Stage 1

**`units/stage1/usb-gadget-ncm.service`** (U, mandatory)
`DefaultDependencies=no`, `After=local-fs.target`, `Before=network-pre.target
sysinit.target shutdown.target`, `ConditionPathIsDirectory=/sys/class/udc`,
`Type=oneshot`, `RemainAfterExit=yes`, `KillMode=none`, `WantedBy=sysinit.target`.
Calls `usb-gadget-ncm.sh up|down`, which reproduces the OBSERVED gadget exactly
(idVendor `0x18d1`, idProduct `0xd001`, bcdUSB `0x0210`, bcdDevice `0x0700`,
max_speed `super-speed-plus`, strings `OnePlus`/`OnePlus 7`/`postmarketOS`,
`ncm.usb0` with ifname `usb0`, max_segment_size `1514`, qmult `5`, config `USB network`,
MaxPower `2`, bmAttributes `0x80`, UDC auto-detected `a600000.usb`). RNDIS is the
fallback function, as in pmOS. MACs are left kernel-random by default because that is
what the reference does (pmOS only sets `host_addr` when
`deviceinfo_usb_network_host_addr` exists, which it does not here); they can be pinned
with `USB_GADGET_DEV_ADDR`/`USB_GADGET_HOST_ADDR`.

**`initramfs/usb-gadget-early.sh`** (preferred layer for stage 1)
Same gadget built from the initramfs before `switch_root` (the reference mechanism),
plus `172.16.42.1/16` on usb0 so a PC with a *static* 172.16.42.2/16 can reach SSH even
if userspace never starts. Always exits 0.

**`units/stage1/zram-swap.service`** + `helpers/zram-swap.sh` + `sysctl.d/90-zram.conf`
(U, optional) — pmOS sizing: ≤32 GB RAM → 150 %, `zstd`, priority 300, skip if already
active, raise `vm.min_free_kbytes` to 100000; `swappiness=180`, `page-cluster=0`.

**`modules-load.d/10-qcom-pd-mapper.conf`** (conf, mandatory) — `qcom_pd_mapper`.
**`modules-load.d/10-qcom-core.conf`** (conf, mandatory) — `af_packet ipv6 uhid uinput`.
**`networkd/10-usb0.network`** (conf, mandatory) — `172.16.42.1/16`, `DHCPServer=yes`,
`PoolOffset=10754`/`PoolSize=4` → first lease **172.16.42.2** (exact pmOS client
address; arithmetic in the file), `PersistLeases=no` (start immediately on a minimal
rootfs), `EmitRouter=no` (the PC keeps its own default route), `ConfigureWithoutCarrier=yes`.
**`NetworkManager/conf.d/10-unmanaged-usb0.conf`** (conf, mandatory) — NM must not touch
usb0.

### 6.2 Stage 2

**`units/stage2/qcom-pd-mapper-check.service`** (U) + `helpers/qcom-pd-mapper-check.sh`
— asserts `qcom_pd_mapper` is loaded (modprobe fallback), asserts the auxiliary driver is
registered, reports whether the pd-mapper aux device exists yet (it legitimately does
not before rmtfs starts the modem), reports rproc0 and AF_QIPCRTR. `Before=rmtfs.service`;
`WantedBy=multi-user.target` only.

**`units/stage2/rmtfs.service.d/10-qcom-ordering.conf`** (D) — `Wants=`/`After=
tqftpserv.service qcom-pd-mapper-check.service`, `After=systemd-udevd.service`,
`ExecStartPre=qcom-rmtfs-preflight.sh`, `RestartSec=1`. No `Requires=`.
**`units/stage2/tqftpserv.service.d/10-qcom-ordering.conf`** (D) — `Before=rmtfs.service`,
`After=systemd-modules-load.service systemd-udevd.service`.
**`units/stage2/rfkill-unblock.service`** (U) — bounded wait for `/sys/class/rfkill/*`,
`rfkill unblock all`, reports state; `Before=bluetooth.service NetworkManager.service`.
**`units/stage2/qcom-modem-status.service`** (U, optional) — post-rmtfs diagnostic
snapshot in the journal (rproc state, aux binding, rmtfs/tqftpserv argv, devices, QRTR,
wlan0/hci0).
**`nftables/nftables.d/{10_dhcp,51_usb_inet,50_sshd}.nft`** (conf, optional) — verbatim
copies of the reference snippets that keep DHCP/SSH over usb0 alive under a default-drop
policy.
**`firmware/sync-firmware.sh`** (operator script, stage 2) — whole-tree transplant +
sha256 verification (§12).

### 6.3 Stage 3

**`units/stage3/getty@tty1.service.d/10-autologin.conf`** (D) —
`ExecStart=-/sbin/agetty --autologin pmos --noclear %I $TERM`, `TTYVTDisallocate=no`.
**`xfce-autostart/dot-profile`, `dot-xinitrc`, `dot-xfce-session`** — the exact reference
chain, including the escape hatches and the deliberate xterm wrapper (§7).

### 6.4 Explicit non-goals

No replacement `tqftpserv.service`/`rmtfs.service` (Debian's are already correct — see
§6.2 and the Debian source citation), no `qcom-start-modem.service` (rmtfs does it), no
`udev-settle` shim, no `haveged`/`sleep-inhibitor`/`routewrangler` units, no lightdm.

---

## 7. Console / XFCE autostart chain (stage 3)

### 7.1 What is actually running (OBSERVED)

```
/etc/inittab:  tty1::respawn:/sbin/agetty -a pmos -J tty1 38400 linux
login -- pmos  (tty1)
└─ -ash                       (~/.profile)
   └─ /bin/sh /usr/sbin/startx -- :0 -nolisten tcp vt1
      └─ xinit /home/pmos/.xinitrc -- /usr/libexec/Xorg :0 -nolisten tcp vt1 -auth …
         ├─ /usr/libexec/Xorg :0 …      (root, tty1)
         └─ /usr/sbin/xterm -geometry 100x28+0+0 -e /home/pmos/.xfce-session
            └─ dbus-run-session -- xfce4-session
               ├─ xfce4-session, xfwm4, xfsettingsd, xfce4-panel, Thunar, xfdesktop,
               │  xfce4-power-manager, mpris-proxy, at-spi2-*, upowerd, polkitd
               └─ pipewire, wireplumber
```

`~/.profile` (verbatim intent): only acts when `tty` is `/dev/tty1`; skips if `DISPLAY`
is set; honours `~/.xfce-autostart-disabled`; otherwise runs
`startx -- :0 -nolisten tcp vt1`, and on failure **creates the marker and execs a shell**
so the getty can never respawn-loop.
`~/.xinitrc`: `exec $XTERM -geometry 100x28+0+0 -e ~/.xfce-session` — the **xterm wrapper
is deliberate**: a plain `startxfce4` session had all XFCE processes SIGTTIN-stopped
(observed 2026-11-22 09:25); running the session in an xterm pty with stdin=/dev/null was
the proven-good pattern.
`~/.xfce-session`: `exec dbus-run-session -- xfce4-session </dev/null`.

### 7.2 getty autologin vs lightdm

| Criterion | getty autologin + `.profile` + startx (recommended) | lightdm |
|---|---|---|
| Proven on this unit | **Yes** — the whole chain was exercised on tty1 (OBSERVED) | No — never tried on this kernel/panel |
| New moving parts | none (agetty, xinit, xfce4-session all already required) | greeter, PAM stack, seat/VT management, additional D-Bus/Polkit surface |
| Failure mode | drops to a root-less shell on tty1, marker file stops respawn loop; SSH/BT still available | greeter loop; the console is owned by the greeter, escape hatches lost |
| VT interaction | X runs on the same VT as the getty; `TTYVTDisallocate=no` | accountsservice/logind VT switching, unproven with this DRM setup |
| Effort | one drop-in + three dotfiles | package + config + session file + PAM + retest |
| Package footprint | xinit/xterm already in the XFCE set | + lightdm, + greeter, + liblightdm |

**Recommendation: keep the getty chain.** `lightdm` is only justified if a graphical
login for multiple users is required; it is not required here, and it would remove the
owner-designed escape hatches.

### 7.3 Caveat that must not be lost

The autologin line was added mid-boot (inittab mtime 11:15:38, login at 11:15:39) and has
never been validated from a cold boot. On Debian, verify with **E6 (§13.2)**: a clean
boot must produce XFCE on tty1 without pressing a key; if it does not, the fallback is
`Ctrl+Alt+F2` (getty) or SSH, and the marker file keeps the console usable.

---

## 8. USB NCM SSH recovery path — full replacement design (stage 1)

This is the single most important stage-1 deliverable because the device has **no bound
local input**: the internal touchscreen is not enabled by the M2 DT, so the only ways in
are USB NCM SSH, BlueTooth HID (stage 2), or USB HID through the dock.

### 8.1 Reference state (OBSERVED)

```
/sys/kernel/config/usb_gadget/g1:
  idVendor=0x18d1  idProduct=0xd001  bcdUSB=0x0210  bcdDevice=0x0700
  bDeviceClass=0x00 bDeviceSubClass=0x00 bDeviceProtocol=0x00 bMaxPacketSize0=0x40
  max_speed=super-speed-plus
  strings/0x409: manufacturer=OnePlus product=OnePlus 7 serialnumber=postmarketOS
  configs/c.1: MaxPower=2 bmAttributes=0x80 configuration="USB network"
  functions/ncm.usb0: ifname=usb0 dev_addr=1e:a0:8a:84:66:52
                      host_addr=6e:a4:c8:b9:6d:2b max_segment_size=1514 qmult=5
  UDC=a600000.usb          (dwc3-gadget, state=configured, current_speed=high-speed)
/sys/class/udc/a600000.usb: function=g1, maximum_speed=super-speed-plus,
                            UDC_UDC_NAME=dwc3-gadget, UDC_DRIVER=g1
net: usb0 UP, inet 172.16.42.1/16, MAC 1e:a0:8a:84:66:52 (random per boot)
```

The gadget and the address are created by the **initramfs** (`HOST_IP=172.16.42.1`,
`ifconfig usb0 $HOST_IP`), and `unudhcpd` serves the PC.

### 8.2 DHCP: `unudhcpd.usb0` → systemd-networkd

Reference command line (OBSERVED):

```
/usr/bin/unudhcpd -i usb0 -s 172.16.41.1 -c 172.16.42.2
```

Upstream `unudhcpd` usage (OBSERVED binary strings): `-i <interface> [-s <server IP>]
[-p <port>] [-c <client IP>]`, defaults `-s 172.16.1.1 -c 172.16.1.2`.

**Note the inconsistency:** the device address is 172.16.42.1/16 and the client address
is 172.16.42.2, but the OpenRC template default (`UNUDHCPD_SERVER:-172.16.41.1`) passes
**172.16.41.1** as the server IP — a typo in the same /16. The initramfs version of the
same logic correctly uses `HOST_IP=172.16.42.1`. We reproduce the *working end state*
(device .42.1, client .42.2), not the typo.

Replacement: `networkd/10-usb0.network` with a deterministic pool:

```
Address=172.16.42.1/16 ; DHCPServer=yes ; PersistLeases=no ; EmitRouter=no
[DHCPServer] PoolOffset=10754  PoolSize=4
```

`PoolOffset` is measured from the start of the subnet (`172.16.0.0`), so
`42*256 + 2 = 10754` makes the first lease **172.16.42.2** — byte-identical client
address to pmOS. `EmitRouter=no` is a deliberate improvement: the PC keeps its own
default route and only gains an on-link 172.16.0.0/16 route (enough for
`ssh pmos@172.16.42.1`), whereas a router option pointing at the phone could otherwise
hijack the PC's internet. Fallback if systemd-networkd is unavailable:
`alternatives/usb0-recovery.nmconnection` (NetworkManager shared mode) — UNTESTED, and
its lease address is not guaranteed to be .42.2.

### 8.3 No PC-side changes required

* Device address stays **172.16.42.1/16** → the operator's `ssh pmos@172.16.42.1`
  target is unchanged.
* The PC keeps using DHCP; it receives a 172.16/16 address (172.16.42.2 by default) and
  an on-link route. Nothing has to be configured on the host.
* The gadget presents the same idVendor/idProduct/description strings, so a host-side
  "USB Ethernet" profile is reused.

### 8.4 Interface ownership (avoid two managers)

`NetworkManager/conf.d/10-unmanaged-usb0.conf` sets
`unmanaged-devices=interface-name:usb0`; systemd-networkd owns usb0 only. NetworkManager
keeps wlan0/wwan/hotspot.

### 8.5 SSH continuity (host key, user, authorized_keys)

The operator's client uses `StrictHostKeyChecking=yes` with a pinned known-hosts file.
OBSERVED on the host side: `known_hosts.displayport` contains **one** entry for
`10.187.1.109`, type **`ssh-ed25519`**, matching the device's
`/etc/ssh/ssh_host_ed25519_key.pub` (fingerprint
`SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4`).

**There is a cross-deliverable decision here, and it must be made once by the lead:**

| Strategy | How | Consequence for `StrictHostKeyChecking=yes` |
|---|---|---|
| **A. Preserve the reference host key** (only truly transparent option) | Owner copies `ssh_host_ed25519_key{,.pub}`, `ssh_host_ecdsa_key{,.pub}`, `ssh_host_rsa_key{,.pub}` from the pmOS rootfs into the image **as root during staging** (private keys are `0600 root` and cannot be copied over the read-only `pmos` SSH account) | The pinned `SHA256:58nC0is4…` key keeps working on **both** 10.187.1.109 and 172.16.42.1; no client change |
| **B. Generate fresh keys in the image** (what `tools/debian-migration/rootfs-build/rootfs-config/ssh-hostkeys.service` currently does: `ssh-keygen -A` on first boot if keys are missing) | Nothing to copy; keys are created on first boot | **The client will refuse to connect** with "REMOTE HOST IDENTIFICATION HAS CHANGED" until the operator removes the old line / adds the new key once (`ssh-keygen -R 172.16.42.1`, then accept). That must be a planned, documented step — not a surprise during recovery |

Recommendation: **A** for the recovery-critical ed25519 key (one file pair, copied by the
owner with sudo during the same staging session that copies the module tree); keep **B**
only if staging cannot touch the pmOS rootfs at all, and then document the one-time
known-hosts update **before** the first boot attempt.

Then, in the Debian image:

1. **Do NOT copy `ssh_host_mldsa44_ed25519_key`.** The reference image generated a
   post-quantum ML-DSA host key; Debian trixie ships OpenSSH **1:10.0p1-7+deb13u4**
   (cited: packages.debian.org/trixie/openssh-server, fetched 2026-11-22) which is
   INFERRED not to support `ssh-mldsa44-ed25519` — an unsupported `HostKey` file can
   make `sshd` refuse to start. Verify with `sshd -t` in the staged rootfs.
2. **User name — reconcile with the rootfs-build default.** The reference account is
   `pmos` (uid/gid 10000, groups `wheel,netdev,plugdev`; `wheel` does not exist on
   Debian — use `sudo`). The stage-1 rootfs from the rootfs-build agent instead creates
   `debian` with a temporary passwordless sudo and autologin. To keep the operator's
   `ssh pmos@…` command unchanged, create `pmos` as well
   (`useradd -m -u 10000 -s /bin/bash -G sudo,netdev pmos`) and give it the recovery
   key; if only one account is wanted, use `pmos` everywhere (autologin drop-in, sudo,
   `.profile`) — the two deliverables must not disagree about the account name.
3. Copy `~pmos/.ssh/authorized_keys` (OBSERVED: one key, 94 bytes) and set
   `0700 ~/.ssh`, `0600 authorized_keys`.
4. `sshd_config`: the reference is stock OpenSSH (password auth default, root login
   default `prohibit-password`); Debian's default is equivalent. If a firewall is added,
   `50_sshd.nft` must be installed (§6.2).

### 8.6 Wi-Fi fallback

`wlan0` (ath10k/WCN3990) is the second path, but it depends on stage-2 firmware +
rfkill + a NetworkManager profile. The two reference profiles are root-only and were
**not readable** by the auditor; they must be recreated on the Debian side
(`nmcli device wifi connect`, or copy the `.nmconnection` files as root during staging).
If Wi-Fi is unavailable, USB NCM is the only path — which is exactly why it is stage 1.

### 8.7 Timing

| Moment | What is available |
|---|---|
| initramfs (before switch_root) | gadget bound + usb0 172.16.42.1/16 (static PC can reach it; no DHCP yet) |
| `sysinit.target` | `usb-gadget-ncm.service` completes (idempotent if initramfs did it) |
| after `network-pre.target` | systemd-networkd starts, DHCP server is live |
| `multi-user.target` | sshd listening on usb0:22, journald logs |
| stage 2/3 | modem/Wi-Fi/BT/desktop — **all optional for recovery** |

---

## 9. Power / battery / charging reality (facts-file open question — answered)

### 9.1 The real sysfs nodes (OBSERVED, complete listing)

`/sys/class/power_supply/` contains **three** nodes — and **no `battery` directory**:

| Node | `type` | Live values at capture (2026-11-22 ~12:36 UTC) |
|---|---|---|
| **`/sys/class/power_supply/qcom-battery`** (fuel gauge, `qcom-fg` driver, SPMI `fuel-gauge@4000`) | `Battery` | `capacity=62`, `status=Charging`, `voltage_now=4303455` (µV), `current_now=1255858` (µA), `temp=240` (0.1 °C = **24.0 °C**), `present=1`, `technology=Li-ion`, `health` absent, `constant_charge_current_max=1000000`, `constant_charge_voltage_max=4100000`, `voltage_max_design=4400000`, `voltage_min_design=3400000`, `charge_full_design`, `temp_alert_min/max`, `temp_max/min`, `hwmon28`, `wakeup4`, `uevent`, `device`, `extensions`, `subsystem`, `power` |
| **`/sys/class/power_supply/pm8150b-charger`** (SMB2 charger, SPMI `charger@1000`) | `USB` | `status=Charging`, `voltage_now=4539440`, `current_now=306747`, `current_max`, `online=1`, `health=Good`, `usb_type`, `manufacturer=Qualcomm`, `model_name=c440000.spmi:pmic@2:charger@1000`, `hwmon24`, `wakeup2`, `waiting_for_supplier` |
| `/sys/class/power_supply/tcpm-source-psy-c440000.spmi:pmic@2:typec@1500` (Type-C TCPM source PS) | `USB` | `voltage_now=5000000`, `current_now=3000000`, `voltage_max/min`, `online=1`, `usb_type`, `hwmon29` |

Thermal companion: `/sys/class/thermal/thermal_zone27` `type=qcom-battery`,
`temp=24000` (same 24.0 °C). 28 thermal zones total, 3 cooling devices
(`cpufreq-cpu0/4/7`, `cur_state=0`), zones 0–26 are SoC/PMIC zones at 38–47 °C idle.

### 9.2 What does NOT exist (and the consequence for the owner's ≥60 % gate)

`find /sys/class/power_supply -name 'charge_control*'` → **nothing**. There is no
`charge_control_limit`, no `charge_control_start_threshold`, no
`charge_control_end_threshold`, and the `qcom-fg`/`smb2` drivers expose no charge-limit
knob on this kernel.

Consequences:

* The owner gate *"battery ≥ 60 % plus stable voltage and safe temperature"* can be
  **read and enforced by procedure/script**, but the kernel **cannot cap charging** and
  cannot stop at 60 %.
* A gate script must read `qcom-battery`, not `battery`:

```sh
cap=$(cat /sys/class/power_supply/qcom-battery/capacity)        # percent
st=$(cat  /sys/class/power_supply/qcom-battery/status)          # Charging/Discharging/Full
uv=$(cat  /sys/class/power_supply/qcom-battery/voltage_now)     # microvolts
tenths=$(cat /sys/class/power_supply/qcom-battery/temp)         # 0.1 degC
[ "$cap" -ge 60 ] && [ "$tenths" -le 450 ] && echo "gate OK: ${cap}% ${st} ${uv}uV"
```

* `constant_charge_current_max` / `constant_charge_voltage_max` are driver attributes
  that *may* be writable as root; that has **not** been tested (read-only audit). If
  charge-rate limiting is required, the experiment is E5 (§13.2) — and it must be done
  with owner authorization because it changes charging behaviour on NV-backed hardware.

---

## 10. What genuinely cannot be ported 1:1

| Item | Why not 1:1 | What replaces it | Risk if ignored |
|---|---|---|---|
| `unudhcpd.usb0` | Alpine-only daemon, not in Debian; also carries the 172.16.41.1 typo | systemd-networkd `DHCPServer=` (deterministic lease .42.2) | no DHCP lease → no USB SSH unless the PC is set statically |
| `routewrangler` (Nura 0.3.1) | Routing-policy daemon with no Debian counterpart; its observed effect is simply "usb0 must not become the default route" | networkd has no gateway on usb0; NM `never-default`; observed reference routing table reproduced | if a default route appeared on usb0, the phone's (and possibly the PC's) traffic path would change |
| `sleep-inhibitor` (Nura 1.25) | Python helper managing sleep inhibition | `systemd-logind` inhibitor locks + `xfce4-power-manager` | stale inhibitors; no suspend regression on a phone that does not suspend here |
| `haveged` | Alpine entropy daemon | kernel jitter entropy + `systemd-random-seed` | none expected; install `haveged` if you disagree |
| `logbookd` (crashed on reference) | pmOS log book daemon | `systemd-journald` | loses the pmOS log DB format only |
| `elogind` | pmOS seat/session manager | `systemd-logind` | none; it was D-Bus-activated 59 s into boot, not part of a runlevel |
| OpenRC per-user services (`user.pmos`, `openrc-user`) | OpenRC mechanism started per SSH login | `systemd-logind` user session + PAM | the reference leaks many `gnome-keyring-daemon --daemonize --login` processes per login (OBSERVED: ~15 concurrent) — an artifact that must **not** be reproduced |
| `qrtr-ns` soft dependency | service does not exist; name service is in-kernel | nothing | none (verified: no qrtr-ns binary, no /dev/qrtr, `net/qrtr/ns.c` present) |
| pmOS zram deviceinfo mechanism | reads `/usr/share/misc/source_deviceinfo` | constants in `zram-swap.sh` (150 %, zstd, prio 300) | wrong swap size if hardware changes; harmless |
| `osclock`/`swclock-offset-boot` | OpenRC clock stubs | Debian `fake-hwclock` (optional) + chrony `makestep 1 -1` | fsck of the loop image may see a wrong timestamp; not a data-integrity risk for the image |
| `udev-postmount` | OpenRC rule-persistence | systemd udev | none on a writable rootfs |
| `bluetooth` local.d workaround | worked around an OpenRC start race | native `bluetooth.service` | if BlueZ fails, only BT HID input is lost (stage 2) |

---

## 11. Risk verdict

| Service / area | Risk | Why | Mitigation shipped |
|---|---|---|---|
| **USB NCM gadget + usb0 + DHCP** | **HIGH** | Sole guaranteed input path; no touchscreen; if it fails and Wi-Fi is not configured, the device is only reachable via BT HID (stage 2) or the dock | initramfs hook + earliest systemd unit + deterministic DHCP + NM unmanaged + static-PC fallback; verify commands in README |
| **`rmtfs`** | **HIGH** | It *starts* the modem (`auto_boot=false`); wrong flags could write NV partitions (shared Android `modemst*`/`fsg`); late start = modem fails silently | Debian's unit already runs exactly `-r -P -s`; assert with `systemctl cat rmtfs`; preflight logs devices; never add a second "start modem" unit; `-r` mandatory |
| **`qcom_pd_mapper` load timing** | **HIGH** | The aux device is created at rproc prepare; module must already be loaded or the servreg service is absent exactly when firmware asks | `modules-load.d` at sysinit + guard unit + ordering `Before=rmtfs` + diagnostics |
| **`tqftpserv` ordering** | **HIGH** | Serves the modem's firmware over QRTR-TFTP during boot | `Before=rmtfs.service` drop-in + `Wants=` from rmtfs |
| **SSH host-key/user continuity** | **HIGH** | Client uses `StrictHostKeyChecking=yes`; a regenerated host key (the current rootfs-build `ssh-hostkeys.service` does exactly that) or a different account name (`debian` vs `pmos`) locks the operator out of the only recovery path | §8.5: choose key strategy A or B **before first boot**; one account name across deliverables; copy `authorized_keys` |
| **Wi-Fi (ath10k/WCN3990)** | **MEDIUM-HIGH** | Second recovery path; needs the exact firmware tree, rfkill, rfkill unblock, NM profile (credentials unreadable) | whole-tree firmware transplant with sha256 verify; `rfkill-unblock.service`; recreate Wi-Fi profile |
| **BlueTooth HID / QCA BT** | **MEDIUM** | Last-resort local input; kernel does the QCA firmware upload, `btqca` must autoload; BlueZ pairing DB lives in `/var/lib/bluetooth` (root-only, not readable) | native `bluetooth.service`; `uhid`/`uinput` in modules-load.d; pairing must be redone or `/var/lib/bluetooth` copied as root |
| **`nftables` + default-drop** | **MEDIUM** (only if firewall adopted) | A drop policy without the usb0 DHCP/SSH accepts kills the recovery link | three verbatim snippets + notes; Debian ordering already correct |
| **zram swap** | LOW-MEDIUM | 11.6 GB compressed swap improves OOM behaviour; failure is non-fatal | faithful helper + sysctls; optional for stage 1 |
| **chrony / time** | LOW | `makestep 1 -1` steps the clock; without it TLS/APT can misbehave | native `chrony.service`; disable `systemd-timesyncd`; optional `fake-hwclock` |
| **display (DRM/DSI/DP/Type-C)** | LOW | Entirely kernel-side; framebuffer console works before userspace | nothing to order; manual `qcom-display-report.sh` for triage |
| **power/thermal monitoring** | LOW (visibility only) | Nodes exist and are readable; **no charge control** exists | exact node names/fields documented; gate script snippet |
| **XFCE autostart** | LOW | Escape hatches; failure drops to a shell | exact proven dotfiles + `TTYVTDisallocate=no`; lightdm explicitly rejected |
| `routewrangler`, `sleep-inhibitor`, `haveged`, `logbookd` | N/A | deliberately not ported, with replacements/justification | §10 |

### 11.1 First-boot failure modes (ordered by severity)

| # | Failure | Symptom | Fix / what to check |
|---:|---|---|---|
| 1 | USB gadget not created | no `usb0` on the phone; PC sees no USB Ethernet adapter | `journalctl -b -u usb-gadget-ncm`; `ls /sys/class/udc`; `mount | grep configfs`; check initramfs hook path |
| 2 | usb0 up but no DHCP lease on the PC | PC has no IPv4 on the USB NIC | `networkctl status usb0`; NM unmanaged conf; or set PC static 172.16.42.2/16 |
| 3 | SSH host-key mismatch | client refuses with "REMOTE HOST IDENTIFICATION HAS CHANGED" | copy the ed25519 host key (fingerprint above); or update `known_hosts.displayport` once over a trusted channel |
| 4 | `pmos` user / key missing | `Permission denied (publickey)` | `useradd -u 10000`; copy `authorized_keys` |
| 5 | modules unavailable | `modinfo qcom_pd_mapper` fails at boot; Wi-Fi/BT dead later | module tree/vermagic mismatch — never install a Debian kernel; use the copied 825-module tree |
| 6 | `qcom_pd_mapper` too late | modem rproc starts but firmware aborts; no servreg; Wi-Fi may also suffer | check `systemctl status qcom-pd-mapper-check`; `ls /sys/module/qcom_pd_mapper`; `journalctl -b -u rmtfs` |
| 7 | `tqftpserv` too late | modem firmware fetch fails (TFTP timeouts), rproc crashes | `journalctl -b -u tqftpserv -u rmtfs`; ordering drop-in present? |
| 8 | `rmtfs` wrong flags | **danger**: without `-r` rmtfs may write `modemst*`/`fsg` (shared Android NV) | `systemctl cat rmtfs` must show `-r -P -s`; never hand-write a replacement |
| 9 | by-partlabel nodes missing | modem EFS reads rejected (`[RMTFS storage] request for unknown partition`) | preflight output; udev status; `ls /dev/disk/by-partlabel` |
| 10 | ath10k firmware mismatch | `wlan0` never appears; `dmesg | grep ath10k` shows firmware load failure | verify firmware sha256 vs §12; do not install `firmware-atheros` over the verified tree |
| 11 | rfkill soft-blocked | `wlan0`/`hci0` exist but radio off | `rfkill-unblock.service` + `rfkill list` |
| 12 | X fails | blank tty1 with shell or `.xfce-autostart-disabled` created | remove marker, read `~/.xsession-errors`, `Xorg.0.log`; recovery via SSH/BT |
| 13 | two display managers | getty and lightdm fight for the console | `systemctl disable lightdm` |

---

## 12. Firmware integration

### 12.1 Verified tree (OBSERVED, read-only)

* `/lib/firmware` total: **83 files, 91 273 817 bytes (87.0 MiB)**, root:root 0644,
  with **relative symlinks** inside the tree (must be preserved).
* **Actually-used subset: 44 files, 81 968 342 bytes (78.2 MiB)**. Full per-file manifests
  are saved as `artifacts/debian-migration/services/firmware-all.sha256` (83 lines) and
  `…/firmware-required-subset.sha256` (44 lines), both in `sha256sum -c`-compatible
  `<sha256>  <path>` form with paths relative to `/lib/firmware`.

Key files (sha256 from the artifact manifest):

| File | Size | SHA-256 |
|---|---:|---|
| `qcom/sm8150/oneplus7/modem.mdt` | 9 260 | `a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d` |
| `qcom/sm8150/oneplus7/modem.b18` | 26 895 545 | `529c4be9a31ed79009216b535e2ed090386c04881dd2685bcc8e99452547737d` |
| `qcom/sm8150/oneplus7/modem.b24` | 30 466 112 | `98b357fc33fce0140e4cafc41ef58dc0a799953f84519e50e308bb3eb9e839fe` |
| `qcom/sm8150/oneplus7/modem.b20` | 4 482 036 | `d0c2ffc90230f2136aabe0fd68433fa07c97a34d27ac5bf6f3f4fb72b5edb27e` |
| `qcom/sm8150/oneplus7/wlanmdsp.mbn` | 4 070 084 | `c3c22b29388a4ddda9ab1de991d17f953d56ec38ee170c0190ff2ecc75e7c408` |
| `ath10k/WCN3990/hw1.0/firmware-5.bin` | 60 | `fef6539e0127579536bc977be57a90d018b83f2931fedc3a8870fbe38d6c4127` |
| `ath10k/WCN3990/hw1.0/board-2.bin` | 26 396 | `fd003f19cad4c70d20021d9af23091acfa39b747c1b21c992f33326a2c35d28f` |
| `ath10k/WCN3990/hw1.0/wlanmdsp.mbn.zst` | 1 704 021 | `43f9c59c0b54415396a8de1439ff43e54e1741e8819b30afb79a96246a9eca6c` |
| `qca/crbtfw21.tlv` (BT rampatch) | 229 812 | `46a09f53f93c4e6e0d03cac8e69b3653216b2f1df86de0dbed62fc003e61a6f7` |
| `qca/crnv21.bin` (BT NVM) | 4 710 | `148255b19bce3b7a048da461279dff908f97365140bd93c18cec32691cf0057c` |
| `regulatory.db` | 6 328 | `5560f4f0fdac7d1bb2adf8d4d083f39e3bee5ba55192feadadc091df55a813eb` |
| `regulatory.db.p7s` | 1 085 | `5dd27969661bed1e021ce435f535a53f201705bda14c2dba0db6353d1cdc6fff` |

Notes:

* `modem.b18` + `modem.b24` alone are 57 MiB — the MPSS image is split into 32 segments
  (`modem.b00`…`modem.b31`, plus `modem.b19/b21/b30` tiny ones) and **all are needed**;
  this is why a partial "just the .mdt" copy fails.
* The WCN3990 directory contains **both raw and `.zst` variants** of `firmware-5.bin` and
  `board-2.bin` (OBSERVED). The kernel has `CONFIG_FW_LOADER_COMPRESS_ZSTD=y`, so both
  can be valid; copy the tree verbatim rather than guessing.
* `ath10k/WCN3990/hw1.0/{qcm2290,qrb4210,shikra}/` are for other boards — harmless to
  copy, not required.
* `typec_displayport`, `ath10k_snoc`, `btqca` all load their files from `/lib/firmware`
  through the standard firmware loader (no userspace helper: `FW_LOADER_USER_HELPER` is
  **not set** in the M2 kernel).

### 12.2 Transplant procedure

**Note — an offline copy already exists in this repository.** The rootfs-build agent has
staged the same tree at `artifacts/debian-migration/firmware/lib-firmware/`
(plus `lib-firmware.tar`, 91 360 256 B, and `SHA256SUMS`, 91 lines). Spot-checked
2026-11-22: `SHA256SUMS` gives
`a7051126a3442be520609a3d138344a4de8cc9869b4821edf95bfb89bc38be4d  ./qcom/sm8150/oneplus7/modem.mdt`
— **identical** to this audit's manifest. Use that tree for the image build; the
procedure below remains valid for the on-device path or for re-verification.

1. Use `tools/debian-migration/systemd/firmware/sync-firmware.sh` as root during
   staging: `sudo ./sync-firmware.sh /mnt/debian-root <manifest>`.
   It does `cp -a /lib/firmware/. <root>/lib/firmware/` (preserves symlinks/modes) and
   then `sha256sum -c` against the 83-line manifest.
2. Verify counts/bytes: expect `83` files and `91273817` bytes; subset `44` /
   `81968342`. (The `lib-firmware.tar` is 91 360 256 B because tar adds headers/padding
   to the 91 273 817 B of payload.)
3. Do **not** install Debian `firmware-atheros`/`firmware-qcom-*` afterwards — they may
   silently replace verified blobs with different versions.
4. Permissions: reference tree is root:root `0644` (some `notice*.zst` are 0644 too);
   `cp -a` preserves this.

---

## 13. Permissions, devices, and what each unit may touch

| Unit | Runs as | Needs | Suggested hardening (optional) |
|---|---|---|---|
| `usb-gadget-ncm.service` | root | write `/sys/kernel/config/usb_gadget/**`, write `/sys/class/udc/a600000.usb/UDC`, read `/sys/class/udc` | cannot be meaningfully sandboxed: configfs writes and UDC binding are root-only. `ProtectSystem=strict` would need an exemption for configfs; leave defaults and rely on `Restart=no`. |
| `systemd-networkd` (native) | `systemd-network` | `/dev/net/tun`? no; netlink rtnl; `/run/systemd/netif/**` | Debian defaults fine |
| `ssh.service` (native) | root | `/etc/ssh/*_key` (0600), port 22 | Debian defaults (`ssh-keygen -A` etc.) |
| `NetworkManager` (native) | root | netlink, D-Bus, `/etc/NetworkManager/system-connections/*` (0600) | Debian defaults |
| `zram-swap.service` | root | `/dev/zram*`, `/sys/block/zram*`, `/proc/swaps` | `CapabilityBoundingSet=CAP_SYS_ADMIN` at least needed for swap; keep simple |
| `qcom-pd-mapper-check.service` | root | read `/sys/module/**`, write (modprobe fallback) | `ProtectHome=yes`, `ProtectSystem=full` (modprobe needs `/lib/modules` read-only — fine) |
| `qcom-rmtfs-preflight.sh` (ExecStartPre) | root | read `/dev`, `/sys`, `/proc` | none |
| `rmtfs.service` (Debian native) | root | `/dev/qcom_rmtfs_mem1` (0600 root), `/dev/disk/by-partlabel/{modemst1,modemst2,fsg,fsc,...}` raw block devices, `/sys/class/remoteproc/remoteproc0/state` (write), `/dev/disk/by-partlabel` directory read | must stay root and unsandboxed-ish: it writes to the rproc `state` sysfs and opens raw block devices read-only. Debian's unit has no hardening — leave it. |
| `tqftpserv.service` (Debian native) | root | read `/lib/firmware/**`, write `/var/lib/tqftpserv` (OBSERVED dir, root 0700), AF_QIPCRTR | could set `ReadWritePaths=/var/lib/tqftpserv` + `ProtectSystem=strict`; test first |
| `bluetooth.service` (native) | root | `/dev/tty*` serial for HCI? no — HCI is kernel-side; `/var/lib/bluetooth` (0600 dir, pairing DB), D-Bus, `CAP_NET_ADMIN` | Debian defaults |
| `rfkill-unblock.service` | root | `/dev/rfkill` (udev: `root:netdev`? reference is root), `rfkill` tool | `CapabilityBoundingSet=CAP_NET_ADMIN` |
| `qcom-modem-status.service` | root | read-only `/sys`, `/proc`, `/dev` | `ProtectHome=yes ProtectSystem=full` |
| `getty@tty1` (native + drop-in) | root (`agetty` then `login`) | `/dev/tty1` | Debian defaults |
| XFCE session | user `pmos` | `/dev/dri/card0`, `/dev/dri/renderD128`, `/dev/tty1`, `/dev/uinput`/BT HID, D-Bus session, logind seat | comes from the `video`/`input` group membership; Debian's `xorg` 21.1.26 modesetting needs only DRM master |

Notable device facts:

* `/dev/qcom_rmtfs_mem1` is `crw------- root root` (240,1) — devtmpfs, created by the
  built-in `qcom_rmtfs_mem` driver, so it exists at every boot; no udev rule needed.
* The EFS partitions are plain Android block partitions on `sdf` (`modemst1→sdf2`,
  `modemst2→sdf3`, `fsg→sdf4`, `fsc→sdf5`); rmtfs opens them read-only with `-r`.
* `usb0` MAC is random per boot on the reference; a stable MAC can be pinned via
  `USB_GADGET_DEV_ADDR` if the host's network profile needs it (UNTESTED change).
* Internal touchscreen: **no input device is bound** by the M2 DT — stage 3 desktop is
  operable only with BT HID / USB HID (dock) / VNC-like remote, not the phone panel's
  touch. This is a hardware-input limitation, not a service one.

---

## 14. Evidence artifacts (read-only, saved)

All under `artifacts/debian-migration/services/` (SHA-256 in
`…/EVIDENCE-INDEX.txt`, regenerated at the end of this task):

| File | Content |
|---|---|
| `recon.sh`, `recon-20261122.txt` | OpenRC service locations, runlevels, inittab, modules-load.d, `/etc/modules`, `/proc/modules` |
| `dump-initd.sh`, `openrc-scripts-20261122.txt` (63 KB) | full `/etc/init.d` + `/etc/conf.d` + sshd_config + chrony.conf + NM dirs + local.d + inittab |
| `dump-hw.sh`, `hw-state-20261122.txt` (181 KB) | full dmesg ring (wrapped), remoteproc, DT nodes, QRTR, USB configfs, UDC, power supply, thermal, DRM, Type-C, FSA4480, rfkill, BT, WLAN, complete firmware manifest |
| `dump-userspace.sh`, `userspace-state-20261122.txt` (57 KB) | boot-relative process start order, ps, loginctl, `.profile`/`.xinitrc`, local.d, zram, `zramstart` source, ssh host keys, sysctl |
| `dump-batchc.sh`, `modules-config-20261122.txt` (79 KB) | modinfo/kernel config, DT remoteproc status, partitions, rmtfs/tqftpserv/unudhcpd strings, nftables files, fstab, udev/modprobe.d, runtime dirs |
| `dump-batchd.sh`, `final-gaps-20261122.txt` (13 KB) | aux bus + pd-mapper binding, module refcounts, rmtfs_mem sysfs, initramfs gadget code, nftables snippets, sysctl values, meminfo, machine-id |
| `xfce-session-chain-20261122.txt` | `~/.xfce-session`, `.ssh` listing, inittab tty1 line |
| `firmware-all.sha256` / `firmware-required-subset.sha256` | 83 / 44 line `sha256sum -c`-compatible manifests (`<sha256>  <path>`, paths relative to `/lib/firmware`) |
| `EVIDENCE-INDEX.txt` | SHA-256 + byte size of every evidence file above (chain of custody) |

Validation performed on the shipped tree (no containers): `validate-units.py` (unit
syntax, ExecStart target resolution, ordering-cycle detection, stage non-fatality rules,
networkd pool arithmetic) and `bash -n` on all nine helper/initramfs scripts — both clean.
Re-run them with:

```sh
python3 tools/debian-migration/systemd/validate-units.py
for f in tools/debian-migration/systemd/helpers/*.sh tools/debian-migration/systemd/initramfs/*.sh; do bash -n "$f"; done
```

Reproduction: the scripts are self-contained `sh` and were run as the unprivileged
`pmos` account exactly as documented in `_established-facts.md` §9.

---

## 15. UNTESTED register — the experiments that would settle each open question

Every item below is designed but **not executed** (no device writes / reboots were
permitted in this task). Each has a falsifiable success criterion.

| # | Question / design decision | Experiment | Success criterion |
|---:|---|---|---|
| E1 | Does stage 1 boot and give USB NCM SSH? | Boot the staged Debian image with only stage-1 units (owner-authorized boot); from the PC: `ip addr`, `ssh -i … pmos@172.16.42.1`, then `systemctl --failed` | `usb0` = 172.16.42.1/16, PC has a 172.16/16 lease, SSH reaches the host key whose fingerprint is `SHA256:58nC0is4…`; no failed units |
| E2 | Does a late `qcom_pd_mapper` really break the modem (and does the ordering fix hold)? | Two boots: (a) `systemctl mask systemd-modules-load`-equivalent / rename the drop-in, so the module is loaded only after rmtfs; (b) normal. Capture `journalctl -b -k` + rproc state | (a) shows servreg/PD-map failure or rproc crash within the first seconds; (b) shows `state=running` and a stable modem |
| E3 | Is `tqftpserv` ordering actually load-bearing (vs the ~1 s margin)? | Add `ExecStartPre=/bin/sleep 10` to tqftpserv, boot, inspect modem rproc + tqftpserv log | If modem fails: ordering is mandatory (as designed). If modem survives: document that the TFTP fetch happens later than modelled |
| E4 | Is ordering-only enough, or is a readiness gate needed for tqftpserv? | Instrument: log the exact time each process publishes its QRTR service vs the rproc start (rtrace via kernel tracepoints `qrtr`, `rproc`) | If the first firmware RRQ is > 500 ms after tqftpserv exec, ordering-only is sufficient; otherwise add a readiness unit |
| E5 | Can charging be limited at all (owner gate needs it?) | Owner-authorized write test on `qcom-battery/constant_charge_current_max` (e.g. 500 mA) and read-back | Value persists and `current_now` drops → a charge-limit mechanism exists; else the gate stays procedural |
| E6 | Does tty1 autologin + XFCE work from a **clean** boot on Debian? | Cold boot, touch nothing | XFCE appears on tty1 within ~15 s; `Ctrl+Alt+F2` gives a working getty; removing/creating `~/.xfce-autostart-disabled` toggles the behaviour |
| E7 | Is the DHCP lease exactly 172.16.42.2? | On the PC: `ip addr show <usb NIC>` and `journalctl -u NetworkManager` | lease address is 172.16.42.2/16; if not, adjust `PoolOffset` (arithmetic is in the file) |
| E8 | XFCE on Debian does not regress to the SIGTTIN failure | Boot, log in on tty1, run a GUI program, check `ps -o stat` for `T` states | no XFCE process in state `T`; session survives 10 min idle |
| E9 | BlueTooth HID works after the migration (last-resort input) | Pair the reference keyboard/mouse (or copy `/var/lib/bluetooth` as root first) | `bluetoothctl` shows the device connected and input events arrive |
| E10 | Wi-Fi (WCN3990) comes up with the transplanted firmware | Boot stage 2, `dmesg | grep ath10k`, `iw dev`, `nmcli device` | `wlan0` appears, scans, associates with the reference SSID |

---

## 16. Appendix — sources for non-device claims

| Claim | Source (fetched 2026-11-22) |
|---|---|
| `tqftpserv` serves `/lib/firmware` to remote processors over QRTR-TFTP, using the example requests captured during modem boot | `raw.githubusercontent.com/andersson/tqftpserv/master/README.md` |
| `rmtfs -s/-P/-r/-o/-S` semantics; `-s` starts the mss rproc after publishing the QMI service | `raw.githubusercontent.com/andersson/rmtfs/master/rmtfs.c` and `rproc.c` |
| `qcom_q6v5_pas` MPSS descriptors have `auto_boot = false`; the pd-mapper aux device is created in the rproc prepare callback | `build/kernel-src/drivers/remoteproc/qcom_q6v5_pas.c`, `qcom_common.c` |
| in-kernel QRTR name service | `build/kernel-src/net/qrtr/ns.c` |
| `qcom_rmtfs_mem` device naming (`qcom_rmtfs_mem%d`, client-id) | `build/kernel-src/drivers/soc/qcom/rmtfs_mem.c` |
| Debian trixie `rmtfs` 1.1-4 unit content (`ExecStart=/usr/bin/rmtfs -r -P -s`, `Before=NetworkManager.service`, `Restart=always`) | `sources.debian.org/src/rmtfs/1.1-4/rmtfs.service.in/`; package file list `/trixie/arm64/rmtfs/filelist` |
| Debian trixie `tqftpserv` 1.1-4 unit content (no ordering) | `sources.debian.org/src/tqftpserv/1.1-4/tqftpserv.service.in/` |
| `trixie-backports` has `rmtfs 1.3-1~bpo13+1` (fallback if 1.1 misbehaves) | `sources.debian.org/api/src/rmtfs/` |
| no `pd-mapper` package in trixie (the kernel module is the only mapper) | `packages.debian.org/trixie/pd-mapper` → "No such package" |
| Debian trixie `openssh-server 1:10.0p1-7+deb13u4` (basis for the ML-DSA host-key warning) | `packages.debian.org/trixie/openssh-server` |
| Debian trixie `zram-tools 0.3.7-1` exists but defaults to 50 % of RAM (hence custom unit) | `packages.debian.org/trixie/zram-tools` |
| systemd `[DHCPServer]` `PoolOffset`/`PoolSize`/`PersistLeases`/`EmitRouter` semantics | `freedesktop.org/software/systemd/man/latest/systemd.network.html` |

**Bot-challenge note:** after these fetches, `packages.debian.org` began returning a
JavaScript proof-of-work page ("I Challenge Thee") to the scripted client. No attempt
was made to solve it; all Debian packaging facts above are from the earlier successful
fetches and must be re-verified inside the staged rootfs (`systemctl cat rmtfs`,
`dpkg -L rmtfs`, `apt-cache policy rmtfs`).

---

## 17. Deliverable map

| Path | Content |
|---|---|
| `docs/debian-migration/qualcomm-services.md` | this document |
| `tools/debian-migration/systemd/README.md` | install/enable commands per stage, verification, rollback |
| `tools/debian-migration/systemd/units/stage1/` | `usb-gadget-ncm.service`, `zram-swap.service` |
| `tools/debian-migration/systemd/units/stage2/` | `qcom-pd-mapper-check.service`, `qcom-modem-status.service`, `rfkill-unblock.service`, `rmtfs.service.d/`, `tqftpserv.service.d/` |
| `tools/debian-migration/systemd/units/stage3/` | `getty@tty1.service.d/10-autologin.conf` |
| `tools/debian-migration/systemd/modules-load.d/` | `10-qcom-pd-mapper.conf`, `10-qcom-core.conf` |
| `tools/debian-migration/systemd/networkd/`, `NetworkManager/`, `sysctl.d/`, `nftables/` | network/DHCP, NM unmanaged, zram tunables, firewall snippets |
| `tools/debian-migration/systemd/helpers/` | `usb-gadget-ncm.sh`, `zram-swap.sh`, `qcom-pd-mapper-check.sh`, `qcom-rmtfs-preflight.sh`, `rfkill-unblock.sh`, `qcom-modem-status.sh`, `qcom-display-report.sh` |
| `tools/debian-migration/systemd/initramfs/` | `usb-gadget-early.sh` (preferred early USB layer) |
| `tools/debian-migration/systemd/firmware/` | `sync-firmware.sh` |
| `tools/debian-migration/systemd/xfce-autostart/` | `dot-profile`, `dot-xinitrc`, `dot-xfce-session` |
| `tools/debian-migration/systemd/alternatives/` | `usb0-recovery.nmconnection` (fallback DHCP design) |
| `tools/debian-migration/systemd/validate-units.py` | static validator for the unit tree (syntax, ExecStart targets, ordering cycles, stage non-fatality, DHCP pool arithmetic) |
| `artifacts/debian-migration/services/` | all raw evidence + firmware manifests + `EVIDENCE-INDEX.txt` |

**Cross-deliverable reconciliation (read with the other agents' outputs):**

1. **Firmware** already exists offline at `artifacts/debian-migration/firmware/`
   (rootfs-build agent); its `SHA256SUMS` matches this audit's manifest for the critical
   files (§12.2). Use it; `firmware/sync-firmware.sh` is for the on-device/re-verify path.
2. **tty1 getty override** exists twice: `rootfs-build/rootfs-config/getty-tty1-override.conf`
   (autologin `debian`, stage-1 bring-up) and this tree's stage-3 drop-in (autologin
   `pmos`, XFCE). Install only one, with the same user the image actually has — see
   `tools/debian-migration/systemd/README.md`, "Integration".
3. **SSH host keys**: `rootfs-build/rootfs-config/ssh-hostkeys.service` regenerates host
   keys on first boot, which conflicts with `StrictHostKeyChecking=yes` unless the owner
   copies the reference keys as root during staging or a one-time `known_hosts` update is
   planned (§8.5). Decide this before the first boot, not during recovery.
4. **Account name**: reference `pmos` (uid 10000) vs stage-1 `debian`. One name must win
   for `ssh`, sudo and the autologin drop-in.
5. **Module tree**: this tree assumes the copied M2 825-module tree + `depmod`
   (rootfs-build `modules-README`); no Debian kernel may be installed as a substitute.
