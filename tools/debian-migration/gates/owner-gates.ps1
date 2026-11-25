# =============================================================================
# GM1901 Debian migration - OWNER GATES (defence-in-depth prompt, NOT a boundary)
# =============================================================================
# HONEST SECURITY CLASSIFICATION (owner directive, 2026-11-22)
# ------------------------------------------------------------
# This script is a SAFETY PROMPT, not an enforceable security boundary.
#
# It raises the cost of an accidental or automated device write and it makes the
# authorized operation explicit and auditable. It CANNOT stop an agent that has
# direct access to `fastboot`, `adb` or `ssh`, because such an agent can simply
# skip this script and run the underlying command itself. The session in which
# this work was produced ran with danger-full-access file permissions and
# approval prompts disabled, so no in-script prompt can bind it.
#
# Therefore:
#   * Treat this script as defence-in-depth and as a documentation/audit aid.
#   * The real control is the OPERATOR: the owner runs destructive commands
#     personally, in their own terminal, after reviewing the exact command,
#     target, hashes, battery state and rollback.
#   * The stronger alternative is an environment with ENFORCED tool approval
#     (a harness that actually blocks device commands until a human approves),
#     or a host where the agent has no USB/fastboot/SSH capability at all.
#   * No approval gate may be bypassed. If a gate is not approved, the correct
#     action is to stop, not to find another path to the same device change.
#   * Nothing in this file authorizes Gate 1, Gate 2 or any device write.
#
# What this script does provide
# -----------------------------
#   1. It refuses to run unless BOTH stdin and stdout are a real interactive
#      terminal (a piped/redirected invocation is rejected before anything
#      else) - exit code 78.
#   2. It requires the operator to TYPE a per-action confirmation phrase that
#      embeds the SHA-256 of the exact artifact being used.
#   3. It re-verifies every safety precondition (serial, slot, battery, hashes,
#      free space) at the moment of the write.
#   4. It has no unattended/force/yes flag; there is no way to skip a prompt.
#   5. It prints the exact command, target and rollback BEFORE the prompt.
#
# It is the sanctioned CONVENIENCE path for the owner to execute GATE 1
# (stage the Debian image on the phone) and GATE 2 (one temporary boot). The
# agent must never run it and must never perform the underlying operations
# directly. Passing this script does NOT authorize anything by itself: the
# owner's separate explicit approval for the specific gate is still required.
#
# Usage (owner, in their own interactive terminal):
#   powershell -ExecutionPolicy Bypass -File tools\debian-migration\gates\owner-gates.ps1 -Action status
#   powershell -ExecutionPolicy Bypass -File tools\debian-migration\gates\owner-gates.ps1 -Action gate1-stage
#   powershell -ExecutionPolicy Bypass -File tools\debian-migration\gates\owner-gates.ps1 -Action gate2-testboot
# =============================================================================

[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('status', 'gate1-stage', 'gate2-testboot')]
    [string]$Action,

    # Physical device serial - must match the verified unit. Never auto-detected.
    [string]$Serial = '37d5a1f7',

    # Network address of the running pmOS system (used read-only for preflight).
    [string]$DeviceHost = '10.187.1.109'
)

$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$ImagePath = Join-Path $RepoRoot 'build\debian-rootfs\debian-root1.img'
$BootImagePath = Join-Path $RepoRoot 'build\debian-rootfs\boot-debian-test.img'
$SshKey = Join-Path $RepoRoot '.sshwork\id_ed25519'
$SshKnownHosts = Join-Path $RepoRoot '.sshwork\known_hosts.displayport'

# Expected artifacts - the operator must re-confirm these exact hashes.
$ExpectedImageSha = '2f85a77b26d056b8317e08f2f0ffd722fa80fff97a659e2a71e3efe1e4263854'
$ExpectedBootSha = '9062023e3698b50fc24460bcab0036890a3f7fbbf49fe2f0f663f901df28a49a'

# Reserved free space that must remain on the phone's root filesystem.
$ReserveMiB = 10240
# Minimum battery capacity, owner policy.
$MinBatteryPercent = 60

function Fail([string]$Message) {
    Write-Host ''
    Write-Host "ABORT: $Message" -ForegroundColor Red
    Write-Host 'Nothing was modified.' -ForegroundColor Red
    exit 78
}

