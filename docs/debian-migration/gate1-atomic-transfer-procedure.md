# GATE 1 — atomic, sparse-preserving Debian image transfer (owner-executed procedure)

Status: **prepared, NOT executed. GATE 1 is NOT authorized.** This document is
the reproducible procedure for the owner to run personally after a separate
explicit approval. No step below was executed by the agent; the preflight was
read-only (see `gate1-preflight-report-ru.md` and
`artifacts/debian-migration/gate1-preflight-20261123/`).

Frozen input (must be re-verified, never rebuilt for this step):

| Item | Value |
|---|---|
| image | `build/debian-rootfs/debian-root1.img` |
| size | 8 589 934 592 B (8.00 GiB nominal) |
| SHA-256 | `742e9adb8743c582399e9f03a08ab563c7c7e0c650e767a39971b7d6836bc560` |
| device final path | `/var/lib/debian/debian-root.img` |
| device fs | `/` = `/dev/loop0p2` ext4 (pmOS root inside the userdata GPT), 206.98 GiB available |
| tool | `tools/debian-migration/gate1/sparse_transfer.py` |

## 1. Why this transfer method

Measured device facts (2026-11-23, read-only):

* the unprivileged `pmos` user **cannot** create `/var/lib/debian` (`/var/lib`
  is `root:root 0755`; `/var/lib/debian` does not exist);
* busybox `dd` on the device has **no `conv=sparse`**, `rsync` is absent, and
  `tar`/`cp` would expand holes — a plain `ssh 'cat > file'` / `dd` transfer
  writes all 8 GiB and transiently allocates them;
* `python3 3.14.10` **is** present and supports `os.link`, `os.O_DIRECTORY`,
  `os.fsync`; `util-linux fallocate 2.42.4`, `e2fsprogs 1.47.4`, busybox
  `sha256sum`/`mv -n`/`sync` are present;
* the destination ext4 has `extent`, `sparse_super`, `64bit`, `metadata_csum` —
  sparse files, hole punching, `O_EXCL`, fsync and same-filesystem `rename(2)`
  are all supported (verified on an equivalent ext4 in an offline lab:
  `artifacts/debian-migration/gate1-preflight-20261123/lab-sparse-transfer.txt`).

Therefore the transfer writes **only the 543 non-zero 1 MiB chunks** (max
0.53 GiB) of the 8 GiB image through an SSH stream with an explicit 24-byte
record header per chunk. Holes are never sent; the receiver creates the file
with `ftruncate(8 GiB)` first, then writes each chunk at its offset, so the file
is sparse at every moment (not a full write followed by `fallocate -d`).
Measured on the real image: **543 of 8192 chunks non-zero, 569 376 768 B to
write**; offline lab on a sparse 512 MiB test image reproduced the source
SHA-256 with only 8.39 MB physically allocated (1.6 % of nominal), i.e. holes
survive the transfer.

Fallback only if a non-sparse copy already exists: `fallocate -d FILE` on the
device works on this filesystem (lab: 64 MiB fully allocated → 2 MiB after
`-d`, SHA unchanged), but it is **not** the chosen method because it transiently
allocates the full 8 GiB.

**End-to-end offline self-test of the tool itself:** `--simulate-local DIR` runs
the real generator/receiver/finalize code against the real 8 GiB image without
any device access; it passed on 2026-11-23 (device-side hash
`742e9adb…`, size 8 589 934 592, 569 376 768 B streamed, published-file hash OK).
Evidence: `artifacts/debian-migration/gate1-preflight-20261123/transfer-simulate-local.txt`.

## 2. Safety properties of the procedure

