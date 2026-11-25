# Boot-deployment safety policy — GM1901 / postmarketOS (investigation, 2026-11-21)

Status: **Phase 1 APPLIED 2026-11-21 17:27 UTC; Phase 2 controlled package-update
test PASSED 2026-11-21 17:31 UTC.** A single `apk fix postmarketos-mkinitfs`
transaction ran the mkinitfs trigger and boot-deploy with the Stage A DTB, and
boot-deploy performed **no boot-partition write** (`boot_a` and `boot_b` hashes
unchanged). See §7 (Phase 1 state) and §7.1 (Phase 2 result).

Goal: make ordinary package installation/upgrade unable to silently flash
`boot_a` or `boot_b`, preserve the verified Stage A Device Tree across kernel
package updates, and allow kernel/DT updates to be built and staged offline until
an explicitly authorised deployment.

## 1. Verified automatic-flash chain (OBSERVED, installed versions)

Installed versions on the device: `apk-tools 3.0.10-r1`,
`postmarketos-mkinitfs 2.12.2-r0`, `boot-deploy 0.25.0-r0`.

```
apk add/upgrade
  └─ trigger "postmarketos-mkinitfs" (package script; /lib/apk/db/scripts.tar.gz)
       └─ mkinitfs                      (trigger body: plain "mkinitfs")
            └─ /usr/share/mkinitfs-triggers/boot-deploy  (marker file)
                 └─ /usr/bin/boot-deploy
                      ├─ source_deviceinfo  (/usr/share/misc/source_deviceinfo)
                      ├─ append_or_copy_dtb (find_dtb: /boot/dtbs*/<deviceinfo_dtb>.dtb)
                      ├─ create_bootimg, copy files into /boot
                      └─ flash_updated_boot_parts
                           └─ vendor_flash_android_bootimg
                                ├─ ab_get_slot()      -> grep androidboot.slot_suffix=/proc/cmdline
                                ├─ findfs PARTLABEL=boot$suffix
                                └─ dd if=boot.img of=$partition bs=1M
```

Key code facts (installed `boot-deploy-functions.sh`, v0.25.0-r0):

* The flash gate is the **first line** of `flash_updated_boot_parts`:
  `[ "${deviceinfo_flash_kernel_on_update}" = "true" ] || return 0`
  (line 960). With the flag not `true`, the function returns before any
  `findfs`/`dd`; no boot partition is written.
* `ab_get_slot()` derives the target slot from the running kernel command line;
  with the current `androidboot.slot_suffix=_a` it targets `boot_a` only.
* `source_deviceinfo()` sources `/usr/share/misc/source_deviceinfo`, which in turn
  sources `/usr/share/deviceinfo/deviceinfo` **and then `/etc/deviceinfo`**.
  `/etc/deviceinfo` is therefore a supported override file (currently absent).
