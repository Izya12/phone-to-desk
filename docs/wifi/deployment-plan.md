# Wi-Fi deployment plan — smallest defensible correction

Target: bring `wlan0` up on OnePlus 7 GM1901 (guacamoleb), keep Bluetooth HID working, keep USB
SSH as the recovery path, and leave the boot image / Device Tree / partitions untouched.

Basis for every step: `current-state.md`, `mpss-root-cause.md`,
`qualcomm-dependency-chain.md`, `firmware-audit.md`, `wcn3990-board-data.md`.

**No kernel rebuild and no Device-Tree change are required or proposed.** The whole correction
is two userspace actions (one module load, one service start) plus one conditional module-load
persistence line. That is the smallest correction consistent with the evidence.

Labels as elsewhere: OBSERVED / UPSTREAM / INFERRED / UNVERIFIED / FAILED.

## 1. Authorization boundary (what the owner must approve)

The plan needs exactly one authorized hardware experiment. The following operations require
explicit approval **each**, per `AGENTS.md`:

| # | Operation | Why it is disruptive-gated |
| --- | --- | --- |
| A1 | `modprobe qcom_pd_mapper` | loads a driver module; inert until MPSS starts |
| A2 | `rc-service rmtfs start` | **starts the MPSS remote processor** (rmtfs `-s`), the actual experiment |
| A3 | optional: `modprobe iw`-less diagnostics / `apk add iw` from a local file | file install on the phone |
| A4 | persistent: append `qcom_pd_mapper` to `/etc/modules`, `rc-update add rmtfs default` | changes boot behaviour |
| A5 | persistent: save the Wi-Fi NetworkManager connection profile | changes network config |
| A6 | reboot for the reconnect test (validation step 13) | reboot |

Not requested, not part of this plan: flashing any image, changing `boot_a`, touching `dtbo`,
changing regulators/GPIOs, writing `modemst1/2`, `fsg`, `fsc`, `persist`, or resetting the modem
in a loop.

## 2. Preconditions (all satisfied today, re-verified by `tools/wifi/deploy-0-preflight.sh`)

- Running image is the verified BT fix `8efce55f…3a3b` (OBSERVED).
- Bluetooth HID keyboard + mouse connected, `uhid` loaded, BlueZ service running (OBSERVED).
- USB SSH works and is the only management path (OBSERVED).
- Firmware present with expected hashes (OBSERVED).
- `tqftpserv` running at boot; `rmtfs` and `qcom_pd_mapper` absent (OBSERVED).
- MPSS `remoteproc0` `offline`, i.e. a clean start (OBSERVED).
- Owner present at the device with fastboot/power-key recovery path available.

If any precondition fails, stop. Do not "repair" preconditions inside this experiment.

## 3. Deployment steps (one experimental variable per step)

### Step 1 — load the in-kernel PD mapper (no hardware effect yet)

```sh
modprobe qcom_pd_mapper
lsmod | grep qcom_pd_mapper
```

- Expected: module listed; no new aux device yet (the `qcom_common.pd-mapper` auxiliary device is
  created only when a remoteproc starts preparing — `qcom_common.c:531-558`).
- Failure mode: `module not found` → kernel package/module set regression; stop.
- Rollback: `rmmod qcom_pd_mapper`.
- Risk: none (driver binds to an auxiliary device that does not exist yet).

### Step 2 — start `rmtfs` (this starts MPSS: the actual experiment)

```sh
rc-service rmtfs start        # effective args: -s -P -r  (from /etc/init.d/rmtfs + /etc/conf.d/rmtfs)
sleep 3; pidof rmtfs
```

Why this is the correct way: `rmtfs` publishes its QMI service and then calls `rproc_start()`
(`rmtfs.c run_rmtfs()`), i.e. it is the single owner of the modem's power state; `-s` also stops
the modem when the service stops. It must therefore run *after* `qcom_pd_mapper` and with
`tqftpserv` already up.

