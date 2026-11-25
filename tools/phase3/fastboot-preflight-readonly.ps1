<#
    Phase 3 pre-installation, READ-ONLY fastboot preflight (no writes).

    Purpose: prove, with the device in the ABL fastboot interface, that the exact
    partition names the installation plan will use are understood by this
    bootloader and that the Windows fastboot client passes them through.
    This script NEVER runs flash / erase / set_active / oem / format / boot.

    Each hardware step (reboot to bootloader, reboot back to Android) is printed
    with its exact arguments before it is executed and written to the log.

    Usage:
        pwsh -File tools\phase3\fastboot-preflight-readonly.ps1
        pwsh -File tools\phase3\fastboot-preflight-readonly.ps1 -SkipReboot
#>
param(
    [switch]$SkipReboot
)

$ErrorActionPreference = 'Stop'
$Serial = '37d5a1f7'
$pt     = "$env:LOCALAPPDATA\Android\Sdk\platform-tools"
$adb    = Join-Path $pt 'adb.exe'
$fb     = Join-Path $pt 'fastboot.exe'
$stamp  = Get-Date -Format 'yyyyMMdd-HHmmss'
$outDir = Join-Path $PSScriptRoot "out\preflight-$stamp"
New-Item -ItemType Directory -Force -Path $outDir | Out-Null
$log    = Join-Path $outDir 'preflight.txt'

function Log([string]$text) {
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss.fff'), $text
    Write-Output $line
    Add-Content -Path $log -Value $line
}

function Invoke-Tool([string]$exe, [string[]]$arguments, [string]$label) {
    Log "RUN  $exe $($arguments -join ' ')"
    $out = & $exe @arguments 2>&1 | Out-String
    $code = $LASTEXITCODE
    Log "EXIT $code  ($label)"
    Add-Content -Path $log -Value $out.TrimEnd()
    return @{ Output = $out; ExitCode = $code }
}

if (-not (Test-Path $adb)) { throw "adb not found: $adb" }
if (-not (Test-Path $fb))  { throw "fastboot not found: $fb" }

Log "=== Phase 3 read-only fastboot preflight, serial $Serial ==="
Log "fastboot client: $(& $fb --version 2>&1 | Out-String).Trim()"

# ---- Stage 1: Android-side baseline (read-only) ----
$r = Invoke-Tool $adb @('-s', $Serial, 'shell',
    'getprop ro.boot.slot_suffix; getprop ro.boot.verifiedbootstate; ' +
    'getprop ro.lineage.version; getprop sys.boot_completed; getprop ro.boot.dtb_idx; getprop ro.boot.dtbo_idx')
if ($r.ExitCode -ne 0) { throw "ADB baseline failed - device not reachable over ADB" }
$baseline = $r.Output
if ($baseline -notmatch 'orange') { Log 'WARNING: verifiedbootstate is not orange - confirm unlock state before any write' }

$r = Invoke-Tool $adb @('-s', $Serial, 'shell', 'dumpsys battery')
Add-Content -Path $log -Value $r.Output.TrimEnd()
$level = if ($r.Output -match 'level:\s*(\d+)') { [int]$Matches[1] } else { -1 }
Log "battery level = $level %"
if ($level -ge 0 -and $level -lt 50) {
    throw "Battery level $level % is below the 50 % preflight minimum - charge the phone first"
}

# ---- Stage 2: enter the bootloader (state change, no partition write) ----
if (-not $SkipReboot) {
    Log 'STATE CHANGE: Android -> ABL fastboot (adb reboot bootloader). No partition is written.'
    Invoke-Tool $adb @('-s', $Serial, 'reboot', 'bootloader') | Out-Null
    $deadline = (Get-Date).AddSeconds(90)
    $seen = $false
    while ((Get-Date) -lt $deadline) {
        $d = & $fb devices 2>&1 | Out-String
        if ($d -match [regex]::Escape($Serial)) { $seen = $true; break }
        Start-Sleep -Seconds 2
    }
    if (-not $seen) { throw 'Device did not appear in fastboot within 90 s - STOP, do not write anything' }
    Log 'Fastboot interface visible for the verified serial'
}

# ---- Stage 3: read-only getvars that prove the target names ----
$queries = @(
    'current-slot', 'slot-count', 'product', 'variant', 'serialno',
    'unlocked', 'secure', 'battery-voltage', 'battery-soc-ok',
    'max-download-size', 'is-userspace',
    'has-slot:boot', 'has-slot:dtbo', 'has-slot:vbmeta', 'has-slot:userdata',
    'partition-type:boot_a', 'partition-size:boot_a',
    'partition-type:dtbo_a', 'partition-size:dtbo_a',
    'partition-type:vbmeta_a', 'partition-size:vbmeta_a',
    'partition-type:boot_b', 'partition-size:boot_b',
    'partition-type:dtbo_b', 'partition-size:dtbo_b',
    'partition-type:userdata', 'partition-size:userdata',
    'partition-size:system', 'partition-size:metadata'
)
$results = [ordered]@{}
foreach ($q in $queries) {
    $r = Invoke-Tool $fb @('-s', $Serial, 'getvar', $q) 'read-only getvar'
    $results[$q] = ($r.Output -join ' ').Trim()
}
Add-Content -Path $log -Value ($results | ConvertTo-Json -Depth 3)

# Explicit guard: this script must not have issued a write command.
# A write verb is only a verb when it is the first argument after the serial.
$writeVerbs = 'flash|erase|set_active|set-active|format|oem|boot|update|wipe'
$issued = Get-Content $log | Where-Object { $_ -match "RUN .*fastboot\.exe -s $Serial ($writeVerbs)(\s|$)" }
if ($issued) { throw "SAFETY VIOLATION: a write verb appears in the command log: $issued" }
Log 'SAFETY CHECK PASS: no flash/erase/set_active/oem/boot command was issued'

# ---- Stage 4: return to Android ----
if (-not $SkipReboot) {
    Log 'STATE CHANGE: ABL fastboot -> Android (fastboot reboot). No partition is written.'
    Invoke-Tool $fb @('-s', $Serial, 'reboot') | Out-Null
    $adbOk = $false
    $deadline = (Get-Date).AddSeconds(180)
    while ((Get-Date) -lt $deadline) {
        $d = & $adb devices 2>&1 | Out-String
        if ($d -match "$Serial\s+device") { $adbOk = $true; break }
        Start-Sleep -Seconds 3
    }
    if (-not $adbOk) { throw 'Android did not return within 180 s - recovery: hold Power 10 s, then boot normally' }
    Log 'Android returned over ADB'
    $r = Invoke-Tool $adb @('-s', $Serial, 'shell', 'getprop ro.boot.slot_suffix; getprop sys.boot_completed; getprop ro.lineage.version')
}

Log "Preflight evidence: $outDir"
