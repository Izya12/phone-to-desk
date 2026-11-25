# Phase 2 Control A - preflight verification (read-only).
#
# Verifies the image, the device identity and the recovery prerequisites, then
# PRINTS the exact command that a human operator may run. It never boots,
# flashes, erases or reboots anything.
#
# Usage:
#   powershell -File tools/phase2/preflight.ps1
#   powershell -File tools/phase2/preflight.ps1 -ImagePath <path> -ExpectedSha256 <hash>

param(
    [string]$ImagePath = "artifacts/pmos/2026-11-20-diag/control-a-diagtest.img",
    [string]$ExpectedSha256 = "4b7c2b53ae8281492ce2900bf1ce19d9fd284f96a7d65a5e8ce24f37f57ddae5",
    [string]$Serial = "37d5a1f7",
    [int]$MinBatteryPercent = 95
)

$ErrorActionPreference = "Stop"
$pt = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"
$fb = Join-Path $pt "fastboot.exe"
$fail = 0

function Check([string]$Name, [bool]$Ok, [string]$Detail) {
    $tag = if ($Ok) { "PASS" } else { "FAIL" }
    Write-Host ("  [{0}] {1,-44} {2}" -f $tag, $Name, $Detail)
    if (-not $Ok) { $script:fail++ }
}

Write-Host "=============================================================="
Write-Host "Phase 2 Control A - preflight (no device state is changed)"
Write-Host "=============================================================="

# ---- 1. image ------------------------------------------------------------
Write-Host "Image"
if (Test-Path $ImagePath) {
    $img = Get-Item $ImagePath
    $sha = (Get-FileHash $ImagePath -Algorithm SHA256).Hash.ToLower()
    Check "image exists" $true ("{0} B" -f $img.Length)
    Check "image size is stock original_image_size" ($img.Length -eq 78893056) ("{0} B (expected 78893056)" -f $img.Length)
    Check "image sha256 matches the approved value" ($sha -eq $ExpectedSha256.ToLower()) $sha
} else {
    Check "image exists" $false $ImagePath
}

# ---- 2. device identity (read-only) -------------------------------------
Write-Host "Device"
$adbOut = (& $adb devices 2>&1) -join "`n"
$authorized = $adbOut -match "$Serial\s+device"
Check "adb authorized for $Serial" $authorized ($adbOut.Trim() -replace "`n", " | ")

if ($authorized) {
    $props = @{}
    foreach ($p in @("ro.build.version.incremental", "ro.boot.slot_suffix", "ro.build.version.release",
                     "ro.boot.verifiedbootstate", "ro.boot.diagtest")) {
        $props[$p] = ((& $adb -s $Serial shell "getprop $p" 2>&1) -join "").Trim()
    }
    $boot = ((& $adb -s $Serial shell "getprop sys.boot_completed" 2>&1) -join "").Trim()
    $batt = ((& $adb -s $Serial shell "dumpsys battery" 2>&1) -join "`n")
    $level = if ($batt -match "level:\s*(\d+)") { [int]$Matches[1] } else { -1 }
    $usb = $batt -match "USB powered:\s*true"

    Check "Android build is 6837089661" ($props["ro.build.version.incremental"] -eq "6837089661") $props["ro.build.version.incremental"]
    Check "slot is _b" ($props["ro.boot.slot_suffix"] -eq "_b") $props["ro.boot.slot_suffix"]
    Check "Android reports release 15" ($props["ro.build.version.release"] -eq "15") $props["ro.build.version.release"]
    Check "sys.boot_completed = 1" ($boot -eq "1") $boot
    Check ("battery >= {0} %" -f $MinBatteryPercent) ($level -ge $MinBatteryPercent) ("{0} %" -f $level)
    Check "USB powered" $usb ("{0}" -f $usb)
    Check "ro.boot.diagtest is absent before the run" ($props["ro.boot.diagtest"] -eq "") ("current value: '" + $props["ro.boot.diagtest"] + "'")
}

# ---- 3. host tools ------------------------------------------------------
Write-Host "Host"
Check "fastboot.exe present" (Test-Path $fb) $fb
Check "adb.exe present" (Test-Path $adb) $adb
$fbOut = (& $fb devices 2>&1) -join "`n"
Check "no fastboot device before the run" (-not ($fbOut -match "\S+\s+fastboot")) ($fbOut.Trim())

# ---- 4. printed plan (NOT executed) ------------------------------------
Write-Host ""
Write-Host "Operator plan (needs separate explicit owner authorization):"
Write-Host ("  1) adb -s {0} reboot bootloader" -f $Serial)
Write-Host ("  2) fastboot -s {0} getvar current-slot; getvar battery-voltage; getvar unlocked; getvar secure" -f $Serial)
Write-Host ("  3) fastboot -s {0} boot {1}" -f $Serial, $ImagePath)
Write-Host "     expected output ends with: Sending 'boot.img' (...) OKAY / Booting OKAY"
Write-Host ("  4) start tools/phase2/observe.ps1 immediately (t+0 = the moment Booting OKAY returns);")
Write-Host "     it polls fastboot/adb/USB and prints PHOTO REQUIRED prompts at t+0/5/15/30/60/120."
Write-Host "  5) recovery: see docs/phase2-control-a-runbook.md"
Write-Host ""
Write-Host ("Preflight result: {0}" -f ($(if ($fail -eq 0) { "PASS" } else { "FAIL ($fail)" })))
if ($fail -ne 0) { exit 1 }