- Verification within 30 s (watch `dmesg -w` in a second SSH session):
  1. `remoteproc remoteproc0: powering up modem`
  2. `Booting fw image qcom/sm8150/oneplus7/modem.mdt`
  3. `remote processor modem is now up`
  4. aux device `qcom_common.pd-mapper.0` appears; `qcom-pdm-mapper` binds
     (`ls /sys/bus/auxiliary/drivers/qcom-pdm-mapper/`)
  5. WLFW-related ath10k/QMI lines (`wlfw`, `qmi`, `board-2.bin` fetch) — then `wlan0`.
- Abort criteria (stop immediately, run `tools/wifi/rollback.sh`, do not retry in the same boot):
  - `qcom_q6v5_pas 4080000.remoteproc: fatal error without message` or any `crash detected in modem`;
  - `remoteproc0` state `crashed`;
  - `hci0` disappears or the BT keyboard/mouse disconnect;
  - USB SSH drops.
- Rollback: `rc-service rmtfs stop` (sends `stop` to the rproc and exits), then
  `tools/wifi/rollback.sh`.
- Risk register: see §6.

### Step 3 — verify the WLAN path (read-only)

```sh
tools/wifi/deploy-2-verify.sh
```

Pass criteria: `wlan0` + `phy0` exist, the expected board-data name appears in the ath10k debug
output (`bus=snoc,qmi-board-id=ff`, the driver's last and most permissive candidate —
`core.c:1624-1684`), no `qmi`/board-data error, regulatory DB loaded, a scan returns ≥1 SSID, and
both BT HID devices are still connected with no modem fatal in dmesg. The board id the firmware
actually reports is only observable at this step (it is `0xff`/absent on the reference port); that
is why the board data is named after the fallback and not after a guessed id.

### Step 4 — join the access point (deployment-time credentials, never stored in the repo)

NetworkManager is the right choice here and is kept (see §7):

```sh
# credentials supplied interactively at the device; they are NOT written into any project file
nmcli dev wifi connect '<SSID>' password '<PSK>' ifname wlan0
nmcli -t -f GENERAL.STATE,IP4.ADDRESS,IP4.GATEWAY dev show wlan0
```