* `mkinitfs` has a supported option `-no-bootdeploy` ("Disable running
  'boot-deploy' after generating archives") for controlled manual runs.
* `boot-deploy` has `-c <local_deviceinfo>` and `-d/-o/-i` work-dir options; no
  `--no-flash` flag exists in this version.

### 1.1 Trigger vs APK hook order (from apk-tools v3.0.10 source)

`src/commit.c` (tag `v3.0.10`, gitlab.alpinelinux.org/alpine/apk-tools):

| Order | Operation | Source line |
|---|---|---|
| 1 | `run_commit_hooks(db, PRE_COMMIT_HOOK)` — before anything is written | 476 |
| 2 | package installation loop (`apk_db_install_pkg`: files + package scripts) | ~480-500 |
| 3 | `run_triggers(db, changeset)` — **mkinitfs → boot-deploy → possible `dd`** | 504 |
| 4 | `run_commit_hooks(db, POST_COMMIT_HOOK)` — after all changes | 509 |

`apk(8)` documents `/etc/apk/commit_hooks.d/*` and `/lib/apk/commit_hooks.d/*`:
pre-commit hooks run "before anything has been written to the filesystem" and
can abort the commit by failing; post-commit hooks run "after all the changes
have been committed". `--commit-hooks[=BOOL]` / `--scripts[=BOOL]` can disable
hook/script execution for a transaction.

**Conclusion:** a post-commit verification hook is too late — boot-deploy has
already run as a trigger before it. A pre-commit hook could abort the whole
package transaction, which is not a usable way to "install but not flash".
The only supported control point that runs *inside* boot-deploy before the `dd`
is the deviceinfo flag.

## 2. Recommended mechanism (verified in isolation)

Two independent, supported settings in the non-package override file
`/etc/deviceinfo`:

```sh
# Never flash a boot partition automatically (boot-deploy returns before any dd)
deviceinfo_flash_kernel_on_update="false"
# Always build with the verified Stage A DTB from a non-package path
deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"
```

plus the protected DTB copy:

```
/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb   # SHA-256 e23b31e0… (verified Stage A DTB)
```

Why this is durable:

* `find_dtb()` resolves `/boot -path "/boot/dtbs*/qcom/…"`; a kernel package
  upgrade reinstalls only `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb`
  (package-owned), never `/boot/dtbs/stage-a/…`. The override therefore keeps the
  verified Stage A DTB across kernel updates instead of relying on manually
  replacing a package-owned file.
* With `deviceinfo_flash_kernel_on_update="false"`, boot-deploy still rebuilds
  `/boot/boot.img` from the new kernel/initramfs (so updates are effectively
  staged in `/boot`), but performs **no partition write**.
* `/etc/deviceinfo` is not package-owned (`apk info -W /etc/deviceinfo` shows no
  owner; the file currently does not exist), so device package upgrades do not
  remove it.
* Slot B cannot be touched by automatic deployment at all. The `dd` path is
  gated twice: by the flag, and by the policy that slot B is never active.

## 3. Isolated verification (installed scripts, container `--network none`)

Simulation harness: `artifacts/boot-policy/sim/run.sh`, using the **actual**
installed `boot-deploy-functions.sh` and `source_deviceinfo`; `findfs`,
`lsblk`, `ab_get_slot` stubbed, fake partition files used instead of devices.

| Scenario | fake `boot_a` after | fake `boot_b` after | boot-deploy flash line |
|---|---|---|---|
| current config: flag=`true`, slot `_a` | **overwritten** (incident reproduced) | untouched | `Flashing boot.img to 'boot_a'` |
| proposed: flag=`false`, slot `_a` | untouched | untouched | none |
| danger: flag=`true`, slot `_b` | untouched | **overwritten** | `Flashing boot.img to 'boot_b'` |
| proposed: flag=`false`, slot `_b` | untouched | untouched | none |

Additional checks:

* `/etc/deviceinfo` override through the real `source_deviceinfo` path:
  `deviceinfo_flash_kernel_on_update=false`, `deviceinfo_dtb=stage-a/…` — PASS.
* `find_dtb qcom/sm8150-oneplus-guacamoleb` → package path (stock DTB
  `8bcbe47d…`); `find_dtb stage-a/sm8150-oneplus-guacamoleb` → protected path
  (Stage A DTB `e23b31e0…`) — PASS.

Offline staging tool `tools/boot-policy/stage_boot_image.py` was run on the
16:51 boot-deploy-generated stock-DTB image (`220cb07f…`) with the verified
Stage A DTB; it reproduced the validated Stage A image **bit for bit**:
`3b55051b…` (27 570 176 B), with `cmdline_identical`, `kernel_prefix_identical`,
`ramdisk_identical`, `embedded_dtb_matches_verified` all true. Flashing was not
performed (`device_write: none`).

## 4. Exact configuration changes (to apply later, separately authorised)

Not applied. Commands for the authorised maintenance window:

```sh
# 1. protected DTB (source of truth, not package-owned)
sudo mkdir -p /boot/dtbs/stage-a
sudo cp /boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb \
        /boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb   # currently the Stage A DTB
sudo chown root:root /boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb
sudo chmod 644      /boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb
sha256sum /boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb  # must be e23b31e0…

# 2. supported override file (only if it does not exist; otherwise append)
printf '%s\n' \
  'deviceinfo_flash_kernel_on_update="false"' \
  'deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"' \
  | sudo tee /etc/deviceinfo >/dev/null
sudo chmod 644 /etc/deviceinfo
```

Verification after applying (read-only):

```sh
grep -E 'flash_kernel_on_update|deviceinfo_dtb' /etc/deviceinfo
sha256sum /boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb
sudo head -c 27570176 /dev/disk/by-partlabel/boot_a | sha256sum   # 3b55051b…
tr '\0' '\n' < /proc/cmdline | grep slot_suffix                    # _a
```

Rollback: remove `/etc/deviceinfo` and `/boot/dtbs/stage-a/` — stock behaviour
(automatic flashing enabled, stock DTB) returns.

## 5. Compatibility risks

| Risk | Assessment / mitigation |
|---|---|
| `boot-deploy` upgrade renames or changes `deviceinfo_flash_kernel_on_update` | Low, but verify after any `boot-deploy`/`mkinitfs` upgrade: `grep -n flash_kernel_on_update /usr/share/boot-deploy/boot-deploy-functions.sh` must still gate `flash_updated_boot_parts`. |
| Missing `/boot/dtbs/stage-a/…` file | boot-deploy fails to find the DTB and exits non-zero → mkinitfs trigger fails → apk reports an error, but **no partition write** (fail-safe). Keep the file and verify its hash. |
| A future package starts owning `/etc/deviceinfo` | Currently no package owns it. If that ever changes, apk upgrade may overwrite it; re-check with `apk info -W /etc/deviceinfo`. |
| Any tool that bypasses deviceinfo (manual `boot-deploy -c custom`, `fastboot flash`, `dd`) | Not prevented by configuration; covered by the authorisation policy (every boot-partition write needs explicit owner approval) and by slot policy. |
| Kernel package upgrade changes DTB layout or node semantics | The Stage A DTB would be stale relative to a much newer kernel (risk of incompatible DT). Before deploying a new kernel, rebuild the DTB offline from the matching kernel source, run the full semantic FDT comparison against the verified baseline, and re-verify UFS/BT properties. |
| `/boot` space | The added DTB is ~99 KiB; `/boot` currently has 355 MiB free. |

## 6. Controlled deployment plan (after applying §4)

1. **One-time policy application** (explicit authorisation): apply §4, verify
   hashes, confirm `boot_a` unchanged by the file writes.
2. **Ordinary package upgrade test** (separately authorised, no boot yet):
   `sudo apk -U upgrade`; expect the mkinitfs/boot-deploy trigger output
   **without** `Flashing boot.img`; verify `boot_a` and `boot_b` image hashes are
   unchanged; verify `/boot/boot.img` and `/boot/dtbs/stage-a/…` hashes.
3. **Offline candidate**: copy `/boot/boot.img` (new kernel/initramfs, Stage A
   DTB) and run `stage_boot_image.py` if the DTB needs swapping; require the
   manifest `all_pass: true` and record the candidate hash in the journal.
4. **Authorised deployment** (separate owner approval): single `dd` to
   `boot_a`, read-back SHA-256 equal to the approved candidate; never a slot
   switch; slot B untouched.
5. **Authorised boot test**: verify boot ID changes, UFS `limit-hs-gear=3`,
   Bluetooth, Wi-Fi, then continue Phase 4 from the verified Stage A baseline.

## 7. Phase 1 applied state (OBSERVED 2026-11-21 17:27 UTC)

Applied under a dedicated authorization ("Apply Boot-Deploy Safety Policy Only").

| Item | Value |
|---|---|
| `/etc/deviceinfo` | 93 B, SHA-256 `38f45d3c30ee89e3ef72acf8890533a4ef6d762577658af202d0470cae914ec1`, root:root 0644, no apk owner; contents exactly: `deviceinfo_flash_kernel_on_update="false"` and `deviceinfo_dtb="stage-a/sm8150-oneplus-guacamoleb"` |
| Protected DTB | `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb`, 99 165 B, SHA-256 `e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479`, root:root 0644, no apk owner |
| Source DTB unchanged | `/boot/dtbs/qcom/sm8150-oneplus-guacamoleb.dtb` = `e23b31e0…` |
| Effective settings (real `source_deviceinfo`) | `deviceinfo_flash_kernel_on_update=false`, `deviceinfo_dtb=stage-a/sm8150-oneplus-guacamoleb`, `deviceinfo_arch=aarch64`, `deviceinfo_append_dtb=true` |
| `find_dtb()` (real installed function, root) | returns `/boot/dtbs/stage-a/sm8150-oneplus-guacamoleb.dtb` |
| Guard | installed `boot-deploy-functions.sh` still line 960: `[ "${deviceinfo_flash_kernel_on_update}" = "true" ] || return 0`; audit hashes unchanged (`functions 016eb727…`, `source_deviceinfo debf1c4c…`, `/usr/bin/boot-deploy 5457efb1…`, deviceinfo `88657591…`) |
| `boot_a` | image prefix (27 570 176 B) `3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0` — unchanged |
| `boot_b` | full partition SHA-256 `09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d` — unchanged |
| `/boot` payload files | unchanged (`boot.img 220cb07f…`, `initramfs 6559c500…`, `vmlinuz 47ae11ef…`, `linux.efi 965391df…`, stale `/boot/sm8150-oneplus-guacamoleb.dtb 8bcbe47d…`) |
| Running system | same boot ID `1f230acd-…`, uptime continuous, slot `_a`; no reboot, no mkinitfs/boot-deploy execution |

Evidence: `artifacts/boot-policy/phase1/` (`preflight.txt`, `apply.txt`,
`verification.txt`, `final-state.txt`, `usr-bin-boot-deploy`, `SHA256SUMS`).

### 7.1 Phase 2 controlled package-update test (PASSED, OBSERVED 2026-11-21 17:31 UTC)

Authorised single transaction: `sudo apk fix --no-interactive postmarketos-mkinitfs`
(reinstall of the installed version only; 609 packages / 968.6 MiB unchanged).

| Check | Result |
|---|---|
| Transaction | exit 0, `(1/1) Reinstalling postmarketos-mkinitfs (2.12.2-r0)` |
| Trigger chain | `postmarketos-mkinitfs-2.12.2-r0.trigger` ran `mkinitfs`, which ran `boot-deploy` |
| DTB selected by boot-deploy | `==> kernel: appending device-tree stage-a/sm8150-oneplus-guacamoleb` (protected Stage A DTB) |
| Flash attempt | **none** — no `Flashing boot image` / `Flashing boot.img to 'boot_a'` line; `flash_updated_boot_parts` returned at the `deviceinfo_flash_kernel_on_update` gate |
| `boot_a` | image prefix `3b55051b…9586c` — **unchanged** |
| `boot_b` | full partition `09f1d4fe…2c612d` — **unchanged** |
| Policy files | `/etc/deviceinfo` `38f45d3c…` and protected DTB `e23b31e0…` — unchanged |
| Staged `/boot/boot.img` | 27 561 984 B, `7883d0fa…`; offline check: Android boot v0, appended DTB = `e23b31e0…` (Stage A), cmdline preserved — staged only, not deployed |
| `/boot/initramfs` | regenerated 10 455 580 B, `cc516cd5…` (staged only) |
| `/boot/vmlinuz`, `/boot/linux.efi` | unchanged (`47ae11ef…`, `965391df…`) |
| Running system | same boot ID, uptime continuous, slot `_a`, no reboot |

This proves the supported configuration prevents the automatic flash path while
still regenerating the staged boot artifacts. Deploying the staged
`/boot/boot.img` to `boot_a` remains a separate explicitly authorised step (and a
boot test requires its own approval).

Evidence: `artifacts/boot-policy/phase2/` (`baseline.txt`, `transaction.txt`,
`apk-fix.log`, `boot/boot-after-apk-fix.img`, `post-verification.txt`, `SHA256SUMS`).

**Automatic flashing is now disabled in the installed boot-deploy version by
configuration:** the next mkinitfs/boot-deploy trigger will rebuild `/boot`
files with the Stage A DTB and return from `flash_updated_boot_parts` before any
`findfs`/`dd`.

## 8. Evidence

* Device audit (read-only): `artifacts/boot-policy/device-audit*.txt`
* Installed scripts copied read-only: `artifacts/boot-policy/device-files*`
* apk-tools v3.0.10 sources: `artifacts/boot-policy/apk-src-src_commit.c`,
  `artifacts/boot-policy/apk.8.scd`
* Simulation: `artifacts/boot-policy/sim/run.sh` + results in this document
* Offline staging: `artifacts/boot-policy/offline-stage/`
* Verified Stage A DTB: `artifacts/displayport/20261121-1640/candidate-stage-a/stageA.dtb`
  (`e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479`)