| Requirement | How it is met |
|---|---|
| preserve sparse regions | only non-zero chunks are streamed; `ftruncate` creates the hole map; lab-verified |
| unique temporary destination name | `…/staging/debian-root-<sha8>-<UTC>.img.partial`, fresh per run |
| never overwrite an existing file | staging file opened `O_CREAT|O_EXCL|O_NOFOLLOW`; publication uses `renameat2(RENAME_NOREPLACE)` twice (authoritative no-replace), with an advisory `test ! -e` only as a fast fail |
| validate the complete transferred SHA-256 | receiver hashes its own 8 GiB file (whole file, through the staged path with inode re-check) and prints it; host compares with the frozen value; the root publisher freezes ownership and then hashes the **whole file again through an open `O_NOFOLLOW` fd** before the final name exists, and asserts the final inode/metadata after publication |
| no destination/staging symlink traversal | receiver: `O_EXCL|O_NOFOLLOW`; publisher: `renameat2` moves (never follows) the staging entry into a root-owned directory, then opens `O_NOFOLLOW`, `fstat` must be a regular file; final-parent and staging dirs are checked to be non-symlinks |
| path substitution between verify and publish is impossible | the staged inode is opened `O_NOFOLLOW` and frozen (`fchown(0,0)`, `fchmod(0600)`) **before** any move; the file is then moved with `renameat2` into the root-owned directory and the moved entry is required to be the **same `(device, inode)`** before it is hashed; the unprivileged staging owner cannot rename or unlink anything in the root-owned directory |
| root-owned 0600 before the final name exists | `fchown(0,0)` + `fchmod(0600)` are applied through the open fd before the first move, and the final `renameat2` is the first time the destination name exists |
| synchronise to stable storage | receiver `fsync` file + staging directory; publisher `fsync` file, directory `fsync`, `sync` before/after publication |
| atomic publication on the same filesystem | staging and final are both on `/dev/loop0p2`; two `renameat2(RENAME_NOREPLACE)` calls (staging→root-dir verify, verify→final) are atomic directory operations that cannot replace an existing entry |
| image unavailable to the boot wrapper until verification | the wrapper opens exactly `/var/lib/debian/debian-root.img`; until the final no-replace rename that path does not exist; the staged name is different and cannot be reached by the wrapper |
| safe cleanup after an interrupted transfer | exact-file `rm -f` of the printed `staging/debian-root-*.img.partial` name (unprivileged) followed by `rmdir` empty-dir verification; the final path is never touched by a failed run |
| no boot-configuration change | no fstab, cmdline, wrapper, slot, GPT or A/B metadata is modified; `boot_a` stays the M2 image; nothing is flashed |

Owner execution rule: **every modifying step is run separately by the owner**
(`--setup`, then `--execute`, then `--publish-only`); there is intentionally no
combined transfer+publish command. All `sudo` steps use `ssh -t` so the password
prompt has a real TTY (`BatchMode` is never used for a sudo command).

Independent review evidence (2026-11-23, disposable local ext4, no phone):
`artifacts/debian-migration/gate1-preflight-20261123/review-publish-tests.txt`
— **42/42 PASS**: existing destination intact, concurrent-creation race lost
safely (publisher rc=36, no overwrite), malformed/traversal paths refused,
symlink substitution refused (receiver and publisher), checksum mismatch
refused, crash before/after publication never yields a partial final,
interrupted stream leaves only a staging partial, ENOSPC handled, final is
`root:root 0600` with sparse allocation preserved.

Space accounting before/after the transfer (all reads, no assumptions):

* free on `/`: **222 246 035 456 B = 206.98 GiB**;
* bytes to write: **569 376 768 B = 0.53 GiB** (upper bound; includes
  chunk-boundary padding);
* reserve kept at all times: **≥ 44 GiB** (`47 244 640 256 B`) plus a
  **2 GiB** delayed-allocation/metadata margin — the tool refuses to start if
  `available − bytes_to_write < 44 GiB + 2 GiB`, and re-checks `df` after
  publish. Expected free after publish: ≈ 206.45 GiB (reserve intact).

## 3. Directory layout created by the (privileged) setup step

```
/var/lib/debian                 0755 root:root      (new directory)
/var/lib/debian/staging         0750 pmos:pmos      (transfer target; pmos-writable)
/var/lib/debian/debian-root.img 0600 root:root      (only after verified publish)
```

The `pmos`-writable staging child is what allows the 0.53 GiB transfer to run
**unprivileged**; privilege is needed only for the two short setup/publish
steps, which the owner runs interactively so `sudo` can prompt on the TTY.

## 4. Owner command sequence (each step is separate; stop on any deviation)

