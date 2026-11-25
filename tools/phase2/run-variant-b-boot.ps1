# Phase 2 Variant B - single authorized RAM-boot launcher (PREPARED, NOT AUTHORIZED).
#
# Same guard rails as the Control A launcher, with the Variant B image hash and a
# pre-boot session snapshot (btime + ro.boot.diagtest) so the observer can tell
# the existing Control A session from any session created by this boot.
#
# It performs the immediate pre-flight checks, enters the bootloader, issues
# EXACTLY ONE `fastboot boot` and writes the observation anchor at the moment the
# fastboot "Booting OKAY" line is read. It never flashes, erases or changes slots
# and refuses to run twice (the anchor file is the one-shot guard).
#
# Usage:
#   powershell -File tools/phase2/run-variant-b-boot.ps1 -PreflightOnly   # dry run
#   powershell -File tools/phase2/run-variant-b-boot.ps1                  # real run (needs authorization)
#
# Exit codes: 0 ok, 2 already attempted, 3 image hash/size, 4 adb/identity,
#             5 battery, 6 build/slot/boot_completed, 7 fastboot not ready,
#             8 getvar check failed, 9 boot command produced no "Booting OKAY".

param(
    [string]$ImagePath = "artifacts/pmos/2026-11-20-diag/variant-b-cpuq.img",
    [string]$ExpectedSha256 = "4aa91cd6c90f11b6c1c130629fd1b6eb44583506acc0d8dc43e94bb47aeb8c34",
    [string]$Serial = "37d5a1f7",
    [string]$OutDir = "artifacts/phase2/variant-b-run",
    [int]$MinBatteryPercent = 95,
    [int]$MinBatteryMv = 4000,
    [switch]$PreflightOnly
)

# Native commands (adb/fastboot) write informational lines to stderr; explicit
# checks below handle failures, so keep Continue for native calls.
$ErrorActionPreference = "Continue"

# ---------------------------------------------------------------- tool paths
$pt = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"
$fb = Join-Path $pt "fastboot.exe"

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$logPath = Join-Path $OutDir "boot-command.txt"
$anchorFile = Join-Path $OutDir "boot-anchor.json"

function L([string]$s) {
    $stamp = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss.fffzzz")
    "$stamp $s" | Out-File -FilePath $logPath -Append -Encoding utf8
}

function Fail([int]$code, [string]$msg) {
    L ("ABORT code=$code :: " + $msg)
    Write-Host ("ABORT ($code): " + $msg)
    exit $code
}

L "=================== run-variant-b-boot.ps1 ==================="
L ("PREFLIGHT_ONLY=" + [bool]$PreflightOnly)
L ("image=" + $ImagePath)
L ("expected_sha256=" + $ExpectedSha256)

if (-not (Test-Path $ImagePath)) { Fail 3 "image not found: $ImagePath" }
if (-not (Test-Path $adb)) { Fail 4 "adb not found: $adb" }
if (-not (Test-Path $fb)) { Fail 4 "fastboot not found: $fb" }

if (Test-Path $anchorFile) { Fail 2 "one boot attempt was already made (anchor exists: $anchorFile)" }

# ---------------------------------------------------------------- 1. image
$img = Get-Item $ImagePath
$sha = (Get-FileHash $ImagePath -Algorithm SHA256).Hash.ToLower()
if ([int64]$img.Length -ne 78893056) { Fail 3 ("image size {0} != 78893056" -f $img.Length) }
if ($sha -ne $ExpectedSha256.ToLower()) { Fail 3 ("image sha256 {0} != {1}" -f $sha, $ExpectedSha256.ToLower()) }
L ("IMAGE_OK size={0} sha256={1}" -f $img.Length, $sha)

