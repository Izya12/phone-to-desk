# SSH key rotation plan — GM1901 device access

Status: **plan ready, not executed.** Device SSH authentication is unchanged.
Executing any step that modifies `authorized_keys` requires separate owner
authorization (AGENTS.md: no device authentication change without it).

## 1. Incident

During the 2026-11-21 DisplayPort session the **private** key
`.sshwork/id_ed25519` was printed into the session transcript by mistake. Treat
that key as **exposed**.

| Item | Value (public metadata only) |
|---|---|
| Key comment / purpose | `gm1901-build` (ED25519) |
| Public fingerprint | `SHA256:1mwXNSl4eKH++kHu5K+L45LcQSaQxBYh7VN9WiFfOSA` |
| Device authorization | it is the **only** entry in `/home/pmos/.ssh/authorized_keys` (OBSERVED 2026-11-21 15:40 UTC) |
| Exposure scope | session transcript; no report, journal, checksum manifest or container mount contains the key |

The private key must never be displayed, copied into evidence, reports, Git or
agent context again. Public fingerprints are safe to record.

## 2. Remediation already executed (host-side, no device change)

1. Full workspace scan for `BEGIN … PRIVATE KEY` and PuTTY key containers.
   Two duplicate private-key copies were found inside the evidence tree:
   * `artifacts/phase3-install-run/20261120-220141/id_ed25519`
   * `artifacts/pmos/2026-11-20/ssh/id_ed25519`
2. Both were moved to the quarantine `.sshwork/exposed-20261121/`
   (one file needed an `icacls … :(F)` grant because its ACL was read-only).
   A `README-SECURITY.md` there records why they are quarantined.
3. Re-scan of `artifacts/` now reports **clean** — no private-key material.
4. Working key file `.sshwork/id_ed25519` is read-only for the current user
   (`icacls`: `PC\Izya1:(R)`); the key is still usable for the current read-only
   management path until the rotation is authorized.
5. No key material was ever included in `SHA256SUMS` manifests or reports.

## 3. Host-key verification (persistent, no blind trust)

`StrictHostKeyChecking=no` and `UserKnownHostsFile=NUL` are banned. The pinned
file `.sshwork/known_hosts.displayport` is authoritative:

```
10.187.1.109 ssh-ed25519   (pinned)
SHA256:58nC0is4ocI+ZEJ33uuOSEZt9FBaQvdP8QVvC7taiC4  (verified 2026-11-21)
```

Canonical invocation (used for every diagnostic command):

```powershell
ssh -i .sshwork\id_ed25519 `
    -o StrictHostKeyChecking=yes `
    -o UserKnownHostsFile=.sshwork\known_hosts.displayport `
    -o BatchMode=yes pmos@10.187.1.109 '<command>'
```

* A changed host key is a hard failure: stop, compare the fingerprint with the
  pinned value and investigate (re-enumeration of a different device, MITM or
  reflash). Never accept it with `accept-new` or `no`.
* `tools/wifi/run-authorized.ps1` was the last script using the insecure
  options; it now takes a `-KnownHosts` parameter and uses strict verification.
  Note: its default USB address (`172.16.42.1`) is not in the pinned file, so it
  fails closed until that host key is pinned deliberately.
* Remaining grep hits for the banned strings are historical journal text only.

## 4. Rotation procedure (ordered; old key revoked only after new key proven)

Prerequisites: owner authorization for the device-side writes; a second
independent access path (physical USB/console) available as rollback; battery
charged and the device on the validated Stage A boot.

### Phase 0 — generate replacement keypair (host only, no device change)

* New ED25519 keypair, dedicated comment e.g. `gm1901-2026-12-rot`.
* Private key stored under `.sshwork/` with a restrictive ACL, never printed,
  never copied into evidence.
* Record only the **public** key and its fingerprint in this document and in the
  journal.

### Phase 1 — authorize the new key (device write, one owner-authorized step)

1. Back up the current file first:
   `sudo cp /home/pmos/.ssh/authorized_keys /home/pmos/.ssh/authorized_keys.bak-2026-12`
2. Append the new **public** key (`ssh -i <old key> … 'cat >> ~/.ssh/authorized_keys'`),
   keeping the old key line in place.
3. Verify the file parses and shows both fingerprints
   (`ssh-keygen -lf ~/.ssh/authorized_keys`).

### Phase 2 — independent verification (before any revocation)

1. Connect with the **new** key, pinned host key, strict checking; run read-only
   identity checks (`hostname`, `uname -r`, `cat /proc/device-tree/model`).
2. Prove the old key still works in a separate session (no lockout risk).
3. Record both fingerprints and both successful sessions in the journal.

### Phase 3 — revoke the exposed key (device write, owner-authorized)

1. Remove exactly the `SHA256:1mwXNSl4eKH++kHu5K+L45LcQSaQxBYh7VN9WiFfOSA`
   line from `authorized_keys` (another backup taken first).
2. Verify: new key works; old key is rejected (`Permission denied (publickey)`).
3. Keep the backup file until the owner confirms the rotation is complete.

### Phase 4 — cleanup

* Retire `.sshwork/id_ed25519` (delete or move to the quarantine folder).
* Delete the quarantined copies in `.sshwork/exposed-20261121/` once the
  revocation is confirmed.
* Update any script that hard-codes `id_ed25519` to take a key path parameter
  (already parameterized in the wifi helper and the DisplayPort command docs).
* If the exposed key was ever used against other hosts, rotate it there too.

### Rollback

Until Phase 3 the exposed key remains valid, so every failure mode is
recoverable. If both keys fail, use the physical access path to restore
`authorized_keys.bak-*` and re-run Phase 1 verification.

## 5. Notes

* `authorized_keys` keeps only public keys; nothing in this plan copies private
  material off the owner's workstation.
* The device-side sudo password used by owner-run snippets is not stored in the
  repository either; treat it as a separate secret to rotate if it was ever
  exposed.
* SSH host key pinning is independent of the user-key rotation and survives it.
