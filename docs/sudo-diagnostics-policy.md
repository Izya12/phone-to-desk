# Restricted passwordless sudo for agent diagnostics (prepared, NOT installed)

Date: 2026-11-22. Status: **prepared and reviewed offline; INSTALLED by the
owner on 2026-11-22 15:41 local (10:41Z) after explicit authorization**, then
verified read-only (see §11). The preparation itself did not modify the phone
(evidence: `artifacts/m2-preflight/device-unmodified-20261122.txt`).

Goal: remove repeated interactive sudo prompts for a single, well-bounded
read-only diagnostic operation (pstore/ramoops capture) using least privilege.
No `NOPASSWD: ALL`, no password is requested/stored/logged by any script, and
the helper cannot run a shell or accept arguments.

---

## 1. Current privilege analysis (OBSERVED, read-only)

| Fact | Value |
|---|---|
| Agent user | `pmos` (uid 10000), groups `wheel netdev plugdev pmos` |
| Active sudo | **sudo-rs 0.2.15** (`/usr/bin/sudo`, `/usr/bin/visudo`, setuid root) — packages `sudo-rs-0.2.15-r0`, `postmarketos-base-sudo-rs-79-r0`; classic sudo is not installed |
| `/etc/sudoers` | `-r--r----- root:root 503 B`; owned by `postmarketos-base-sudo-rs`; its upstream pmOS template contains `root ALL=(ALL) ALL`, `%wheel ALL=(ALL) ALL`, `Defaults pwfeedback`, and **`@includedir /etc/sudoers.d`** |
| `/etc/sudoers.d` | `drwxr-xr-x root:root`, currently **empty** |
| Password behaviour | `sudo -n` → `interactive authentication is required`; every diagnostic read of pstore/debugfs requires an interactive password |
| Helper target dirs | `/usr/local/sbin` **absent**; `/usr/local` and `/usr` are `root:root 0755`; rootfs is ext4 rw (`/dev/loop0p2`) |
| sudo-rs sudoers support (docs + container test) | `@includedir`, `NOPASSWD`, and the special argument `""` ("no command-line arguments") are supported; `visudo -c -f` and `-c` work |

Root-only recurring diagnostics (readability checked as `pmos`):

| Operation | Target | State as pmos |
|---|---|---|
| **pstore/ramoops records** (priority) | `/sys/fs/pstore` | `drwxr-x--- root:root` → **denied** |
| previous-boot kernel log | `/var/log/dmesg` | `-rw-r----- root:root` → denied |
| DRM/DSI/DP, i2c, regulator debugfs | `/sys/kernel/debug` | `drwx------ root:root` → denied |
| boot partition read-back (`boot_a`) | `/dev/disk/by-partlabel/boot_a` → `/dev/sde11` | `brw-rw---- root:disk`, pmos not in `disk` → denied |
| arbitrary file read, root shell, package/service management | — | denied by design; **not requested** |

Already readable without root (no helper needed): `dmesg` (restrict=0),
`/dev/kmsg`, `/sys/class/drm/*`, `/sys/class/thermal/*`,
`/sys/class/power_supply/*`, `/sys/block/*`, `/proc/modules`, `/proc/cmdline`.

---

## 2. Restricted helper — `/usr/local/sbin/pstore-export-ro`

Source (reviewed): `tools/m2/pstore-export-ro` — 3156 B, SHA-256
`c347e53baf4adf091bf3aef96e6ea0a5d1e3f23aeab8e732fbc087a7346d188c`.
Installed root:root **0755**.

Properties:

* **No arguments.** `$#` must be 0, otherwise exit 2. Nothing from the caller is
  used (no argv, no stdin, no environment beyond a fixed `PATH`/`LC_ALL`).
* **Read boundary:** reads only `/sys/fs/pstore` (record bytes + `stat` metadata
  of those files) and the wall clock. No `/proc`, no `/var`, no block devices,
  no network.
* **Never clears records:** it only opens files for reading (`wc`, `sha256sum`,
  `base64`, `stat`); no unlink/truncate/write to pstore. Reading pstore files
  does not clear them.
* **No writes at all:** stdout only; no temp files, no logs, no configuration,
  no mounts, no kernel settings.
* **Deterministic, safe output:** line-oriented `PSTORE-EXPORT-RO v1` archive:
  per-record header with `name`, `size` (actual bytes read), `mode`, `mtime`,
  SHA-256, then the exact record bytes as base64, then an end marker; totals and
  a final end marker. Every record is reproducible byte-exactly.