> Preconditions: fresh battery reading ≥ 60 %, charger connected, phone
> reachable over **both** SSH paths, `boot_a` verified as M2 (see §6), no
> `/var/lib/debian/debian-root.img`, frozen image hash re-verified by the tool.
> Run from `C:\AI\phone-to-desk`.

### Step 0 — read-only preflight (safe, no device write)

```powershell
python tools\debian-migration\gate1\sparse_transfer.py
```

Expected: `DRY-RUN (read-only)`, local SHA-256 OK, `543` non-zero chunks,
`NOTICE: staging directory … is absent`, `TRANSFER PLAN … 0.530 GiB`, and
`no device write was attempted`. If the local SHA-256 or the device checks
deviate, **stop**.

### Step 1 — privileged setup (GATE-1 write; interactive sudo)

```powershell
python tools\debian-migration\gate1\sparse_transfer.py --setup
```

Prompts for the owner's sudo password on the TTY, then creates the two
directories above and prints `SETUP-OK`. Expected device state afterwards:
`/var/lib/debian` 0755 root, `staging` 0750 pmos:pmos.

### Step 2 — unprivileged sparse transfer + device-side SHA-256 (GATE-1 write)

```powershell
python tools\debian-migration\gate1\sparse_transfer.py --execute
```

Streams 0.53 GiB to a unique `*.partial` file in staging, fsyncs, and prints
`RECEIVER-OK <sha256> 8589934592 <blocks> <written>` plus
`TRANSFER VERIFIED`. The tool **aborts without publishing** if:
SHA-256 mismatch, size mismatch, receiver error, reserve breach, or the final
path exists. Expected: `receiver SHA-256 == 742e9adb…`, blocks ≈ 0.53 GiB worth.

### Step 3 — privileged atomic publish (GATE-1 write; interactive sudo)

Publish the verified staging file printed by step 2 (replace `<temp>` with that
exact path):

```powershell
python tools\debian-migration\gate1\sparse_transfer.py --publish-only <temp>
```

The publisher runs as root (`ssh -t` → `sudo`, password typed by the owner) and:

1. validates the paths: absolute, temp exactly in the configured staging dir,
   `debian-root-*.img.partial` name, final exactly `debian-root.img` in the
   parent, staging/final-parent not symlinks;
2. opens the staged file `O_NOFOLLOW`, requires a regular file of exactly
   8 589 934 592 B with a single link and the staging owner, then
   `fchown(0,0)` + `fchmod(0600)` + `fsync` **through that fd** — the staged
   inode is frozen and root-owned while still under the staging name;
3. `renameat2(temp → /var/lib/debian/.debian-root-verify-<rand>.img,
   RENAME_NOREPLACE)` — atomic move into the root-owned directory; from here the
   unprivileged staging owner can neither replace nor reach the name;
4. opens the verify file `O_NOFOLLOW` and proves it is the **same
   `(device, inode)`** as the frozen fd (a substituted path is rejected here),
   then hashes the **whole file through the fd** and compares with
   `742e9adb…`;
5. `renameat2(verify → /var/lib/debian/debian-root.img,
   RENAME_NOREPLACE)` — the final name appears atomically and can never replace
   an existing entry; directory `fsync` + `sync`;
6. asserts final size/inode/uid/gid/mode and prints `PUBLISH-OK … avail=…`.

Expected last line: `PUBLISH-OK size=8589934592 blocks=… uid=0 gid=0 mode=600
sha256=742e9adb… avail=…`. A `PUBLISH-FAIL:*` exit code means **nothing was
published** (on early failures the exact staged bytes are returned to the
staging name); stop and investigate.

### Step 4 — independent read-only verification

```powershell
python tools\debian-migration\gate1\sparse_transfer.py --verify
ssh -t -i .sshwork\id_ed25519 -o StrictHostKeyChecking=yes `
    -o UserKnownHostsFile=.sshwork\known_hosts.usb pmos@172.16.42.1 `
    "sudo sha256sum /var/lib/debian/debian-root.img; sudo stat -c '%s %b %a %U %G' /var/lib/debian/debian-root.img; df -B1 /"
```