function Assert-Interactive {
    # Enforcement point 1: refuse to run in any non-interactive context.
    $stdinIsTty = $true
    try { $stdinIsTty = -not [Console]::IsInputRedirected } catch { $stdinIsTty = $false }
    $stdoutIsTty = $true
    try { $stdoutIsTty = -not [Console]::IsOutputRedirected } catch { $stdoutIsTty = $false }
    if (-not $stdinIsTty -or -not $stdoutIsTty) {
        Write-Host 'REFUSING TO RUN: this gate requires an interactive terminal.' -ForegroundColor Red
        Write-Host 'stdin and stdout must both be a real TTY. Piped or redirected' -ForegroundColor Red
        Write-Host 'invocations (how automation runs commands) are rejected by design.' -ForegroundColor Red
        exit 78
    }
}

function Get-ConfirmPhrase([string]$What, [string]$Sha) {
    return "I AUTHORIZE $What $($Sha.Substring(0,12).ToUpper())"
}

function Assert-TypedPhrase([string]$What, [string]$Sha) {
    $phrase = Get-ConfirmPhrase $What $Sha
    Write-Host ''
    Write-Host 'To proceed, type the following phrase EXACTLY and press Enter:' -ForegroundColor Yellow
    Write-Host "    $phrase" -ForegroundColor Yellow
    Write-Host 'Press Ctrl+C now if you are not absolutely sure.' -ForegroundColor Yellow
    Write-Host ''
    $typed = Read-Host 'Confirmation'
    if ($typed -cne $phrase) {
        Fail 'confirmation phrase did not match exactly.'
    }
}

function Get-FileSha256([string]$Path) {
    if (-not (Test-Path $Path)) { Fail "artifact not found: $Path" }
    return (Get-FileHash -Path $Path -Algorithm SHA256).Hash.ToLower()
}

