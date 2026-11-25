# GM1901 Wayland rotation comparison

Prepared 2026-11-24. The controlled variable is the compositor path. Sway
with Pixman provides a live output transform over DRM/KMS on the existing
M2 build. Keep the kernel, DTB, outputs, dock, LG mode and orientation at
the start of the trial the same as the recorded XFCE failure. The native
DRM seat is required for this comparison. [Source review](dsi-rotation-source-review.md) ·
[Sway output control](https://github.com/swaywm/sway/blob/1.12/sway/sway-output.5.scd)

## Verified preflight

- **OBSERVED, 09:52Z:** verified GM1901 on slot A, Nura edge and M2
  `7.0.0-sm8150-panel #5`, boot `ce50fa86…`, battery 87%, XFCE on tty1.
  USB SSH and Wi-Fi SSH both reachable in that configuration. The PC
  occupied the USB-C port and DP was disconnected. Verify Wi-Fi again
  with the known LG attached before the display trial.
- `/dev/dri/card0`, `/dev/dri/renderD128`, `loginctl`, mounted tracefs and
  BusyBox `timeout -k` were present. A render node alone establishes no
  hardware acceleration.
- Sway, Foot, Phoc and Weston were absent. `apk add --simulate
  sway=1.12-r0 foot=1.28.0-r0` returned 0 and listed 16 new packages,
  including wlroots 0.20.2 and libseat 0.9.3. The simulation listed no
  kernel package or upgrade of an existing package. The live
  `deviceinfo_flash_kernel_on_update` value was `false`. Package
  availability and solver output must be rechecked immediately before
  installation.
- Slot A was recently marked unbootable. The owner restored it without
  reflashing, and the M2 boot was verified. The reason for the slot
  flag change remains open. [Recovery record](../bringup-journal.md#2026-11-24-1433-local-0933z--owner-returned-the-device-to-slot-a)

## Owner-run stages

Each stage has its own result. Stage 4 is a separate hardware decision after
the baseline and instrumentation checks.

**Stage 1 PASS, 11:02–11:03Z.** The owner installed the reviewed 16
packages. USB SSH verified Sway 1.12, Foot 1.28.0, wlroots 0.20.2 and
libseat linked against elogind. The original device package
`device-oneplus-guacamoleb-1-r1` is still installed, and
`deviceinfo_flash_kernel_on_update` remains `false`. M2 boot ID
`ce50fa86…` and XFCE remained active. Wi-Fi SSH also responded, with
DP disconnected because the PC cable occupied the port.

The configuration and trace collector are staged at
`/tmp/gm1901-wayland.cBMnpL` and were individually SHA-256 verified.
The installed Sway accepted the configuration. A smoke test in a private
runtime directory used the headless backend and the Pixman renderer.
`HEADLESS-1` accepted normal → 90° → normal using Sway IPC. Sway exited
after the test. This verifies userspace startup, config and IPC. Native
DRM, physical DSI/DP and the hardware rotation remain to be verified.

**Stage 2 blocked at display preflight, 11:11Z.** The owner attached the
dock and reported a visible phone display and black LG. Wi-Fi SSH worked
on the unchanged slot-A boot. DSI and DP were connected/enabled, while
DP EDID was zero bytes and modes topped out at 1024×768. The kernel
reported `failed to get DP sink modes, rc=0` during the attach. Dock USB
IDs were `1a86:809d` and `1a86:5394`, and the phone was data host and
power sink. This is an XFCE/M2 baseline observation before starting Sway.
The checksum-verified LG EDID is staged as
`/tmp/gm1901-wayland.cBMnpL/lg-hdr-wfhd-edid.bin` for potential owner-run,
runtime-only recovery. No EDID override was applied.

**Dock power removed, 11:14Z.** After the HDMI reconnect, the owner
reported that the monitor disappeared. With the dock's external power
disconnected the LG showed an image again. On the same M2 boot, Wi-Fi SSH
reported `DP-1` connected/enabled, zero EDID bytes and fallback modes up
to 1024×768. The active XFCE profile recorded 640×480 at 59.94 Hz with
rotation 0. The phone was discharging at 95%. The power change recovered
fallback video in this instance. Native mode discovery and the Sway DRM
baseline are still pending.

**EDID override and RandR refresh, 11:35Z.** The owner applied the
runtime override with the archived LG EDID. DRM exposed the matching
256-byte EDID and listed 2560×1080. The running Xorg initially retained
five fallback modes, with 640×480 at 59.94 Hz active. A single
`XRRGetScreenResources` request refreshed the cached RandR resources to
34 DP modes, including 2560×1080 at 59.978, 74.991 and 50 Hz. The request
left both active modes unchanged. The owner still needs to select and
visually confirm 2560×1080 at 59.978 Hz with rotation 0 on both outputs
before the native Sway baseline. The EDID remains an override.

**Stage 2 paused, 11:37Z.** XFCE Extend caused visible flicker on both
panels at rotation 0. The kernel recorded the same display SMMU fault
signature seen during 90° rotation and subsequent DPU frame timeouts.
Sway had not started. Restore the single-panel control and verify that
the allowlisted trace is live before any dual-output native Sway
startup. Use a new capture for the transform itself.
[Failure evidence](dsi-rotation-source-review.md#unrotated-xfce-extend-failure)

1. **Package installation.** Rerun the exact simulation from the preflight.
   If it still matches the reviewed transaction, the proposed owner command is
   `sudo apk add sway=1.12-r0 foot=1.28.0-r0`. Verify installed versions
   and `sway --validate --config <test-config>`. Keep the existing tty1
   autostart and service settings.
2. **Single-panel recovery and instrumentation.** Confirm a stable
   picture on the phone with the dock disconnected. Use the staged
   [trace collector](../../tools/m2/capture-rotation-trace.sh) for the
   owner terminal. Run `sudo sh <collector> check` against the current
   boot. A separately authorized `sudo sh <collector> capture 45` uses
   a fresh tracefs instance and the eleven checked events. Collect its
   output directly on the PC through an independent SSH pipeline, with
   dmesg and heartbeat in parallel. Verify `TRACE_READY` and useful
   scanout and commit events under a normal, unrotated desktop update.
   The collector stops after the selected window and removes its instance
   on normal exit. If the phone hard hangs, the host retains only records
   that arrived before the loss of SSH.
3. **Sway baseline.** Use an owner-controlled local tty2 session on seat0
   with the trace recording before the two-output modeset. Attach the
   known monitor with valid EDID and open the independent Wi-Fi SSH
   channel. Start the [separate configuration](../../tools/m2/sway-rotation-test.conf)
   as the local user using
   `LIBSEAT_BACKEND=logind WLR_BACKENDS=drm,libinput WLR_RENDERER=pixman WLR_DRM_DEVICES=/dev/dri/card0 sway --debug --config <test-config>`.
   Confirm Pixman and the native DRM backend from startup output. Inspect
   `swaymsg -t get_outputs` from Foot in that session. Require a visible
   changing test pattern or terminal on each screen, DSI 1080×2340 at
   scale 1, LG 2560×1080 at about 59.98 Hz, both transforms normal, and
   responsive input. If seat acquisition, rendering or either output
   fails, end the baseline stage and retain the log.
4. **One live transform.** After separate authorization, start a fresh
   capture and have the owner apply only
   `swaymsg 'output DSI-1 transform 90'`. Record whether both panels
   continue updating and whether SSH is reachable. Verify from
   `swaymsg -t get_outputs` that DSI became 90° and LG kept its mode and
   transform. If stable, return DSI to normal through the same IPC
   interface, then exit Sway and return to tty1. On freeze or loss of
   the independent channel, stop and preserve the trace. The owner
   handles recovery through the existing slot-A path.

## Validation boundary

The exact event set, duration guard and command-line guard passed host
checks. The phone's shell parsed the collector using `sh -n` without
executing it. The owner performed package installation and the headless
check passed. Privileged tracefs preflight, native DRM startup and the
physical transform are pending.
