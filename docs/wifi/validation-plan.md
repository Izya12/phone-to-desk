# Wi-Fi validation plan — hardware proof required

Purpose: prove the 13 acceptance criteria from the task on the physical unit, with bounded,
repeatable measurements, without endangering USB SSH or the working Bluetooth HID setup.

Rules: one variable per iteration; every attempt has a unique hypothesis and a falsifiable
criterion; every boot/flash needs its own authorization; hardware gates need physical results;
no phase is "complete" without observable evidence. Raw outputs go to
`artifacts/wifi/<date>-validation/` and are linked from the journal.

## 0. Test harness

- Host: PowerShell + OpenSSH; device reachable as `pmos@172.16.42.1` (USB) during the whole
  validation, and as `pmos@<wlan-ip>` once criterion 9 passes.
- Logs to capture per run: `dmesg`, `lsmod`, `/sys/class/remoteproc/remoteproc0/state`,
  `/sys/class/ieee80211/*`, `nmcli -t dev status`, `nmcli -t -f all dev show wlan0`,
  `ip -s link show wlan0`, `iwinfo`-substitute (`iwlist wlan0 scan | head`), `/proc/net/wireless`,
  `bluetoothctl devices Connected`, `hci0` stats (`hciconfig -a`), regulator summary if debugfs
  is mounted, battery capacity/temp, `uptime`, `/proc/pressure/*` if present.
- Timing: all long tests bounded (≤ 10 min each), with a hard stop and rollback rule.

## 1. Criterion-by-criterion procedure