* **Root-owned implementation:** installed from an embedded copy inside a
  root-only temp dir, hash-verified, never executed from a pmos-writable path;
  fixed `/bin/*` absolute tool paths; `set -f` (no globbing), `cd /`.
* **Defensive enumeration:** names must match `[A-Za-z0-9._-]`; symlinks and
  non-regular files are reported and skipped (kernel pstore names always match).
* **No secrets by construction:** it reads no credentials or unrelated files.
  Crash records can contain kernel log text (paths, usernames, MACs, possibly
  command lines) — treat the capture as private project evidence.

The helper is accompanied by a host-side verifier
(`tools/m2/verify-pstore-capture.py`) that decodes every base64 block and
recomputes size and SHA-256, and can extract the decoded records byte-exactly.

---

## 3. Restricted sudoers policy

File (reviewed): `tools/m2/sudoers/90-pmos-agent-diagnostics` — 831 B,
SHA-256 `86f9a8d3950db0eba3653c10a1ca7fa0029a728d79ece66bb09662d51ec908b8`.
Installed `/etc/sudoers.d/90-pmos-agent-diagnostics` root:root **0440**.

```
pmos ALL=(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""
```

* One command, one user, one host, one runas target.
* The trailing `""` is the sudo/sudo-rs marker for **no arguments**; any
  argument is denied.
* No wildcards, directories, `%group` aliases, shell/interpreter, package
  manager, service manager, editor, `sudoedit`, or filesystem-changing command
  is present. Nothing can be chained through this entry.
* The drop-in filename has no `.` and does not end in `~`, so sudo-rs parses it
  under `@includedir /etc/sudoers.d`.

Syntax and behaviour were verified in an **arm64 Alpine container with the same
sudo-rs 0.2.15**, reproducing the pmOS `/etc/sudoers` template (evidence:
`artifacts/m2-preflight/container-test/`, `container-install-output.txt`):

| Check | Result |
|---|---|
| `visudo -c -f /etc/sudoers.d/90-pmos-agent-diagnostics` | `parsed OK` (rc 0) |
| `visudo -c` (whole configuration) | `parsed OK` (rc 0) |
| `sudo -n /usr/local/sbin/pstore-export-ro` as pmos, no tty | **executes**, expected header `PSTORE-EXPORT-RO v1` |
| `sudo -n … /pstore-export-ro extra` | denied: *"I'm sorry pmos. I'm afraid I can't do that"* |
| `sudo -n /bin/sh -c id` | denied |
| `sudo -n /bin/cat /etc/shadow` | denied |
| `sudo -n -l` as pmos | exactly `(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""` |
| identical re-run of installer | succeeds (idempotent, same hashes) |
| uninstaller | removes both files, `visudo -c` OK, grant gone |

End-to-end capture test with fake binary records (NUL bytes, 8 KiB random,
empty file, space-containing name, malicious symlink) produced a capture whose
every record decoded **byte-identically** with matching SHA-256
(`verify-pstore-capture.py`: `PASS`, extraction hashes equal).

---

## 4. Installer / deployment procedure (owner-authorized, interactive)

Artifacts: `tools/m2/install-pstore-helper.sh` (self-contained generated
installer, 11 152 B, SHA-256
`6494f74702cc7f44784fabb22f8187c6df1ddcb1022bfcf5629361bfe5f2207c`),
`tools/m2/install-pstore-helper.ps1` (host wrapper), generator
`tools/m2/build-installer.py`.

Preconditions:

1. Owner physically present and has authorized the installation.
2. No flash/reboot in progress; no other automation session on the phone.
3. Rootfs writable (it is) and `/etc/sudoers` contains
   `@includedir /etc/sudoers.d` (the installer checks and refuses otherwise).
4. Owner is ready to type the sudo password once, interactively.

Procedure (owner runs in their own terminal):

```powershell
cd C:\AI\phone-to-desk
powershell -ExecutionPolicy Bypass -File tools\m2\install-pstore-helper.ps1
```

The wrapper: verifies all three artifact hashes, shows current SSH peers,
stages the installer to `/tmp/m2-install-<stamp>.sh` via scp, compares the
device-side staged SHA-256 with the local one, runs `sudo sh <staged>` through
`ssh -t` (the password is typed only into that TTY and is never read, stored or
logged by the scripts), saves the transcript to
`artifacts/m2-validation/install-pstore-helper-<stamp>.log`, and removes the
staged file.