# Header v2 `id` identity check: the vendor/stale value is unchanged from the
# successfully booted Control A image (docs/phase2-variant-b-id-investigation.md).
# This is an identity/audit check, NOT a recomputation: the stock image does not
# follow the AOSP SHA-1 algorithm, so writing an AOSP digest here would be wrong.
$ExpectedStoredId = "d8beceae87bfb28d4a1b704937740ffb41403c65"
$idBytes = New-Object byte[] 20
$fs = [System.IO.File]::OpenRead((Resolve-Path $ImagePath).Path)
try {
    [void]$fs.Seek(576, [System.IO.SeekOrigin]::Begin)
    $read = $fs.Read($idBytes, 0, 20)
} finally { $fs.Dispose() }
$storedId = -join ($idBytes | ForEach-Object { $_.ToString("x2") })
if ($read -ne 20) { Fail 3 ("could not read the 20-byte id field (read {0})" -f $read) }
if ($storedId -ne $ExpectedStoredId) {
    Fail 3 ("stored id {0} != expected vendor value {1}" -f $storedId, $ExpectedStoredId)
}
L ("ID_OK stored_id={0} (vendor value, unchanged vs Control A; AOSP digest would be 5c98c5b5...)" -f $storedId)

# ---------------------------------------------------------------- 2. device
$adbText = ((& $adb devices 2>&1) -join "`n")
if (-not ($adbText -match ([regex]::Escape($Serial) + "\s+device"))) {
    Fail 4 ("device {0} not in 'device' state: {1}" -f $Serial, ($adbText -replace "`n", " | "))
}
$build = ((& $adb -s $Serial shell "getprop ro.build.version.incremental" 2>&1) -join "").Trim()
$slot = ((& $adb -s $Serial shell "getprop ro.boot.slot_suffix" 2>&1) -join "").Trim()
$bootDone = ((& $adb -s $Serial shell "getprop sys.boot_completed" 2>&1) -join "").Trim()
$preDiag = ((& $adb -s $Serial shell "getprop ro.boot.diagtest" 2>&1) -join "").Trim()
$preBtLine = ((& $adb -s $Serial shell "grep btime /proc/stat" 2>&1) -join "").Trim()
$preBt = if ($preBtLine -match "btime\s+(\d+)") { [int64]$Matches[1] } else { $null }
$preBtIso = if ($null -ne $preBt) {
    ([datetimeoffset]::FromUnixTimeSeconds($preBt)).ToOffset([timespan]::FromHours(5)).ToString("yyyy-MM-ddTHH:mm:sszzz")
} else { "" }
$battText = ((& $adb -s $Serial shell "dumpsys battery" 2>&1) -join "`n")
$level = if ($battText -match "level:\s*(\d+)") { [int]$Matches[1] } else { -1 }
$usbPowered = ($battText -match "USB powered:\s*true")

$preMsg = "PRE_SESSION build={0} slot={1} boot_completed={2} diagtest='{3}' btime={4} ({5}) battery={6}% usb={7}" -f $build, $slot, $bootDone, $preDiag, $preBt, $preBtIso, $level, $usbPowered
L $preMsg

if ($build -ne "6837089661") { Fail 6 ("unexpected build {0}" -f $build) }
if ($slot -ne "_b") { Fail 6 ("unexpected slot {0}" -f $slot) }
if ($bootDone -ne "1") { Fail 6 ("sys.boot_completed={0} (Android not fully up)" -f $bootDone) }
if ($level -lt $MinBatteryPercent) { Fail 5 ("battery {0}% < {1}%" -f $level, $MinBatteryPercent) }
if (-not $usbPowered) { Fail 5 "device is not USB powered" }
if ($null -eq $preBt) { Fail 6 "could not read the pre-boot session btime" }
L ("PRECHECKS_OK pre_btime={0} pre_diagtest='{1}'" -f $preBt, $preDiag)

if ($PreflightOnly) {
    L "DRY_RUN: preflight passed; no reboot, no boot, no device state change"
    Write-Host "Preflight-only run: PASS. No reboot and no boot were performed."
    exit 0
}

# ---------------------------------------------------------------- 3. bootloader
L "STEP adb reboot bootloader"
& $adb -s $Serial reboot bootloader 2>&1 | ForEach-Object { L ("adb| " + $_) }