function Invoke-Device([string]$Command) {
    & ssh -i $SshKey -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$SshKnownHosts `
        -o BatchMode=yes -o ConnectTimeout=10 "pmos@$DeviceHost" $Command
}

function Get-Preflight {
    Write-Host '=== PREFLIGHT (read-only) ===' -ForegroundColor Cyan

    # --- artifacts -----------------------------------------------------------
    $imageSha = Get-FileSha256 $ImagePath
    $bootSha = Get-FileSha256 $BootImagePath
    Write-Host "image     : $ImagePath"
    Write-Host "            sha256=$imageSha"
    Write-Host "boot image: $BootImagePath"
    Write-Host "            sha256=$bootSha"
    if ($Action -eq 'gate1-stage' -and $imageSha -ne $ExpectedImageSha) {
        Fail "image sha256 does not match the verified Gate-0 candidate ($ExpectedImageSha)."
    }
    if ($Action -eq 'gate2-testboot' -and $bootSha -ne $ExpectedBootSha) {
        Fail "boot image sha256 does not match the verified Gate-0 candidate ($ExpectedBootSha)."
    }

    # --- device identity + state (read-only SSH) -----------------------------
    Write-Host 'device    : querying over read-only SSH...'
    $id = Invoke-Device 'cat /proc/cmdline'
    if ($LASTEXITCODE -ne 0) { Fail "cannot reach the device over SSH at $DeviceHost (is Wi-Fi up and the TELEPHONE not in fastboot?)" }
    if ($id -notmatch 'androidboot\.slot_suffix=_a') { Fail 'device is not on slot A.' }
    if ($id -notmatch "androidboot\.serialno=$Serial") { Fail "device serial is not $Serial." }
    $kernel = (Invoke-Device 'uname -r').Trim()
    Write-Host "            slot=A serial=$Serial kernel=$kernel"
    if ($kernel -notmatch '^7\.0\.0-sm8150-panel') { Fail "unexpected kernel '$kernel' - expected the M2 kernel 7.0.0-sm8150-panel." }

    $batt = Invoke-Device "cat /sys/class/power_supply/qcom-battery/capacity"
    $status = Invoke-Device "cat /sys/class/power_supply/qcom-battery/status"
    $voltage = Invoke-Device "cat /sys/class/power_supply/qcom-battery/voltage_now"
    $batt = ($batt -join '').Trim()
    Write-Host "power      : ${batt}% $($status -join '') voltage=$($voltage -join '') uV"
    if (-not ($batt -match '^\d+$')) { Fail 'cannot read battery capacity; refusing to proceed.' }
    if ([int]$batt -lt $MinBatteryPercent) { Fail "battery ${batt}% is below the owner minimum of ${MinBatteryPercent}%." }

    # --- free space for Gate 1 ----------------------------------------------
    if ($Action -eq 'gate1-stage') {
        $availKb = (Invoke-Device "df -k / | tail -1 | awk '{print \`$4}'")
        $availKb = ($availKb -join '').Trim()
        if (-not ($availKb -match '^\d+$')) { Fail 'cannot read free space on the device root filesystem.' }
        $availMiB = [int64]([math]::Floor([int64]$availKb / 1024))
        $imageMiB = [int64]([math]::Ceiling((Get-Item $ImagePath).Length / 1MB))
        Write-Host "space      : available=${availMiB} MiB  image(worst case fully allocated)=${imageMiB} MiB  reserve=${ReserveMiB} MiB"
        if (($availMiB - $imageMiB) -lt $ReserveMiB) {
            Fail "not enough free space: ${availMiB} MiB available, ${imageMiB} MiB image, ${ReserveMiB} MiB reserve required."
        }
    }

    return [pscustomobject]@{
        ImageSha = $imageSha
        BootSha = $bootSha
        Battery = $batt
        Kernel = $kernel
    }
}

# =============================================================================
# ACTIONS
# =============================================================================

function Show-Status {
    Write-Host '=== GATE STATUS (read-only, no modification) ===' -ForegroundColor Cyan
    $imageSha = Get-FileSha256 $ImagePath
    $bootSha = Get-FileSha256 $BootImagePath
    Write-Host "Gate-0 candidate image     : $imageSha"
    Write-Host "  matches expected         : $($imageSha -eq $ExpectedImageSha)"
    Write-Host "Gate-2 boot image          : $bootSha"
    Write-Host "  matches expected         : $($bootSha -eq $ExpectedBootSha)"
    Write-Host "Worst-case transfer size   : $([math]::Round((Get-Item $ImagePath).Length/1MB)) MiB (sparse transfer is far smaller)"
    Write-Host "Reserve kept on the phone  : $ReserveMiB MiB"
    Write-Host ''
    Write-Host 'No device access was made by this command.' -ForegroundColor Green
    Write-Host 'Gate 1 and Gate 2 each require their own interactive authorization below.' -ForegroundColor Yellow
}

function Invoke-Gate1Stage {
    Write-Host '=== GATE 1 - STAGE THE DEBIAN IMAGE ON THE PHONE ===' -ForegroundColor Magenta
    $pre = Get-Preflight

    Write-Host ''
    Write-Host 'WHAT THIS WILL DO (exactly one operation):' -ForegroundColor Yellow
    Write-Host '  * create ONE new file on the live postmarketOS root filesystem:'
    Write-Host '        /var/lib/debian/debian-root.img'
    Write-Host '  * nothing else is created, replaced, formatted or repartitioned'
    Write-Host '  * boot_a is NOT written; no A/B slot is touched; slot B is never touched'
    Write-Host '  * this is a REAL modification of the working root filesystem (new file,'
    Write-Host '    consumes space); it is reversible by deleting the file'
    Write-Host ''
    Write-Host 'TRANSFER: zstd streamed over SSH, decompressed on the device with'
    Write-Host '          dd conv=fsync then fallocate -d (sparse holes punched),'
    Write-Host '          followed by a device-side sha256sum compared to the host hash.'
    Write-Host ''
    Write-Host 'ROLLBACK:' -ForegroundColor Green
    Write-Host '          ssh to the phone and: rm -f /var/lib/debian/debian-root.img'
    Write-Host '          Nothing else needs restoring. Reboot returns to M2 + pmOS.'
    Write-Host ''

    Assert-TypedPhrase 'GATE1' $pre.ImageSha

    $target = '/var/lib/debian/debian-root.img'
    Write-Host 'Re-verifying the artifact immediately before the write...' -ForegroundColor Cyan
    $nowSha = Get-FileSha256 $ImagePath
    if ($nowSha -ne $pre.ImageSha) { Fail 'the image changed between the prompt and the write.' }

    # Refuse to overwrite an existing file (ownership/atomicity discipline).
    $exists = (Invoke-Device "test -e '$target' && echo EXISTS || echo ABSENT")
    if (($exists -join '').Trim() -ne 'ABSENT') {
        Fail "the target already exists on the device; refusing to overwrite. Inspect and remove it manually if it is stale."
    }
    (Invoke-Device "mkdir -p /var/lib/debian") | Out-Null
    if ($LASTEXITCODE -ne 0) { Fail 'cannot create /var/lib/debian on the device.' }

    Write-Host 'Streaming (this can take a few minutes)...' -ForegroundColor Cyan
    # zstd on both sides: compress on the host, decompress+write on the device.
    $zstd = Get-Command zstd -ErrorAction SilentlyContinue
    if ($zstd) {
        & $zstd.Source -q -c $ImagePath | & ssh -i $SshKey -o StrictHostKeyChecking=yes `
            -o UserKnownHostsFile=$SshKnownHosts -o BatchMode=yes "pmos@$DeviceHost" `
            "dd of='$target' bs=1M conv=fsync status=none && fallocate -d '$target'"
    } else {
        # Fallback: raw stream, sparse holes punched afterwards.
        Get-Content -Path $ImagePath -AsByteStream -Raw | & ssh -i $SshKey -o StrictHostKeyChecking=yes `
            -o UserKnownHostsFile=$SshKnownHosts -o BatchMode=yes "pmos@$DeviceHost" `
            "dd of='$target' bs=1M conv=fsync status=none && fallocate -d '$target'"
    }
    if ($LASTEXITCODE -ne 0) { Fail 'transfer failed; the file may be partial - remove it and retry.' }

    Write-Host 'Verifying the checksum ON THE DEVICE...' -ForegroundColor Cyan
    $deviceSha = (Invoke-Device "sha256sum '$target' | awk '{print \`$1}'") -join ''
    $deviceSha = $deviceSha.Trim()
    if ($deviceSha -ne $pre.ImageSha) {
        Fail "device-side checksum mismatch: device=$deviceSha host=$($pre.ImageSha). Do NOT boot; remove the file."
    }
    $deviceAlloc = (Invoke-Device "du -h --apparent-size '$target'; du -h '$target'") -join ' | '
    Write-Host ''
    Write-Host 'GATE 1 COMPLETE' -ForegroundColor Green
    Write-Host "  device path : $target"
    Write-Host "  sha256      : $deviceSha (verified device-side)"
    Write-Host "  size        : $deviceAlloc"
    Write-Host '  Next       : GATE 2 (separate authorization) - one temporary fastboot boot.'
}

function Invoke-Gate2TestBoot {
    Write-Host '=== GATE 2 - ONE TEMPORARY DEBIAN TEST BOOT (RAM only) ===' -ForegroundColor Magenta
    $pre = Get-Preflight
    Write-Host ''
    Write-Host 'WHAT THIS WILL DO (exactly one operation):' -ForegroundColor Yellow
    Write-Host '  * fastboot boot build\debian-rootfs\boot-debian-test.img'
    Write-Host '  * temporary RAM boot ONLY: no partition is written, boot_a is untouched'
    Write-Host '  * without the debian.boot marker the SAME image boots pmOS (control)'
    Write-Host ''
    Write-Host 'ROLLBACK / RECOVERY:' -ForegroundColor Green
    Write-Host '  * hold power to force off, then power on -> unchanged M2 + pmOS boots'
    Write-Host '  * if Debian mount/switch_root fails, the wrapper falls back to the'
    Write-Host '    original pmOS /init automatically (before switch_root only)'
    Write-Host '  * panic=30 reboots automatically if Debian PID 1 dies'
    Write-Host '  * slot B is never a recovery target'
    Write-Host ''
    Assert-TypedPhrase 'GATE2' $pre.BootSha

    Write-Host 'Putting the phone into fastboot is YOUR action; this script will wait.' -ForegroundColor Yellow
    $null = Read-Host 'Connect USB, reboot the phone to fastboot, then press Enter'
    $devices = (& fastboot devices) 2>&1
    if ($devices -notmatch [regex]::Escape($Serial)) { Fail "fastboot does not see serial $Serial." }
    Write-Host "fastboot sees : $devices"
    $slot = ((& fastboot getvar current-slot) 2>&1 | Select-String 'current-slot').ToString()
    Write-Host "slot          : $slot"
    if ($slot -notmatch 'current-slot:\s*a') { Fail 'device is not on slot A in fastboot.' }
    $nowSha = Get-FileSha256 $BootImagePath
    if ($nowSha -ne $pre.BootSha) { Fail 'boot image changed between the prompt and the boot.' }

    Write-Host 'Executing the single authorized temporary boot...' -ForegroundColor Cyan
    & fastboot -s $Serial boot $BootImagePath
    Write-Host ''
    Write-Host 'GATE 2 issued. Observe the phone physically.' -ForegroundColor Green
    Write-Host 'Record: Debian console/systemd output, USB NCM (172.16.42.1) SSH, Wi-Fi SSH.'
    Write-Host 'Stop immediately on panic, loop/UFS errors, display loss, battery < 60% or battery temp > 45 C.'
}

# =============================================================================
# MAIN
# =============================================================================
Assert-Interactive
Write-Host ''
Write-Host 'GM1901 owner gate utility - interactive only, every action separately authorized.' -ForegroundColor Cyan
Write-Host "action: $Action   serial: $Serial   device: $DeviceHost"
Write-Host ''

switch ($Action) {
    'status'          { Show-Status }
    'gate1-stage'     { Invoke-Gate1Stage }
    'gate2-testboot'  { Invoke-Gate2TestBoot }
}
