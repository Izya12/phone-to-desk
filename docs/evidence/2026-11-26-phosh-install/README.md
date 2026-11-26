# 2026-11-26 — Phosh install execution evidence

Owner request: install Phosh with all components for comfortable work.
Plan and result: [docs/phosh-install-plan.md](../../phosh-install-plan.md).

Status: **EXECUTED** — Phosh is the active session; SXMO kept as fallback.
Install ran on the validated M2 `boot_a` kernel `7.0.0-sm8150-panel #6`.
`boot_a` was never written (fingerprint `0e064b96…aa20c6` before and after all
runs).

## Directory contents

| Path | What it is |
|---|---|
| `install-interrupted-run/` | First attempt (2026-11-26T08:41:19Z). The device rebooted during `apk add` at ~step 353/440; apk rolled back (db stayed at 843 packages). Has `boot-a-before.sha256`, pre-state lists and the truncated log (last line `(353/440) Installing uim`). |
| `install-committed-run/` | Second attempt (08:46:47Z). Committed 1274 packages (2492.2 MiB) but exited 1 on the `usr/share/applications/mimeapps.list` conflict with `sxmo-utils`. Has before/after package lists, world lists, `boot_a` before/after fingerprints. |
| `install-restart-run/` | Final run (08:50:24Z) with display-manager restart. Exit 0; `phosh`/`phoc` running; `boot_a` unchanged. |
| `phosh-1.png` | Screenshot of the internal DSI panel via `grim` at 09:04 UTC: Phosh lock screen (1080×2340), sha256 `b1fbd92666af565062e00d172ae98b33fb993adc954e5cafc43e8d8bc3731e7d`. |
| `phosh-passcode.png` | The numeric "Enter Passcode" keypad after the swipe-up (owner's report), sha256 `1b2e1dcc79aa77fdee5347241c50a46b862e41d51394415d136dcaa7b3411d0d`. |
| `phosh-desktop.png` | Unlocked Phosh app grid (Search apps, Calls/Chatty/Contacts, Calculator, Calendar, Clocks, Console, Disks, Document Viewer, Files, Image Viewer, Passwords, Settings, Software, Text Editor, Weather), 09:26 UTC. |
| `osk4.png` | On-screen keyboard (Stevia) working in `gnome-text-editor` — proves the OSK stack is functional; the lockscreen keyboard button is the remaining defect. |
| `uinput-test.png` | Diagnostic `/dev/uinput` keyboard injection into `foot` (`echo uiok`), used to probe the lockscreen; typing works into the session.

## Key observed facts

* Package count 843 → 1274; bluez 5.87 → 5.88; dbus 1.16.4-r0 → r1;
  `polkit`/`polkit-noelogind-libs` replaced by `polkit-elogind`(+libs).
* Session wiring: `~/.session-mode=phosh`, `~/.profile` has the `phosh)` case,
  `~/.phosh-session` → `phosh-session`; tinydm session `phosh.desktop`;
  greetd installed but not in the default runlevel.
* Session restart into Phosh at 08:50; lock screen rendered; `grim` capture
  succeeds (DPMS on, connector enabled, backlight 1023).
* Deviations: ~65 s lock-screen blanking (mitigated with
  `idle-delay 0`), gnome-session non-systemd warnings (benign), first-attempt
  reboot cause unexplained/untested (no panic line in pstore).
* Subsystem state on this M2 kernel (not a Phosh issue): no modem
  (`mmcli -L`), no ALSA card (`/proc/asound/cards` empty) — audio/telephony
  need the subsystem candidate kernel; Bluetooth `hci0` and Wi-Fi work.

## Device-side artifacts

`/home/pmos/phosh-install/<UTC-stamp>/` holds the same run directories plus
`install-phosh.sh` copies; `/home/pmos/install-phosh.sh` and
`/home/pmos/phosh-rollback.sh` are staged for the owner.
