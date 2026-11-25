# Phase 2 post-run Android evidence capture (read-only).
#
# Records the property set that decides the Control A question, plus the boot
# history and device identity, into a single timestamped file. Safe to run at any
# time after Android is back; it never changes device state.
#
# Usage:
#   powershell -File tools/phase2/collect-android.ps1 -OutFile artifacts/phase2/control-a-run/android-after.txt

param(
    [string]$Serial = "37d5a1f7",
    [string]$OutFile = "artifacts/phase2/control-a-run/android-after.txt"
)

$ErrorActionPreference = "Continue"
$pt = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $OutFile) | Out-Null
$lines = New-Object System.Collections.ArrayList
function Add-Line([string]$s) { [void]$lines.Add($s) }

Add-Line "Phase 2 Android evidence capture"
Add-Line ("captured_local : " + (Get-Date).ToString("yyyy-MM-ddTHH:mm:sszzz"))
Add-Line ("serial         : " + $Serial)
Add-Line ("adb devices    : " + (((& $adb devices -l 2>&1) -join " ").Trim()))
Add-Line ""

$keys = @(
    "ro.boot.diagtest", "sys.boot_completed", "ro.build.version.incremental",
    "ro.build.version.release", "ro.build.version.sdk", "ro.boot.slot_suffix",
    "ro.boot.bootreason", "sys.boot.reason", "ro.boot.dtb_idx", "ro.boot.dtbo_idx",
    "ro.boot.hardware", "ro.boot.verifiedbootstate", "ro.boot.serialno"
)
Add-Line "--- properties ---"
foreach ($k in $keys) {
    $v = ((& $adb -s $Serial shell "getprop $k" 2>&1) -join "").Trim()
    Add-Line ("{0,-30} = {1}" -f $k, $v)
}

Add-Line ""
Add-Line "--- boot history / identity ---"
foreach ($cmd in @("cat /proc/uptime", "grep btime /proc/stat",
                   "getprop persist.sys.boot.reason.history",
                   "cat /proc/cmdline 2>&1 | head -c 400",
                   "dumpsys battery | grep -E 'level|USB powered|status'")) {
    $out = ((& $adb -s $Serial shell $cmd 2>&1) -join "`n").Trim()
    Add-Line ("`$ " + $cmd)
    Add-Line $out
    Add-Line ""
}

Add-Line "--- partitions (sizes only; content needs rooted adbd) ---"
$sizes = ((& $adb -s $Serial shell "cat /sys/class/block/*/size 2>/dev/null | head -5" 2>&1) -join "`n").Trim()
Add-Line $sizes

$lines | Out-File -FilePath $OutFile -Encoding utf8
Write-Host ("written: " + $OutFile)
$lines | Where-Object { $_ -match "diagtest|boot_completed|incremental|slot_suffix|bootreason" } | ForEach-Object { Write-Host $_ }
