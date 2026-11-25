# Matched kernel + module set deployment plan (`7.0.0-sm8150-panel`)

Status: **M1 DONE 2026-11-22 09:44 local (module tree installed and verified on
the device). M2/M3 PENDING — NOT FLASHED YET.**
Next: **M2** flash `boot_a` (separate approval, phone must be in fastboot) →
**M3** reboot and validate (separate approval).
Slot A only. Slot B is never touched. Rollback is a `boot_a` re-flash, never a
slot switch. Full project state: `docs/SESSION_HANDOFF.md`.

## Why

The current runtime is Candidate B: a display-capable kernel that loads the
Stage A rootfs modules only because `CONFIG_MODULE_ALLOW_BTF_MISMATCH=y`
(temporary workaround, one-time dmesg warning). This build removes the
workaround: kernel and the complete module set come from **one build**, one
config, one toolchain, one BTF base, under a **distinct release**, so the Stage A
module tree (`/lib/modules/7.0.0-sm8150`) stays untouched for rollback.

## Artifacts (host, `build/matched/`)

| Item | SHA-256 | Size |
|---|---|---|
| `boot-panel-matched.img` (candidate boot image) | `923ae3d776e1303384458227577c2198d4f8780f0555ebc90a544c86fcbe3f12` | 27 590 656 B |
| `Image-panel-matched.gz` (kernel) | `488ace81689a604b9e0288d8cc5c963a2a85234ae82a0b365bb294889fc6c5f7` | 17 017 616 B |
| `modules-7.0.0-sm8150-panel.tar.zst` (825 modules + depmod data) | `2e64c92f6bb23e9e79ac78ce8bdbd8242533bf4d6b971eca2e26f845e48446d8` | 14 415 698 B |
| `modules-7.0.0-sm8150-panel.tar.gz` — **transfer format for the device** (no `zstd` binary on the phone; busybox tar has only `-z`) | `fe6c571a1ea64de650ca92d848d0689bd2db916c123c38cccb091f45d48f3ede` | 14 410 512 B |
| `config-panel-matched.aarch64` | `498c7381d73fa90510f014625f5ba9fbc5afad4d7b8bfb73ab7d92f704a41fe3` | 252 641 B |
| `System.map-panel-matched` | `2fde75cf6fda4ca78f8d85de04f17927cdad3109336ccfe6a9f2f87cd2626485` | 7 812 400 B |

Build provenance: source `gitlab.nura.eco/soc/qualcomm-sm8150/linux`
`v7.0.0-sm8150` (`8e126dbc4044`), Candidate B config with
`CONFIG_LOCALVERSION="-sm8150-panel"` and
`# CONFIG_MODULE_ALLOW_BTF_MISMATCH is not set`, panel driver built in,
Debian clang/LLD 19.1.7 + pahole 1.30 (docker `pmos-kbuild:7.0`).
Verified: release `7.0.0-sm8150-panel`; sample vermagic
`7.0.0-sm8150-panel SMP preempt mod_unload aarch64`; `.BTF` present;
depmod files generated; module name set **identical** to the Stage A set
(825 names; the device list shows 826 files because `xt_TCPMSS` exists twice).
The boot image was assembled from the verified Stage A image; header, cmdline
and initramfs are byte-identical, the new kernel + panel DTB
(`cddb43da…`) are embedded, the builder's internal checks passed.

## Gate M1 — install module tree (persistent filesystem write)

Preconditions: SSH up, ≥ 200 MiB free on `/` (207 GiB free observed), battery
fine, `/lib/modules/7.0.0-sm8150` untouched. Nothing boots differently after M1
(the running kernel keeps loading `7.0.0-sm8150`).

Device facts (OBSERVED 2026-11-22 09:40): `/tmp` is tmpfs 3.7 GiB; **no `zstd`
binary** (busybox tar only has `-zJj`); `depmod` is present (kmod 34.3);
Stage A tree = 826 files / 17.9 MiB.

```sh
# 1. transfer the .tar.gz (host -> device, as pmos) and verify the digest
scp build/matched/modules-7.0.0-sm8150-panel.tar.gz pmos@<phone>:/tmp/
sha256sum /tmp/modules-7.0.0-sm8150-panel.tar.gz   # fe6c571a…3ede
# 2. dry extraction test as pmos (no root, into /tmp) — must list 825 modules
mkdir -p /tmp/mtest && tar -xzf /tmp/modules-7.0.0-sm8150-panel.tar.gz -C /tmp/mtest
find /tmp/mtest -name '*.ko.zst' | wc -l          # 825
rm -rf /tmp/mtest
# 3. authorised install (owner, root)
sudo tar -xzf /tmp/modules-7.0.0-sm8150-panel.tar.gz -C /
sudo depmod -a 7.0.0-sm8150-panel
# 4. verification (read-only)
find /lib/modules/7.0.0-sm8150-panel -name '*.ko.zst' | wc -l   # 825
ls /lib/modules/7.0.0-sm8150-panel/modules.dep.bin
ls /lib/modules/                                           # both releases present
find /lib/modules/7.0.0-sm8150 -name '*.ko*' | wc -l       # 826, unchanged
df -h /                                                    # space unchanged-ish
```

Acceptance: 825 `.ko.zst`, `depmod` exit 0 with no unresolved-symbol warnings,
`/lib/modules/7.0.0-sm8150` unchanged, both release directories present.

## Gate M2 — flash `boot_a` (separate authorization)

Owner present, phone in a **fresh** fastboot session (a degraded session returns
`GetVar Variable Not found`; refresh with `fastboot reboot-bootloader` first).
Read-only preflight: `getvar current-slot` = `a`, `getvar battery-voltage`,
host image hash re-verified. Then exactly one write:

```sh
fastboot -S 128M flash boot_a <path>\boot-panel-matched.img
```

Acceptance: `Sending/Writing 'boot_a' OKAY`, exit 0, `current-slot: a` after.
Rollback images: Candidate B `1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263`
(known-good display+modules runtime) and Stage A
`3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0`.

## Gate M3 — reboot and validate (separate authorization)

Watch the internal screen. Success criteria (all read-only over SSH):

1. `uname -r` = `7.0.0-sm8150-panel`; new boot ID.
2. `/proc/modules` > 0 (expect the same set as now, ~52 loaded);
   `dmesg | grep -c 'BTF mismatch'` = **0**;
   `failed to validate module` = 0; `Unknown symbol` = 0.
3. `wlan0` connected, SSH over Wi-Fi works; Bluetooth controller up and the
   paired keyboard/mouse connected; `/dev/input/event1..3` present.
4. `/sys/class/drm/card0-DSI-1` connected/enabled, backlight 1023, owner sees
   the console/login prompt.
5. Battery sane; no new fatal kernel errors.

If any criterion fails: collect evidence, then rollback by re-flashing the
Candidate B image to `boot_a` and rebooting (separate authorization). Do not
delete `/lib/modules/7.0.0-sm8150` or `/lib/modules/7.0.0-sm8150-panel` —
both are needed for roll-forward/rollback.

## Risks

- If the matched modules fail BTF/vermagic validation (not expected: one build),
  the system boots with the panel but without Wi-Fi/BT/HID — same class of state
  as Candidate A, recoverable over USB SSH and by rollback.
- `CONFIG_MODULE_ALLOW_BTF_MISMATCH` is intentionally **off** to prove a clean
  match. If the boot shows a BTF warning/failure, that is new evidence; the
  fallback is a rebuild with the flag (not a blind repeat).
- The installed module set must not be mixed with Stage A modules: the release
  directory separates them, and `depmod` is run per release.
