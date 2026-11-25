#requires -Version 5.1
<#
.SYNOPSIS
    GATE 0 offline validation for the OnePlus 7 GM1901 native Debian 13
    migration.  Runs the arm64 Docker validator that executes
    tools/debian-migration/validation/validate-offline.sh and prints a PASS/FAIL
    table with an exit code.

.DESCRIPTION
    This wrapper is the only thing the owner has to run.  It:
      1. verifies Docker is available,
      2. builds the arm64 validator image once (needs internet; cached afterwards),
      3. runs the harness with a privileged arm64 container so the Debian ext4
         image can be mounted read-only and its aarch64 rootfs chrooted,
      4. writes a timestamped report under
         artifacts\debian-migration\validation\run-<UTC>\.

    The Debian image is NEVER modified: it is mounted read-only and all
    dpkg/apt/systemd checks run in a throw-away overlay.  No device writes, no
    reboot, no fastboot.  The optional -DevicePreflight only reads over SSH.

.PARAMETER Image
    Debian rootfs image path (repo-relative or absolute). Default from
    expected.env: build/debian-rootfs/debian-root.img

.PARAMETER BootImage
    Temporary boot image path. Default: build/debian-rootfs/boot-debian-test.img

.PARAMETER RootfsTar
    rootfs.tar fallback path. Default: build/debian-rootfs/rootfs.tar

.PARAMETER UnitsDir
    Produced systemd unit files. Default: tools/debian-migration/systemd

.PARAMETER DevicePreflight
    Also run the read-only SSH preflight against the phone (kernel release,
    active slot, battery level/temperature, module count, free space).  Requires
    .sshwork\id_ed25519 + .sshwork\known_hosts.displayport.  Read-only: no sudo,
    no reboot, no fastboot.  Fails once and does not retry if SSH is down.

.PARAMETER TransferVerify
    Run AFTER the owner-authorized GATE 1 transfer.  Reads the file on the phone
    over SSH (sha256sum/stat/df) and compares it with the host artifact; fails if
    the transfer is incomplete/corrupted or the free-space reserve is gone.
    Read-only, no writes.

.PARAMETER TransferPath
    Device path of the staged Debian image for -TransferVerify.
    Default: /var/lib/debian/debian-root.img

.PARAMETER HostFreeBytes
    Host drive free space to use for the GATE 1 cost/impact line.  Measured
    automatically from the repository drive when omitted; the SPACE-2 row is
    NOT AVAILABLE if measurement is impossible.

.PARAMETER SkipFsck
    Skip e2fsck (useful for a fast iteration while the build is still changing;
    NEVER accept GATE 0 with the fsck skipped).

.PARAMETER OutDir
    Output directory override (repo-relative or absolute).

.PARAMETER RebuildValidatorImage
    Force a rebuild of the arm64 validator image.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -DevicePreflight

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\validate-offline.ps1 -TransferVerify

.NOTES
    GATE 0 only: this harness never authorizes GATE 1 (device write), GATE 2
    (temporary fastboot boot), GATE 3/4 (in-Debian validation) or GATE 5
    (permanent deployment).  No Debian boot is claimed until it is verified on
    the device.  See docs/debian-migration/reversible-test-plan.md.
    Exit codes: 0 = GATE 0 PASS, 1 = FAIL, 2 = INCOMPLETE (artifacts missing /
    NOT AVAILABLE rows), 3 = harness error.
#>
[CmdletBinding()]
param(
    [string]$Image,
    [string]$BootImage,
    [string]$RootfsTar,
    [string]$UnitsDir,
    [switch]$DevicePreflight,
    [switch]$TransferVerify,
    [string]$TransferPath = "/var/lib/debian/debian-root.img",
    [switch]$SkipFsck,
    [switch]$SkipWrapperLab,
    [string]$OutDir,
    [long]$HostFreeBytes = 0,
    [switch]$RebuildValidatorImage,
    [string]$DockerImage = "gm1901-debian-validator:trixie"
)

$ErrorActionPreference = "Continue"   # docker writes progress/errors to stderr; explicit checks below handle failures

function Fail([string]$msg) {
    Write-Host "ERROR: $msg" -ForegroundColor Red
    exit 3
}

$repo = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..")).Path
$harness = Join-Path $repo "tools\debian-migration\validation\validate-offline.sh"
$dockerfile = Join-Path $PSScriptRoot "Dockerfile.validator"
if (-not (Test-Path $harness)) { Fail "harness script not found: $harness" }
if (-not (Test-Path $dockerfile)) { Fail "Dockerfile.validator not found: $dockerfile" }

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) {
    Fail "docker is not on PATH. Install Docker Desktop (or use a Linux host with Docker)."
}
$null = & docker version --format '{{.Server.Version}}' 2>&1
if ($LASTEXITCODE -ne 0) {
    Fail "the Docker daemon is not reachable. Start Docker Desktop and retry."
}

