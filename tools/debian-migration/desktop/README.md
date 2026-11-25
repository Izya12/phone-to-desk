# tools/debian-migration/desktop — Phase E (desktop + AnyDesk) helpers

Owner resource rule (2026-11-22): the host's heavy build pipeline is owned by
another agent, so this directory contains **no Docker/apt/emulated-arm64
harness**. The earlier container harness was removed on purpose: it depended on
emulated-arm64 `apt` and competed with the build pipeline. Verification is done
host-side and offline instead:

| Script | Runs | Produces | Notes |
|---|---|---|---|
| `10-offline-deb-forensics.py` | Windows host, Python 3.12 + `pyelftools`, **no network** | `artifacts/debian-migration/desktop/01-deb-forensics-offline.txt` + `deb-control/` + `deb-payload/` | parses the `.deb` ar archive directly (control.tar.gz/data.tar.gz), reads maintainer scripts/unit/polkit/desktop, analyses the ELF (NEEDED, GLIBC/GLIBCXX version needs, undefined X11/GL/polkit/systemd symbols, strings) |
| `11-debian13-index-analysis.py` | Windows host, Python 3.12, **network = official Debian metadata only** | `artifacts/debian-migration/desktop/02-debian13-arm64-index-analysis.txt` | downloads trixie/trixie-updates/trixie-security `Packages.gz` (arm64+all) and `Contents-arm64.gz`, then proves: AnyDesk's pre-t64 Depends are satisfied via trixie `Provides:`; 34/34 NEEDED SONAMEs map to exact trixie packages; Depends-only closures; **no kernel/bootloader/flash-kernel in any transaction**; display-manager/systemd-resolved risk probes |
| `04-device-x-evidence.ps1` + `.remote.sh` | Windows host → read-only SSH to the device | `artifacts/debian-migration/desktop/04-device-x-evidence.txt` | live Xorg log, extensions, spanning screen layout, DRM connectors, input/uinput, sessions, network reachability probes. No writes, no installs, `xset q` read-only |
| `05-inspect-prior-rootfs.sh` | lightweight `debian:trixie-slim` container | `artifacts/debian-migration/desktop/05-prior-rootfs-inspect.txt` | inspects the previous session's 103 MB rootfs tar; run only when the build host is idle |
| `anydesk-repo-Packages.txt` (evidence, not a script) | host fetch | — | vendor APT repo arm64 index: the repo's only package is `anydesk 8.1.1` with the **same SHA-256** as the analysed `.deb` |

## Reproduce

```powershell
cd C:\AI\phone-to-desk
python tools\debian-migration\desktop\10-offline-deb-forensics.py
python tools\debian-migration\desktop\11-debian13-index-analysis.py
pwsh -File tools\debian-migration\desktop\04-device-x-evidence.ps1
# optional, only when the build host is idle:
docker run --rm --platform linux/arm64 `
  -v "C:\AI\phone-to-desk:/w:ro" `
  -v "C:\AI\phone-to-desk\artifacts\debian-migration\desktop:/out" `
  debian:trixie-slim bash /w/tools/debian-migration/desktop/05-inspect-prior-rootfs.sh
```

## The one pending confirmation (owner-gated)

The dependency verdict is based on the real Debian index metadata (OBSERVED) plus
standard dpkg `Provides:` semantics (INFERRED for the install outcome).
When the owner declares the build pipeline idle, **one short-lived** arm64
container is enough to close it:

```bash
# inside debian:trixie-slim --platform linux/arm64 with the .deb mounted
apt-get update && apt-get install -y ./anydesk_8.1.1-1_arm64.deb
ldd /usr/bin/anydesk            # expect no "not found"
dpkg -l anydesk                 # expect "ii"
```

Do **not** use `dpkg --force-depends`, do **not** build dummy/equivs packages,
do **not** patch the vendor binary or replace core Debian libraries — the
pre-t64 dependency names are bridged by trixie's own `Provides:` fields, so none
of that is needed (and the owner forbids it).

See `docs/debian-migration/desktop-anydesk.md` for the full findings and the
Stage 1/3/4 model.