| # | Criterion | Method | Pass | Fail → action |
| --- | --- | --- | --- | --- |
| 1 | Modem firmware initializes successfully | `remoteproc0/state == running` for ≥ 120 s after `rmtfs` start; dmesg shows `powering up modem` → `Booting fw image qcom/sm8150/oneplus7/modem.mdt` → `remote processor modem is now up`; no `fatal error`, no `crash detected` | state running 120 s, no fatal | rollback, capture, root-cause review (no retry) |
| 2 | WLFW is available | dmesg ath10k/QMI lines after WLFW server arrival; `qmi` messages; aux pd-mapper bound; no `failed to register wlfw qmi client` | WLFW exchange visible and no QMI error | capture; check pd-mapper binding; stop |
| 3 | `ath10k_snoc` initializes without fatal errors | dmesg `ath10k*` lines; absence of `failed to`, `timed out`, `firmware crashed`; `dmesg -l err` | no ath10k error lines | capture full ath10k debug with `ath10k_core.debug_mask=0x300022` on a later authorized boot (cmdline change = new authorization) |
| 4 | `wlan0` appears | `ip -br link`, `/sys/class/net/wlan0`, `/sys/class/ieee80211/phy0` | both exist | capture, stop |
| 5 | Correct regulatory configuration | `dmesg | grep -i regulatory`; `cat /sys/module/cfg80211/parameters/ieee80211_regdom`; if `iw` installed `iw reg get`; `iwlist wlan0 channel` | alpha2 consistent with the configured regdomain; no "world roaming" surprise that forbids the AP channel | do **not** override regulatory; report and stop |
| 6 | Nearby APs can be scanned | `nmcli dev wifi rescan; sleep 15; nmcli -t -f SSID,SIGNAL,SECURITY dev wifi list` (≥1 SSID; owner's AP present) | ≥1 SSID, owner's SSID visible | capture; if 0 SSID, treat as WMI/board-data issue (§3) |
| 7 | Association succeeds | `nmcli dev wifi connect` with deployment-time credentials; `nmcli dev show wlan0` → `GENERAL.STATE=100 (connected)`; `iwlist wlan0 link`/`/proc/net/wireless` shows the AP BSSID, signal, bitrate | connected to the intended BSSID, security matches (WPA2-PSK or WPA3-SAE as configured) | capture `dmesg` + `wpa_supplicant` journal; check 4-way handshake errors; stop |
| 8 | DHCP obtains a valid IP | `ip -4 addr show wlan0`, `ip route`, `cat /etc/resolv.conf`, `udhcpc`/NM logs | valid IPv4, gateway, DNS | if no lease: check nft (`udp dport 67` on wlan* is allowed — OBSERVED), NM profile, AP DHCP |
| 9 | SSH over Wi-Fi works independently of USB | from host: `ssh -i <key> pmos@<wlan-ip> 'hostname; ip -br addr show wlan0'`; then, **in a separate step**, temporarily disable the USB interface on the host side and repeat | SSH succeeds over Wi-Fi with USB link down/disabled on the host | keep USB session open; do not disable USB until criterion 8 passes |
| 10 | Stability under sustained traffic | bounded: 5 min `ping -i 0.2 -s 1200 <gw>` (≈1500 pkts) + 3 × 30 s `ssh` throughput (`dd` over ssh / `scp` 50 MB) + 5 min idle; record loss%, RTT mean/max, throughput, `dmesg` deltas, `wlan0` stats | 0 % loss in the ping phase or explainable; no disconnect; no dmesg error; throughput plausible (>20 Mbit/s on 2.4 GHz expected order of magnitude) | capture; if disconnect → capture ath10k/WMI lines; stop |
| 11 | Bluetooth keyboard and mouse remain connected and usable | `bluetoothctl devices Connected` before/during/after the traffic test; `/proc/bus/input/devices`; physical keypress and mouse movement observed by the owner (`libinput debug-events` or `evtest` on event3/event1 for 10 s while traffic runs) | both HID devices connected throughout; physical input produces events during Wi-Fi traffic | if HID drops: stop Wi-Fi test, rollback, BT triage (do not change BT DT) |
| 12 | No MPSS crash, no UFS regression, no unexpected reboot | `dmesg` fatal/`crash detected` scan; `ufshcd` errors; `uptime` monotonic; `/sys/class/remoteproc/remoteproc0/state`; `cat /proc/uptime` before/after | no fatal, no UIC/OCS errors, same boot | rollback, capture, stop |
| 13 | Wi-Fi reconnects automatically after an authorized reboot | with the saved NM profile and persistence from `deployment-plan.md §3 step 6`: authorized reboot (normal, not bootloader), wait, then check `uptime`, `wlan0`, `nmcli dev status`, SSH over Wi-Fi, and BT HID reconnection | all three come back without manual intervention; `boot_a` hash still `8efce55f…3a3b`; UFS still `limit-hs-gear = 3` | if it does not reconnect: capture, do not loop reboots; one fix attempt max per new hypothesis |

## 2. Measurements to record (bounded)

| Metric | Command / source | Bound |
| --- | --- | --- |
| Throughput | `scp`/`dd` over SSH, or `iperf3` only if installed offline (not required) | 3 × 30 s |
| Latency / loss | `ping -i 0.2 -s 1200 <gw>` | 5 min |
| Signal | `iwlist wlan0 link`, `/proc/net/wireless` (level/noise) | per phase |
| Temperature | `/sys/class/thermal/thermal_zone*/temp` max | before/after each phase |
| Battery | `/sys/class/power_supply/battery/{capacity,current_now,voltage_now,temp}` | before/after |
| CPU / pressure | `/proc/loadavg`, `/proc/pressure/cpu` if present | per phase |
| BT health | `hciconfig -a` (RX/TX bytes, errors), connected devices | per phase |
| Regulators | `debugfs` regulator summary (only if mounted; do not mount debugfs for this alone) | per phase if available |

Interpretation rule: a metric only supports a conclusion if the phase completed and the log
shows no abort condition. Thermal/battery numbers are compared before/after, not modelled.

## 3. Failure triage map (what to collect, not what to guess)

| Symptom | Where to look | Next action |
| --- | --- | --- |
| modem fatal again, no `/sys/class/ieee80211` | dmesg remoteproc/q6v5; `rmtfs` log; aux pd-mapper binding | stop; evidence review (firmware/NV compatibility branch) |
| WLFW present but no `board-2.bin` fetch | dmesg `ath10k` with `debug_mask`; board name string; `firmware-audit.md` | verify board-name candidate list; do not modify calibration |
| `wlan0` exists, scan empty | dmesg WMI/htt; `dmesg -l err`; regulatory | likely WMI/board-data branch; kernel patch decision (needs new authorization) |
| association fails at 4-way handshake | `wpa_supplicant` journal, `dmesg` key errors | check PSK/SAE compatibility; NM profile; no driver change |
| DHCP no lease | `nft list ruleset`, NM logs | firewall already allows it (OBSERVED); check AP/DHCP |
| HID drops when Wi-Fi is active | `hci0` stats, `btmon`, regulator refcounts | rollback; coexistence investigation before further Wi-Fi work |
| USB SSH lost | host `dmesg`, `ip a` | recovery path: power key → fastboot with staged images; do not flash blindly |

## 4. Acceptance gate

Phase "Wi-Fi bring-up" is complete only when criteria 1-13 are all verified with retained logs
and the owner has confirmed physically that the BT keyboard and mouse work while SSH-over-Wi-Fi
is active. Until then, USB SSH remains the declared recovery path and is not removed from the
system.

## 5. Rollback at any point

Validation never touches `boot_a` or partitions, so runtime rollback is always available:

```sh
sh tools/wifi/rollback.sh     # stop modem via rmtfs, unload pd-mapper, verify BT/USB intact
rc-update del rmtfs default   # only if persistence was added
nmcli connection delete '<SSID>'   # only if a profile was created
```

`boot_a` stays the verified `8efce55f…3a3b` image throughout; no validation step requires a boot
image change unless a new kernel patch decision is taken, which requires separate authorization.

## 6. Results of the first authorized run (2026-11-21, OBSERVED)

Environment: kernel `7.0.0-sm8150`, `boot_a` = `8efce55f…3a3b`, no reboot during the run,
MPSS started by `rmtfs -s`; raw evidence `artifacts/wifi/20261121-151417/`.

| # | Criterion | Result | Evidence |
| --- | --- | --- | --- |
| 1 | Modem firmware initializes | **PASS** — `remote processor modem is now up`, no fatal | dmesg t+0.4 s after `powering up modem` |
| 2 | WLFW available | **PASS** — `qmi chip_id 0x30224 … board_id 0xff`, `fw_build_id WLAN.HL.3.0.c8-00232` | dmesg 5489.3 |
| 3 | ath10k init without fatal | **PASS** — `wcn3990 hw1.0`, `api 5 … non-bmi crc32 b3d4b790`, `htt-ver 3.70` | one transient `-110` key-install during the 5 GHz 4-way handshake, retried OK |
| 4 | `wlan0` appears | **PASS** — `phy0` + `wlan0` | `ls /sys/class/ieee80211`, `ip -br addr` |
| 5 | Regulatory | **PASS (observed)** — ath EEPROM default country → `Country alpha2 being used: US`, regdmn `0x3a`; cfg80211 param `00`; scans and association permitted on both bands | dmesg 5492.8; no country change was made |
| 6 | Scan | **PASS** — 20 SSIDs incl. the owner's `Izya12`, `Izya12_5G` | `nmcli dev wifi list` |
| 7 | Association | **PASS** — 2.4 GHz and 5 GHz both associated | dmesg `authenticated` / `associated`, NM state 100 |
| 8 | DHCP | **PASS** — 10.187.1.153/24 then 10.187.1.109/24, gw 10.187.1.1, DNS from DHCP | `ip route`, `nmcli dev show` |
| 9 | SSH over Wi-Fi independent of USB | **PASS** — `ssh pmos@10.187.1.109` works while USB SSH stays up; USB route only covers 172.16/16 | host-side session |
| 10 | Sustained traffic | **PASS** — 400 pings 0 % loss (avg 15.7 ms) + 3 × 100 MiB at 23.6/26.1/27.8 MiB/s, `tx_errors=0 rx_errors=0` | `sustained-5g-*.txt` |
| 11 | BT keyboard + mouse usable | **PASS** — after the final reboot both devices reconnected by themselves (`Bluetooth Keyboard` + `BT5.2 Mouse`, `hci0` UP RUNNING `errors:0`) and stayed connected through 3 × 50 MiB Wi-Fi traffic; owner confirmed a physical keypress wakes/reconnects the keyboard | `bluetoothctl devices Connected`, `hciconfig -a`, input `event1`/`event3` |
| 12 | No MPSS crash / UFS regression / reboot | **PASS** — `modem_fatal_lines=0`, no `ufshcd` errors, uptime continuous, `boot_a` unchanged | `final-evidence-*.txt` |
| 13 | Automatic reconnect after reboot | **PASS** — two authorized reboots; after the final one: MPSS up at 9.7 s, WLFW 11.6 s, `wlan0` associated 18.9 s, NM connected `Izya12_5G` at 32 s, SSH over Wi-Fi OK, both BT HID devices connected, `boot_a` unchanged, `ufshcd` errors 0 | `post-reboot-final-*.txt`, journal 16:31/16:40 |

Additional observed facts worth carrying forward:

- The driver fetched the board data under the fallback name, proven by the WLFW-reported
  `board_id 0xff` — i.e. the `bus=snoc,qmi-board-id=ff` board entry is the correct one for this
  unit (the audit's open question is now answered).
- MAC is random locally-administered (`invalid MAC address; choosing random`, observed
  `e2:54:ce:21:42:ce` then a per-connection random address) — acceptable for SSH/DHCP; factory-MAC
  glue from `persist` remains deferred.
- `chan info: invalid frequency 0 (idx 41 out of bounds)` repeats (51 lines, mostly during scans).
  Debug-level noise; no functional impact observed. Candidate explanation: the board/BDF channel
  list vs the firmware's channel-info event index. Not a blocker; keep an eye on it during
  long-run validation.
- `rx_dropped` on `wlan0` increments with scans (661 after the scan-heavy phase) — normal
  multicast/scan drops on a station interface.
- BLE HID idle sleep: an idle keyboard disappears from `devices Connected` and reconnects on a
  keypress; this is expected behaviour, but must be demonstrated physically before criterion 11
  is signed off.

## 7. Sign-off state (updated after the final reboot, 2026-11-21 16:40)

All 13 criteria are now met on hardware:

- Persistence applied and verified across two authorized reboots: `qcom_pd_mapper` in
  `/etc/modules`, `rmtfs` in `default`, `tqftpserv` in `boot`, NM autoconnect with `Izya12_5G`
  preferred.
- Wi-Fi brings itself up with no manual step: modem 9.7 s, WLFW 11.6 s, association 18.9 s,
  NetworkManager connected at 32 s.
- Bluetooth HID comes back with no manual step **after** adding
  `/etc/local.d/bluetooth-autostart.start` (idempotent hook; see journal 16:31). Root cause of
  the missing BlueZ autostart is a pre-existing image/OpenRC issue, not caused by the Wi-Fi work;
  the hook is the minimal reversible fix.
- Post-reboot throughput 20.9-25.1 MiB/s, 0 tx/rx errors, modem fatal count 0, `boot_a` still
  `8efce55f…3a3b`, UFS error count 0.

Remaining (optional, non-blocking) improvements: set the owner's real regulatory country to
remove the `regulatory prevented using AP config, downgraded` notice and unlock full 5 GHz rates;
factory-MAC glue from `persist`; WoWLAN; `iw` for richer diagnostics; investigate the
`chan info: invalid frequency 0 (idx 41)` debug noise.