`ssh -t` is required: the sudo password prompt needs a real TTY. Expected:
`FINAL=PRESENT`, filename hash `742e9adb…`, `8589934592`, mode `600`,
`root root`, free space unchanged from step 3. Record the output in the session
journal.

### Step 5 — STOP

Do **not** boot Debian here. `fastboot boot` is GATE 2 and needs its own
authorization. Do not flash anything; do not change slots; do not touch slot B.

## 5. Interrupted / failed transfer — cleanup

| Situation | Detection | Cleanup |
|---|---|---|
| host/SSH drops mid-stream | tool reports `receiver closed the stream early` or receiver `short stream`; partial file remains in staging | exact-file `ssh … 'rm -f <the printed staging path>'` (unprivileged), then `--verify` shows `FINAL=ABSENT`; re-run step 2 with a new unique name |
| device ENOSPC while writing | receiver prints `No space left on device`; tool aborts | same exact-file `rm -f`; free space returns to the pre-transfer value (lab-verified: restored exactly); do not lower the reserve |
| SHA-256 mismatch after transfer | tool prints `DEVICE SHA-256 MISMATCH — NOT publishing` | exact-file `rm -f` of the partial; re-transfer from the frozen host copy; never publish a mismatched file |
| publisher fails before final rename | `PUBLISH-FAIL:*` code | nothing published; the staged bytes are returned to the staging name — inspect the cause (e.g. destination exists → stop), then retry or clean the exact file |
| publisher fails after final rename but before asserting metadata | very small window; `PUBLISH-FAIL:final-metadata…` | final exists and is verified by hash; **do not** delete blindly: run the read-only verification (step 4) and inspect `stat`; if metadata is wrong, fix with a deliberate `sudo chown/chmod` command and re-verify |
| power loss / reboot during transfer | partial file in staging (ext4 journal replays); final absent | after reboot, exact-file `rm -f` of the staging partial; re-run; no other state changed |

**Never** run a recursive delete on `/var/lib/debian` as part of cleanup for a
failed transfer. Cleanup is always `rm -f` of the exact generated file name, then
`rmdir` of directories to prove they are empty. The final path only exists after
a successful publish; deleting it is the full GATE-1 rollback (separate owner
decision, documented in the plan §5.5).

## 6. Rollback and recovery (no boot, total revert)

* Rollback of GATE 1 = remove the exact file, then remove directories only if
  they are empty (no recursive deletion):
  `sudo rm -f /var/lib/debian/debian-root.img`
  `sudo rmdir /var/lib/debian/staging`
  `sudo rmdir /var/lib/debian`
  The `rmdir` commands fail if anything unexpected remains, which is the point.
  This only removes files this procedure created; the pmOS rootfs, `boot_a`,
  slot B, the GPTs and all Android/Qualcomm partitions are untouched.
* There is nothing to un-flash: the Debian **boot image is never written to the
  device**; it is only used by a later, separately authorized `fastboot boot`.
* If a Debian boot attempt ever fails after `switch_root` (CASE B): force
  power-off → plain reboot → ABL boots the unchanged `boot_a` (M2) → pmOS; the
  staged image is inert.
* Never use slot B as a recovery target.

## 7. Verified rollback anchor (read-only, 2026-11-23)

| Check | Value |
|---|---|
| active slot | `androidboot.slot_suffix=_a` (slot A) |
| `boot_a` = `/dev/sde11` first 27 590 656 B SHA-256 | `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95` |
| host `build/m2-dp2p/boot-m2-dp2p.img` SHA-256 | `f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95` |
| match | **OBSERVED byte-identical** (read-only raw read of `/dev/sde11`) |
| `fastboot` | `37.0.0-14910828`; `fastboot boot` is RAM-only and was already proven on this unit (DP-2p, 2026-11-22); `boot_a` is never flashed in Gate 1 |
| battery (fresh, read-only) | 89 %, status Full, 24.0 °C |

---

**Approval boundary:** this document is a prepared procedure, not an executed
one. Gate 1 requires the owner's separate explicit authorization; the agent must
not run steps 1–3. Gate 2 (`fastboot boot`) is a further separate authorization.
