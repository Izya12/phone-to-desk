# Phase 2 Control A - safe Android recovery (no writes, no reboot of the test image).
#
# Behaviour:
#   1. If ADB already shows the device: report recovered, do nothing.
#   2. If the phone is in fastboot: send `fastboot reboot` (recovery only) and wait
#      for Android.
#   3. If the phone is not on USB at all: wait, then instruct the owner to power
#      cycle physically. Never issues flash/erase/set_active/oem commands.
#
# Usage:
#   powershell -File tools/phase2/recover-android.ps1
#   powershell -File tools/phase2/recover-android.ps1 -OutDir artifacts/phase2/control-a-run

param(
    [string]$Serial = "37d5a1f7",
    [int]$WaitSeconds = 150,
    [string]$OutDir = "artifacts/phase2/control-a-run"
)

$ErrorActionPreference = "Continue"

# --- explicit tool paths ----------------------------------------------------
$pt = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"
$fb = Join-Path $pt "fastboot.exe"

$logPath = Join-Path $OutDir "recovery.txt"
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function L([string]$s) {
    $stamp = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss.fffzzz")
    "$stamp $s" | Out-File -FilePath $logPath -Append -Encoding utf8
    Write-Host $s
}

function Adb-Online {
    $t = ((& $adb devices 2>&1) -join "`n")
    return ($t -match ([regex]::Escape($Serial) + "\s+device"))
}

function Fastboot-Online {
    $t = ((& $fb devices 2>&1) -join "`n")
    return ($t -match ([regex]::Escape($Serial) + "\s+fastboot"))
}

L "===== recover-android.ps1 ====="

if (Adb-Online) {
    $build = ((& $adb -s $Serial shell "getprop ro.build.version.incremental" 2>&1) -join "").Trim()
    L "RESULT already_recovered: adb device online, build=$build (no action needed)"
    exit 0
}

$waited = 0
while ($waited -lt 20) {
    if (Fastboot-Online) { break }
    if (Adb-Online) {
        L "RESULT recovered_by_itself: adb appeared after ${waited}s"
        exit 0
    }
    Start-Sleep -Seconds 2
    $waited += 2
}

if (Fastboot-Online) {
    L "STATE fastboot device present -> issuing fastboot reboot (recovery only)"
    $out = ((& $fb -s $Serial reboot 2>&1) -join " ")
    L ("fastboot reboot -> " + $out)
    $elapsed = 0
    while ($elapsed -lt $WaitSeconds) {
        Start-Sleep -Seconds 3
        $elapsed += 3
        if (Adb-Online) {
            $build = ((& $adb -s $Serial shell "getprop ro.build.version.incremental" 2>&1) -join "").Trim()
            $slot = ((& $adb -s $Serial shell "getprop ro.boot.slot_suffix" 2>&1) -join "").Trim()
            $done = ((& $adb -s $Serial shell "getprop sys.boot_completed" 2>&1) -join "").Trim()
            L ("RESULT recovered_by_fastboot_reboot after ${elapsed}s: build=$build slot=$slot boot_completed=$done")
            exit 0
        }
    }
    L "RESULT fastboot_reboot_sent_but_adb_absent_within_wait"
    exit 2
}

L "STATE neither adb nor fastboot device is visible."
Write-Host ""
Write-Host "OWNER ACTION REQUIRED (physical, no writes involved):"
Write-Host "  1) Hold Power ~10-15 s to force power off; wait 5 s."
Write-Host "  2) Power the phone on and wait up to 120 s."
Write-Host "  3) If Android does not start, enter the bootloader with Vol Up + Vol Down + Power (~10 s),"
Write-Host "     then re-run this script."
Write-Host "Do NOT flash, erase or change slots. Phase 2 made no partition writes."

$elapsed = 0
while ($elapsed -lt $WaitSeconds) {
    Start-Sleep -Seconds 3
    $elapsed += 3
    if (Adb-Online) {
        L ("RESULT owner_recovered_android after ${elapsed}s")
        exit 0
    }
    if (Fastboot-Online) {
        L "STATE fastboot appeared after owner action; run this script again to reboot into Android"
        exit 3
    }
}
L "RESULT no_device_after_owner_action"
exit 4