# --- validator image (build once) -------------------------------------------
$null = & docker image inspect $DockerImage 2>&1
$imageMissing = ($LASTEXITCODE -ne 0)
if ($RebuildValidatorImage -or $imageMissing) {
    Write-Host "Building arm64 validator image '$DockerImage' (needs internet, ~1 min)..." -ForegroundColor Cyan
    & docker build --platform linux/arm64 -t $DockerImage -f $dockerfile $PSScriptRoot
    if ($LASTEXITCODE -ne 0) { Fail "validator image build failed" }
}

# --- container arguments -----------------------------------------------------
function ToContainerPath([string]$p) {
    if ([string]::IsNullOrWhiteSpace($p)) { return $null }
    if ($p -match '^/work/') { return $p }
    if ([System.IO.Path]::IsPathRooted($p)) {
        $full = [System.IO.Path]::GetFullPath($p)
        if ($full.StartsWith($repo, [System.StringComparison]::OrdinalIgnoreCase)) {
            return "/work" + $full.Substring($repo.Length).Replace("\", "/")
        }
        return $full
    }
    return "/work/" + $p.Replace("\", "/")
}

# HOST-SAFETY: unique, run-generated name; never operate on foreign containers.
$MainName = "gm1901-validator-main-$PID"
$EvidenceDir = Join-Path $repo "artifacts\debian-migration\validation"
New-Item -ItemType Directory -Force -Path $EvidenceDir | Out-Null
$PsBefore = Join-Path $EvidenceDir ("docker-ps-before-" + (Get-Date -Format "yyyyMMddTHHmmssZ") + ".txt")
$PsAfter  = Join-Path $EvidenceDir ("docker-ps-after-"  + (Get-Date -Format "yyyyMMddTHHmmssZ") + ".txt")
(& docker ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}' 2>&1) | Sort-Object | Set-Content -Path $PsBefore -Encoding utf8

$dockerArgs = @(
    "run", "--rm", "--privileged",
    "--platform", "linux/arm64",
    "--name", $MainName,
    "-e", "DMI_VALIDATOR_IN_CONTAINER=1",
    "-e", "WORKSPACE=/work"
)

# --- runtime wrapper lab (tiny privileged arm64 alpine container) -------------
# Runs the SHIPPED /init.debian against loop-device fixtures before the main
# validator, then the validator consumes <labDir>/results.tsv as LAB-* rows.
$labContainerDir = $null
if (-not $SkipWrapperLab) {
    $labName = "wrapper-lab-" + (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
    $labHost = Join-Path $repo "artifacts\debian-migration\validation\$labName"
    Write-Host ""
    Write-Host "---- storage-wrapper runtime lab (owner requirement 1-5) ----" -ForegroundColor Cyan
    & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot "wrapper-lab.ps1") -OutDir $labHost | Out-Host
    if (Test-Path (Join-Path $labHost "results.tsv")) {
        $labContainerDir = "/work/artifacts/debian-migration/validation/$labName"
    } else {
        Write-Host "WARN: wrapper lab produced no results; LAB rows will be NOT AVAILABLE" -ForegroundColor Yellow
    }
} else {
    Write-Host "WARN: -SkipWrapperLab set; LAB rows will be NOT AVAILABLE" -ForegroundColor Yellow
}

$envPairs = @{}
if ($Image)     { $envPairs["IMAGE"] = ToContainerPath $Image }
if ($BootImage) { $envPairs["BOOT_IMAGE"] = ToContainerPath $BootImage }
if ($RootfsTar) { $envPairs["ROOTFS_TAR"] = ToContainerPath $RootfsTar }
if ($UnitsDir)  { $envPairs["UNITS_DIR"] = ToContainerPath $UnitsDir }
if ($OutDir)    { $envPairs["OUT_DIR"] = ToContainerPath $OutDir }
if ($DevicePreflight) { $envPairs["DEVICE_PREFLIGHT"] = "1" }
if ($TransferVerify) {
    $envPairs["TRANSFER_VERIFY"] = "1"
    $envPairs["TRANSFER_PATH"] = $TransferPath
}
if ($SkipFsck)        { $envPairs["SKIP_FSCK"] = "1" }
if ($labContainerDir) { $envPairs["WRAPPER_LAB_DIR"] = $labContainerDir }

# Host free space (for the GATE 1 cost/impact line and reserve assertion). If the
# caller did not supply it, measure it from the drive that holds the repository.
if ($HostFreeBytes -le 0) {
    try {
        $root = [System.IO.Path]::GetPathRoot($repo)
        $HostFreeBytes = (New-Object System.IO.DriveInfo($root)).AvailableFreeSpace
    } catch {
        Write-Host "WARN: could not measure host free space ($($_.Exception.Message)); SPACE-2 will be NOT AVAILABLE" -ForegroundColor Yellow
    }
}
if ($HostFreeBytes -gt 0) { $envPairs["HOST_FREE_BYTES"] = "$HostFreeBytes" }

# --- host-side sparse/allocation measurement (Windows authoritative value) ---
# The Linux container sees a bind-mounted NTFS file whose st_blocks says "fully
# allocated"; the WINDOWS host is authoritative for sparse accounting.  Pass the
# real allocated size so IMG-3 and the GATE-1 cost math report both the worst
# case (fully allocated) and the expected sparse case.
$winImagePath = $null
if ($Image) {
    $cand = if ([System.IO.Path]::IsPathRooted($Image)) { $Image } else { Join-Path $repo $Image }
    if (Test-Path $cand) { $winImagePath = $cand }
} else {
    foreach ($rel in @("build\debian-rootfs\debian-root1.img", "build\debian-rootfs\debian-root.img")) {
        $cand = Join-Path $repo $rel
        if (Test-Path $cand) { $winImagePath = $cand; break }
    }
}
if ($winImagePath) {
    try {
        if (-not ("Gm1901Win32" -as [type])) {
            Add-Type -Namespace Gm1901 -Name Win32 -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("kernel32.dll", CharSet=System.Runtime.InteropServices.CharSet.Unicode)]
public static extern uint GetCompressedFileSizeW(string lpFileName, out uint lpFileSizeHigh);
'@
        }
        $high = [uint32]0
        $low = [Gm1901.Win32]::GetCompressedFileSizeW($winImagePath, [ref]$high)
        if ($low -ne 0xFFFFFFFF) {
            $alloc = ([uint64]$high -shl 32) -bor [uint64]$low
            $envPairs["HOST_IMAGE_ALLOCATED_BYTES"] = "$alloc"
            $envPairs["HOST_IMAGE_ALLOC_METHOD"] = "GetCompressedFileSizeW"
            $sparseRaw = (& fsutil sparse queryflag $winImagePath 2>&1 | Out-String).Trim()
            if ($sparseRaw) { $envPairs["HOST_IMAGE_SPARSE_QUERY"] = ($sparseRaw -replace "\r?\n", "; ") }
            Write-Host ("host allocation: {0:N0} B (apparent {1:N0} B) via GetCompressedFileSizeW" -f $alloc, (Get-Item $winImagePath).Length)
        }
    } catch {
        Write-Host "WARN: host-side allocation measurement failed: $($_.Exception.Message)"
    }
}

foreach ($k in $envPairs.Keys) { $dockerArgs += @("-e", "$k=$($envPairs[$k])") }

$dockerArgs += @(
    "-v", "${repo}:/work",
    $DockerImage,
    "bash", "/work/tools/debian-migration/validation/validate-offline.sh"
)

Write-Host "GATE 0 offline validation" -ForegroundColor Cyan
Write-Host "  repo      : $repo"
Write-Host "  container : $DockerImage (linux/arm64, privileged, image mounted read-only)"
Write-Host ""

& docker @dockerArgs
$rc = $LASTEXITCODE
(& docker ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}' 2>&1) | Sort-Object | Set-Content -Path $PsAfter -Encoding utf8
$beforeIds = @(Get-Content $PsBefore | ForEach-Object { ($_ -split "\|")[0] } | Where-Object { $_ })
$afterIds = @(Get-Content $PsAfter | ForEach-Object { ($_ -split "\|")[0] } | Where-Object { $_ })
$vanished = @($beforeIds | Where-Object { $afterIds -notcontains $_ })
if ($vanished.Count -eq 0) {
    Write-Host "HOST-SAFETY: no foreign container disappeared during the main run." -ForegroundColor Green
} else {
    Write-Host "HOST-SAFETY WARNING: container id(s) present before are missing after: $($vanished -join ', '); see $PsBefore / $PsAfter" -ForegroundColor Red
}

Write-Host ""
switch ($rc) {
    0 { Write-Host "GATE 0 PASS: all automatable offline checks passed. GATE 1 (device write) still needs SEPARATE owner authorization." -ForegroundColor Green }
    1 { Write-Host "GATE 0 FAIL: at least one check failed. Do NOT proceed to any hardware gate." -ForegroundColor Red }
    2 { Write-Host "GATE 0 INCOMPLETE: no failures, but artifacts are still missing (NOT AVAILABLE rows). Re-run when they exist." -ForegroundColor Yellow }
    default { Write-Host "Harness error (exit $rc). See the log above." -ForegroundColor Red }
}
Write-Host "Report: artifacts\debian-migration\validation\ (LATEST_RUN.txt points at the newest run)"
exit $rc