$fbReady = $false
$waited = 0
for ($i = 0; $i -lt 30; $i++) {
    Start-Sleep -Seconds 1
    $waited = $i + 1
    $txt = ((& $fb devices 2>&1) -join "`n")
    if ($txt -match ([regex]::Escape($Serial) + "\s+fastboot")) { $fbReady = $true; break }
}
if (-not $fbReady) { Fail 7 ("fastboot device did not appear within 30 s (waited {0} s)" -f $waited) }
L ("FASTBOOT_READY after {0} s" -f $waited)

# ---------------------------------------------------------------- 4. getvars
$gv = @{}
foreach ($g in @("current-slot", "battery-voltage", "unlocked", "secure")) {
    $out = ((& $fb -s $Serial getvar $g 2>&1) -join " ")
    $gv[$g] = $out
    L ("GETVAR {0} -> {1}" -f $g, $out)
}
if ($gv["current-slot"] -notmatch "current-slot:\s*b") { Fail 8 ("current-slot is not b: " + $gv["current-slot"]) }
if ($gv["unlocked"] -notmatch "unlocked:\s*yes") { Fail 8 ("bootloader is not unlocked: " + $gv["unlocked"]) }
$voltMv = 0
if ($gv["battery-voltage"] -match "battery-voltage:\s*(\d+)") { $voltMv = [int]$Matches[1] }
if ($voltMv -lt $MinBatteryMv) { Fail 8 ("battery-voltage {0} mV < {1} mV" -f $voltMv, $MinBatteryMv) }
L ("FASTBOOT_PRECHECKS_OK slot=b unlocked=yes battery_mv={0}" -f $voltMv)

# ---------------------------------------------------------------- 5. the boot
$bootStart = Get-Date
L ("BOOT_CMD_START {0}" -f $bootStart.ToString("o"))
$lines = New-Object System.Collections.ArrayList
$bootingAt = $null
& $fb -s $Serial boot $ImagePath 2>&1 | ForEach-Object {
    $line = "$_"
    [void]$lines.Add($line)
    L ("fastboot| " + $line)
    if ($null -eq $bootingAt -and $line -match "Booting\s+OKAY") {
        $bootingAt = Get-Date
        L ("ANCHOR_SET {0} (fastboot Booting OKAY)" -f $bootingAt.ToString("o"))
    }
}
$fbExit = $LASTEXITCODE
$bootEnd = Get-Date
L ("BOOT_CMD_END exit={0} elapsed={1}s" -f $fbExit, [math]::Round(($bootEnd - $bootStart).TotalSeconds, 2))

$anchor = [ordered]@{
    variant            = "B"
    image              = (Resolve-Path $ImagePath).Path
    sha256             = $sha
    size               = [int64]$img.Length
    serial             = $Serial
    pre_session        = [ordered]@{ build = $build; slot = $slot; diagtest = $preDiag; btime_epoch = $preBt; btime_local = $preBtIso }
    boot_command_start = $bootStart.ToString("o")
    bootingOkAt        = $(if ($bootingAt) { $bootingAt.ToString("o") } else { $null })
    boot_command_end   = $bootEnd.ToString("o")
    exit_code          = $fbExit
    anchor_source      = $(if ($bootingAt) { "fastboot_Booting_OKAY_line" } else { "none" })
    cmdline_token      = "androidboot.diagtest=1"
    dtb_change         = "FDT #4 /__symbols__ CPU0 -> CPUQ (1 byte)"
    output             = @($lines)
}
$anchorJson = $anchor | ConvertTo-Json -Depth 6
[System.IO.File]::WriteAllText((Join-Path (Resolve-Path $OutDir).Path "boot-anchor.json"),
    $anchorJson, (New-Object System.Text.UTF8Encoding($false)))
L ("ANCHOR_WRITTEN {0}" -f $anchorFile)

if (-not $bootingAt) {
    L "NO_ANCHOR: fastboot never printed 'Booting OKAY'"
    Write-Host "Boot command produced no 'Booting OKAY' line. One attempt consumed; no retry."
    exit 9
}
Write-Host ("Booting OKAY observed at {0}. Anchor written to {1}." -f $bootingAt.ToString("o"), $anchorFile)
exit 0