- Expected: `activated`, an IPv4 address + gateway from DHCP (`udhcpc` is the only DHCP client
  present; NM's internal client is used by default and is fine).
- Offline constraint: the phone has no internet. Association/DHCP need no internet. Only an
  optional `iw` package install needs a file transfer (§4).
- Rollback: `nmcli connection delete '<SSID>'` (removes only the profile created here).

**Regulatory sub-step (conditional, OBSERVED state: no country is configured anywhere on the
image — `cfg80211 ieee80211_regdom = 00`, no `/etc/NetworkManager/conf.d`, no
`wpa_supplicant.conf`).** The world domain allows association on 2.4 GHz and on 5150-5250 MHz,
but marks most other 5 GHz ranges no-initiate-radar. Therefore:

1. try the owner's AP first without any regulatory change (2.4 GHz is the expected case);
2. only if the AP is on a 5 GHz channel outside UNII-1 **and** association fails with
   `cfg80211`/`wpa_supplicant` regulatory messages, set the owner's real country of operation
   (not a "workaround country") through the supported knobs, then retry once:
   `wpa_cli -i wlan0 set country <CC>` while associated-controlled, or persist
   `options cfg80211 ieee80211_regdom=<CC>` in `/etc/modprobe.d/` and reboot (needs its own
   authorization).
3. Never relax/override regulatory rules to force a link: if the channel is not permitted in the
   owner's country, the connection is out of scope. This is configuration correctness, not
   calibration modification.

### Step 5 — verify SSH over Wi-Fi, then make it persistent

Existing policy already allows it — **OBSERVED** `/etc/nftables.nft`-generated ruleset:
`tcp dport 22 accept` applies to all interfaces, `iifname "wlan*" udp dport 67 accept` exists for
DHCP, `output` policy is `accept`; `sshd_config` has no `ListenAddress` restriction. No firewall
or sshd change is needed.

```sh
# from the host, over the Wi-Fi IP learned in step 4
ssh -i <key> pmos@<wlan-ip> 'uname -r; cat /sys/class/net/wlan0/operstate'
```

Keep the USB SSH session open while testing Wi-Fi SSH; only after Wi-Fi SSH is proven stable may
USB be considered optional (validation step 9/10).

### Step 6 — persistence (only after steps 1-5 succeed and are stable)

```sh
grep -qx qcom_pd_mapper /etc/modules || echo qcom_pd_mapper >> /etc/modules
rc-update add rmtfs default
rc-update add tqftpserv boot          # already enabled; verify, do not duplicate
sync
```

Ordering at boot then becomes: `qcom_pd_mapper` (modules service) → `tqftpserv` (boot) →
`rmtfs` (default; starts the modem) → NetworkManager autoconnect → `wlan0` up.
`rmtfs`'s initd already orders `before networkmanager` and `after udev-settle`, which is correct.
No custom MPSS init script is needed because `rmtfs -s` owns the rproc.

- Rollback: `rc-update del rmtfs default`, remove the `/etc/modules` line, `rc-service rmtfs stop`.
- Risk: making these persistent changes boot behaviour; they are two lines and fully reversible.

## 4. Offline package situation

Everything required is already installed (OBSERVED): `networkmanager` 1.58.1+r1 (cli/wifi/openrc),
`wpa_supplicant` 2.11, `rmtfs` 1.3, `tqftpserv` 1.3, `libqmi`, `qrtr-libs`, `wireless-regdb`,
`iwlist` (wireless-tools), `udhcpc`. Missing/optional: `iw` (diagnostics only), `qrtr` userspace
package (**deliberately not installed**: in-kernel NS is used), userspace `pd-mapper`
(**deliberately not installed**: in-kernel module is used).

If `iw` is wanted, prepare the Alpine edge aarch64 `iw` APK on the host and install offline
(`apk add --allow-untrusted /tmp/iw-*.apk`); it is not needed for the bring-up or for SSH.
No internet on the phone is required for any step of this plan.

## 5. Protected NV storage — safety analysis (hard requirement)

Questions from the task, answered from source and observed state:

1. **Does the modem require a writable NV filesystem?** It requires *an* EFS store; it does not
   require *persistence*. `rmtfs -r` serves a RAM shadow buffer of the partitions
   (`storage.c:83-110`: `storage_populate_shadow_buf()` → `open(file, O_RDONLY)`, all writes go
   to the shadow). The OnePlus 7 Pro port runs its working modem + WLAN against the same
   read-only configuration, and this unit's `/etc/conf.d/rmtfs` already sets
   `rmtfs_avoid_writing="true"`.
2. **Is read-only rmtfs supported and sufficient for Wi-Fi?** Supported: yes (upstream option
   `-r`). Sufficient: **INFERRED** yes on the basis of the reference port; to be proven by the
   experiment. If the modem needs persistent NV for WLFW calibration, the bring-up will fail in
   a way that is distinguishable from a missing-service failure (we would see EFS write attempts
   rejected in the rmtfs log while the modem proceeds/fails differently) — in that case the plan
   stops and a separate writable-NV risk review is produced. It must not silently switch to
   writable mode.
3. **Can read-only copies of the relevant NV partitions be used?** Not needed: `-P -r` reads the
   real partitions read-only through a shadow; no copies are created, so no private data is
   duplicated into the rootfs.
4. **Could the service persist unintended modem changes?** No: with `-r` writes are discarded at
   service restart; nothing is written to `modemst1/2`, `fsg`, `fsc`, `persist`.
5. **Do firmware requests cross into protected NV?** No. The TFTP path only serves
   `/lib/firmware/qcom/sm8150/oneplus7/*`; the RMTFS path touches modem EFS partitions and only
   for modem-requested files. `persist` (which holds the factory Wi-Fi MAC) is never opened by
   this plan; the MAC-address glue is deliberately deferred (see §8).
6. **Partition state today:** all five present, **none mounted**, no process holds them open
   (OBSERVED). Rollback never erases or formats anything.

If a later step appears to require writable NV, this plan is terminated and a separate
risk-and-backup review is required (per task §7 and `AGENTS.md` anti-loop policy).

## 6. Risk register and mitigations

| # | Risk | Impact | Mitigation |
| --- | --- | --- | --- |
| R1 | MPSS fatal again with all prerequisites present | investigation must rethink firmware/NV compatibility | define success/failure criteria before starting (§3 step 2); capture full dmesg; **do not** retry more than once; after 2 failed hardware experiments stop for evidence review |
| R2 | Modem crash loop | repeated rproc recovery, unstable system | `rmtfs` owns the rproc; on first fatal, stop with `rollback.sh`; no restart loop, no manual `echo start` |
| R3 | Bluetooth regression (shared L1A/L7A/L2C/L11C rails, same WCN3990) | lose HID keyboard/mouse | BT DT and firmware are untouched; verify `hci0` + both HID devices before/after every step; abort if a device disconnects; rollback stops the modem and returns to the current state |
| R4 | WLAN firmware (`WLAN.HL.3.0.c8`) needs the ath10k quiet-mode skip that v7.0 lacks | WMI/firmware crash in the ath10k phase | v7.0 tree has no `QCA_REV_WCN3990` guard in `thermal.c`; **only if** the failure lands in the WMI phase with a quiet-mode trace do we prepare the kernel patch (backport of the 7 Pro port's `0009`) — separate decision, needs a boot-image change |
| R5 | USB SSH lost during the experiment | lose management path | USB is a separate dwc3 gadget that the modem does not power; keep the session open; if lost, recovery is power-key/fastboot with staged images (unchanged) |
| R6 | MSA/SCM conflict | modem fatal, possible crashdump on reboot | never unbind/rebind `ath10k_snoc`; `qcom,dload-mode` already present so reboots do not land in download mode |
| R7 | Regulatory/MAC surprise | no association despite `wlan0` | regulatory DB installed; MAC comes from firmware/random — NetworkManager policy handles it; **do not** modify calibration or regulatory settings |
| R8 | Low battery / thermal during modem + WPA | brown-out, unreliable results | preflight enforces ≥40 %; no charging change is made |
| R9 | WLFW reports a real board id instead of `0xff`, so `bus=snoc,qmi-board-id=ff` does not match | board-data fetch fails, `wlan0` never appears | the WLFW `wlfw_cap` exchange prints `qmi chip_id … board_id 0x..` in dmesg (UPSTREAM `qmi.c:624-639`); if it reports a non-`0xff` id, regenerate `board-2.bin` from the **same unmodified** `bdwlan.bin` with the observed id using `ath10k-bdencoder` and re-install the file (file-level, reversible, separate authorization; no calibration edit) |

## 7. Network userspace decision: NetworkManager (keep) vs iwd/raw wpa_supplicant

**Decision: keep NetworkManager 1.58.1 + wpa_supplicant 2.11** — it is already installed,
already running, and already integrated with this image (`postmarketos-base-ui-networkmanager`,
`networkmanager-wifi`, `postmarketos-base-ui-wifi-wpa_supplicant`). It provides association,
autoconnect, DHCP, and works with the desktop session that is planned later. Replacing it with
`iwd` would add a new package offline, duplicate D-Bus network management, and risk the existing
USB network path — a larger change with no benefit for the stated goal. A minimal
`wpa_supplicant`-only setup would need hand-written `wpa_supplicant.conf` and a DHCP hook, i.e.
more moving parts than the working default. Consequences to accept: NM's default MAC
randomisation per scan/connection (fine for SSH/DHCP; can be pinned per-connection later).

Out of scope for this plan: WoWLAN, MAC-from-`persist` glue (`guacamole-wlanmac`-style udev
script), ModemManager/cellular (IPA), and any kernel patch.

## 8. What is explicitly not done

- No flashing, no boot-image replacement, no `dtbo` change, no slot change, no reboot until
  validation step 13 and its own authorization.
- No Device-Tree edit — in particular the working Bluetooth node is not touched, no GPIO46 wake
  interrupt is reintroduced, no regulator is reassigned.
- No calibration, regulatory, or NV modification; `persist` is never opened.
- No `ath10k_snoc` unbind/rebind, no manual `remoteproc0` start/stop during the experiment.
- No repeated speculative recovery: one attempt, defined abort, evidence review.

## 9. Exact command set for the owner-authorized session

```sh
# 0) host -> phone (read-only)
ssh -i <key> pmos@172.16.42.1 "printf 'pmos\n' | sudo -S sh /tmp/deploy-0-preflight.sh"

# 1) host -> phone (the experiment, one window, ~2 min)
ssh -i <key> pmos@172.16.42.1 "printf 'pmos\n' | sudo -S sh /tmp/deploy-1-bringup.sh"
#    keep a second window open:  sudo dmesg -w

# 2) verify (read-only)
ssh -i <key> pmos@172.16.42.1 "printf 'pmos\n' | sudo -S sh /tmp/deploy-2-verify.sh"

# 3) on failure, from any window:
ssh -i <key> pmos@172.16.42.1 "printf 'pmos\n' | sudo -S sh /tmp/rollback.sh"
```

Scripts live in `tools/wifi/` and are reviewed offline; they contain no credentials and write
nothing outside `/tmp`. The deployment session must copy them to `/tmp` on the phone first
(file-level, reversible) — that copy is part of the authorized step.

## 10. Stop conditions for this plan

- Any failed precondition.
- A modem fatal error with all prerequisites present → stop; no second attempt without new
  evidence.
- BT HID disconnect or `hci0` loss → rollback, Bluetooth triage first.
- USB SSH loss → rollback and recover via the documented fastboot path.
## 11. Execution record (2026-11-21, OBSERVED)

Authorized and executed over USB SSH; `dmesg -w` captured on the device
(`/tmp/wifi-dmesg.log`, excerpts in `artifacts/wifi/20261121-151417/bringup-*.txt`).

| Step | Action | Outcome |
| --- | --- | --- |
| 0 | `deploy-0-preflight.sh` | PASS — identity, `boot_a` `8efce55f…3a3b`, battery 79 %, firmware hashes, rproc offline, BT HID connected |
| 1 | `modprobe qcom_pd_mapper` | loaded; no aux device yet (expected) |
| 2 | `rc-service rmtfs start` (`-s -P -r`) | `rmtfs` started; MPSS `running` within ~0.4 s |
| — | rproc prepare | aux `qcom_common.pd-mapper.0` created and bound to `qcom_pd_mapper.qcom-pdm-mapper` |
| 3 | WLFW / ath10k | `board_id 0xff`, `WLAN.HL.3.0.c8-00232`; `phy0` + `wlan0` created; no fatal |
| 4 | `nmcli dev wifi connect Izya12` / `Izya12_5G` | both associated; DHCP addresses; 5 GHz chosen (faster) |
| 5 | SSH over Wi-Fi from host | works at 10.187.1.109 while USB SSH stays up |
| 6 | persistence | **DONE (authorized)** — `qcom_pd_mapper` in `/etc/modules`, `rmtfs` in `default`, NM priority `Izya12_5G`=10 / `Izya12`=0, plus `/etc/local.d/bluetooth-autostart.start` for a pre-existing BlueZ autostart gap |
| 7 | reboot-reconnect test | **DONE, 2 authorized reboots** — Wi-Fi brings itself up (modem 9.7 s → WLFW 11.6 s → assoc 18.9 s), SSH-over-Wi-Fi OK, both BT HID devices connected, `boot_a` unchanged, UFS errors 0 |
| — | rollback | not needed; `rollback.sh` remains available |

Measurements and pass/fail table: `validation-plan.md §6`. Nothing was flashed or written to any
partition; `boot_a` still hashes to `8efce55f…3a3b`.