The installer itself (as root) then: decodes embedded helper/drop-in into
`/root/.m2-install.$$` (0700), verifies their hashes, checks the includedir,
refuses to overwrite different files, creates `/usr/local/sbin` root:root 0755
and asserts `/usr`, `/usr/local`, `/usr/local/sbin` are root:root and not
world-writable, installs 0755/0440, runs `visudo -c -f` + `visudo -c`, runs the
positive and three negative functional tests as `pmos`, prints the resulting
`sudo -n -l`, and **rolls back on any failure**.

Expected success line: `[install] SUCCESS: restricted pstore helper installed and validated.`
Expected audit line: `(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""`.

---

## 5. Post-install verification and first capture

```powershell
# 1) list the granted command (should be exactly the helper with "")
ssh -i .sshwork\id_ed25519 ... pmos@10.187.1.109 "sudo -n -l"

# 2) capture + verify (read-only, no password)
powershell -ExecutionPolicy Bypass -File tools\m2\collect-pstore.ps1
```

`collect-pstore.ps1` runs `sudo -n /usr/local/sbin/pstore-export-ro`, saves
`artifacts/m2-validation/pstore-<stamp>.txt`, and verifies every record with
`tools/m2/verify-pstore-capture.py` (size + SHA-256 + totals; decoded records
extracted byte-exactly to `pstore-<stamp>-records/`). Expected: `VERIFY PASS`.

Manual variant:

```bash
sudo -n /usr/local/sbin/pstore-export-ro > pstore-capture.txt
```

---

## 6. Rollback

Owner-run, interactive (removes only our two files; `sudoers.d` itself stays):

```powershell
# stage uninstaller the same way as the installer (hash-verified), then:
ssh -t -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes ^
    -o UserKnownHostsFile=.sshwork\known_hosts.displayport pmos@10.187.1.109 ^
    "sudo sh /tmp/uninstall-pstore-helper.sh"
```

Or directly as root on the device:

```sh
rm -f /etc/sudoers.d/90-pmos-agent-diagnostics /usr/local/sbin/pstore-export-ro
visudo -c
```

The uninstaller verifies with `visudo -c` and proves the grant is gone
(`sudo -n …` must fail). The installer is idempotent, so re-installation uses
the same procedure. Nothing else on the device is changed; no backup of other
configuration is needed.

---

## 7. Risks and limitations

1. **sudo-rs is a reimplementation.** 0.2.15 supports the tested subset; the
   policy was validated with the same implementation in a container. Still, it
   is younger than classic sudo: keep the policy minimal and re-run
   `visudo -c` + negative tests after any sudo-rs upgrade.
2. **Staged installer + interactive password.** The installer is staged in
   `/tmp` (pmos-writable) and then run as root; a hostile pmos process could in
   theory race the staged file. Mitigations: unique name, device-side hash
   compared with the host copy, run immediately, no other sessions, and the
   installer verifies the embedded content hashes itself before installing.
   Residual risk is accepted for an owner-supervised one-time install on a
   single-user diagnostic device; do it when no other pmos activity is running.
3. **Crash records may be sensitive** (kernel log text: paths, usernames, MAC
   addresses, potentially command lines). Keep captures private; do not paste
   them into public issues.
4. **No persistent audit log right now:** sudo logs go to syslog, but
   `logbookd` is crashed and no journald exists, so audit-log persistence is
   not guaranteed. The policy file hash + installer transcript + signed capture
   are the audit trail. (Fixing logbookd is separate work.)
5. **Granted principal = pmos:** anyone with pmos access can read pstore records
   without a password. That is the intended trade-off; it does not grant root.
6. **No root shell / arbitrary command:** the negative tests in the installer
   fail closed and roll back the whole installation if any over-broad case
   succeeds.

---

## 8. Future expansion — proposal only (needs separate owner approval)

Each candidate: one purpose, fixed path(s), no arguments, root-owned, read-only,
same sudoers pattern (`""`), auditable output, installer-style negative tests.

| Proposed helper | Purpose | Boundary | Why it helps |
|---|---|---|---|
| `/usr/local/sbin/boot-a-hash-ro` | SHA-256 of the `boot_a` partition | fixed device `boot_a` only, read-only open, fixed 100 663 296 B range, prints size+hash | verify flash read-back post-GATE A without git-bash root hacks |
| `/usr/local/sbin/dmesg-export-ro` | export previous/current kernel log | `/var/log/dmesg` + one `dmesg` snapshot, read-only, hashed | forensics after a reset when pstore is empty |
| `/usr/local/sbin/drm-debug-export-ro` | fixed DRM/DSI/DP debug state | fixed files under `/sys/kernel/debug/dri/0/` and `/sys/class/drm`, read-only | attribute display freezes/commit races |
| `/usr/local/sbin/ufs-health-export-ro` | UFS error/health counters | fixed `/sys/class/scsi_host/host0/*` + `/sys/block/sda/device/*` read-only | catch storage instability early |

Not implemented; each requires an explicit owner decision and the same
review/install/rollback process.

---

## 9. M2 continuity (after separate approval + install)

1. Install the helper (this document §4) — **separate authorization**.
2. Collect the pending pstore records (`tools/m2/collect-pstore.ps1`), verify
   byte-exact hashes, store privately under `artifacts/m2-validation/`.
3. Re-run the M2 GATE-A preflight (`tools/m2/preflight-gate.ps1`) — all checks
   must pass under the revised ≥ 60 % battery policy.
4. **Passwordless sudo is NOT flash authorization.** GATE A (single `boot_a`
   flash) and GATE B (reboot) still require separate explicit owner approvals;
   rollback images and slot-B protection are unchanged.

---

## 11. Installation result (OBSERVED, 2026-11-22 15:41 local)

Owner ran `powershell -ExecutionPolicy Bypass -File tools\m2\install-pstore-helper.ps1`
with their own interactive password (never handled by scripts). Installer output
(transcript: `artifacts/m2-validation/install-pstore-helper-20261122-154128.log`):

* `embedded content hashes verified`; `/etc/sudoers includes /etc/sudoers.d`.
* `/usr/local/sbin/pstore-export-ro` = `755 root root` 3156 B,
  SHA-256 `c347e53b…d188c`; `/etc/sudoers.d/90-pmos-agent-diagnostics` =
  `440 root root` 831 B; `/usr`, `/usr/local`, `/usr/local/sbin` all
  `root:root 0755`.
* `visudo -c -f` and `visudo -c` → `parsed OK`.
* functional testing passed; `sudo -n -l` for pmos:
  `(ALL) ALL` (pre-existing `%wheel ALL=(ALL) ALL`, still **password-gated** —
  verified: `sudo -n /bin/true` fails) plus
  `(root) NOPASSWD: /usr/local/sbin/pstore-export-ro ""`.
* Independent read-only re-verification:
  `artifacts/m2-validation/helper-install-verify-20261122.txt` — helper hash
  matches, positive capture works, and `sudo -n` for an argument, a shell,
  `cat /etc/shadow` and `ls /root` are all denied (rc=1).
* Staged `/tmp/m2-install-*.sh` files removed.

Host wrapper bug found and fixed afterwards: `ssh -t` writes a normal
"Connection to … closed" line to stderr, which PowerShell 5.1 under
`$ErrorActionPreference=Stop` turned into a terminating NativeCommandError
after the successful install (the install itself had completed; only wrapper
cleanup/reporting aborted). The wrapper now runs native commands with
`Continue`, judges them by exit code, and always removes the staged file in a
`finally` block (`install-pstore-helper.ps1`, syntax-checked).

**pstore result (OBSERVED):** the first authorized capture
(`artifacts/m2-validation/pstore-20261122-154229.txt`) contains
`TOTAL_FILES 0` / `TOTAL_BYTES 0`; the verifier reports `VERIFY PASS` on an
empty archive. The ramoops backend is registered (4 MiB, record/console 0x40000,
pmsg 0x200000) but holds **no records**, so no pre-reset console/dmesg record is
available for the display-freeze incident. The capture was read-only; nothing
was cleared.

## 10. Evidence index

* `artifacts/m2-preflight/privilege-analysis-20261122.txt` — sudo/sudoers/tooling facts.
* `artifacts/m2-preflight/sudo-detail-20261122.txt` — active sudo-rs binary/package evidence.
* `artifacts/m2-preflight/device-unmodified-20261122.txt` — live phone unchanged.
* `artifacts/m2-preflight/container-test/`, `container-test-output.txt`,
  `container-install-output.txt` — sudo-rs 0.2.15 syntax + behaviour tests,
  installer/uninstaller transcripts, fake-record capture, hashes.
* Sources: `tools/m2/pstore-export-ro`,
  `tools/m2/sudoers/90-pmos-agent-diagnostics`,
  `tools/m2/build-installer.py`, `tools/m2/install-pstore-helper.sh`,
  `tools/m2/install-pstore-helper.ps1`, `tools/m2/uninstall-pstore-helper.sh`,
  `tools/m2/collect-pstore.ps1`, `tools/m2/verify-pstore-capture.py`.
