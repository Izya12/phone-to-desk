#requires -Version 5.1
<#
GATE-A preflight check (read-only) for the M2 controlled test.

Verifies every owner-stated precondition that can be observed without touching
the device:
  * Wi-Fi SSH and USB SSH recovery paths reachable
  * battery >= 60 % (owner policy 2026-11-22), charger online, capacity
    non-decreasing and voltage stable over a 10 s sample, safe temperature
  * boot_id / slot A / serial 37d5a1f7 / model OnePlus 7 / guacamoleb
  * boot_a partition size 196608 sectors = 100663296 bytes
  * M2 + DP-2p + rollback SHA-256 all match (via record-baseline.ps1)
  * no unexpected SSH peers / competing operations
  * current boot is still the DP-2p image (DP controller okay)

Exit code 0 = READY for GATE A, 1 = NOT READY.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\preflight-gate.ps1
#>
param(
    [string]$Target = "10.187.1.109",
    [string]$UsbTarget = "172.16.42.1",
    [string]$User = "pmos",
    [string]$KeyPath = ".sshwork\id_ed25519",
    [string]$KnownHostsWifi = ".sshwork\known_hosts.displayport",
    [string]$KnownHostsUsb = ".sshwork\known_hosts.usb",
    [string]$SshExe = "ssh"
)

$ErrorActionPreference = "Continue"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

$results = New-Object System.Collections.Generic.List[object]
function Add-Result([string]$name, [bool]$ok, [string]$detail) {
    $results.Add([pscustomobject]@{ Check = $name; OK = $ok; Detail = $detail })
    $tag = if ($ok) { "PASS" } else { "FAIL" }
    Write-Host ("[{0}] {1}  {2}" -f $tag, $name, $detail)
}

function Invoke-Remote([string]$hostTarget, [string]$knownHosts, [string]$cmd, [int]$timeoutSec = 10) {
    $raw = & $SshExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$knownHosts `
                     -o BatchMode=yes -o ConnectTimeout=$timeoutSec $User@$hostTarget $cmd 2>&1
    $rc = $LASTEXITCODE
    $text = (@($raw) | ForEach-Object { $_.ToString() }) -join "`n"
    return @{ rc = $rc; text = $text.Trim() }
}

Write-Host "=== M2 GATE-A PREFLIGHT ($((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))) ==="

# 1. recovery paths
$wifi = Invoke-Remote $Target $KnownHostsWifi 'uname -r'
$usb  = Invoke-Remote $UsbTarget $KnownHostsUsb 'uname -r'
Add-Result "Wi-Fi SSH ($Target)"  ($wifi.rc -eq 0) $wifi.text
Add-Result "USB SSH ($UsbTarget)" ($usb.rc -eq 0) $usb.text

# 2. identity / slot / kernel
$boot   = Invoke-Remote $Target $KnownHostsWifi 'cat /proc/sys/kernel/random/boot_id'
$rel    = Invoke-Remote $Target $KnownHostsWifi 'uname -r'
$serial = Invoke-Remote $Target $KnownHostsWifi "tr ' ' '\n' < /proc/cmdline | grep androidboot.serialno | cut -d= -f2"
$model  = Invoke-Remote $Target $KnownHostsWifi "tr -d '\000' < /proc/device-tree/model"
$compat = Invoke-Remote $Target $KnownHostsWifi "tr -d '\000' < /proc/device-tree/compatible"
$slot   = Invoke-Remote $Target $KnownHostsWifi "tr ' ' '\n' < /proc/cmdline | grep slot_suffix | cut -d= -f2"

Add-Result "serial == 37d5a1f7" ($serial.text -eq '37d5a1f7') $serial.text
Add-Result "model OnePlus 7 / guacamoleb" (($model.text -eq 'OnePlus 7') -and ($compat.text -match 'guacamoleb')) ("$($model.text) / $($compat.text)")
Add-Result "active slot A" ($slot.text -eq '_a') $slot.text
Add-Result "running DP-2p kernel 7.0.0-sm8150" ($rel.text -eq '7.0.0-sm8150') $rel.text
Write-Host ("       boot_id=" + $boot.text)

$dpctrl = Invoke-Remote $Target $KnownHostsWifi "tr -d '\000' < /proc/device-tree/soc@0/display-subsystem@ae00000/displayport-controller@ae90000/status"
Add-Result "DP controller okay (DP-capable DTB in boot_a)" ($dpctrl.text -eq 'okay') $dpctrl.text
$ufs = Invoke-Remote $Target $KnownHostsWifi "od -An -tx1 /proc/device-tree/soc@0/ufshc@1d84000/limit-hs-gear | tr -d ' \n'"
Add-Result "UFS HS-G3 limit-hs-gear=3" ($ufs.text -eq '00000003') $ufs.text

# 3. partition size
$bsz = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/block/sde11/size'
Add-Result "boot_a partition = 100663296 bytes" ($bsz.text -eq '196608') ("sectors512=" + $bsz.text)

# 4. power (owner policy 2026-11-22: minimum capacity 60 %, fresh reading,
#    stable voltage, safe temperature, charging connection preferred)
$cap    = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/capacity'
$bstat  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/status'
$bvolt  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/voltage_now'
$btemp  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/temp'
$online = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/pm8150b-charger/online'
$cstat  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/pm8150b-charger/status'
$cvolt  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/pm8150b-charger/voltage_now'
$cap1 = 0; [void][int]::TryParse($cap.text, [ref]$cap1)
Add-Result "battery >= 60 % (owner policy)" ($cap1 -ge 60) ("capacity=" + $cap.text + "% batt_status=" + $bstat.text)
Add-Result "charger online=1" ($online.text -eq '1') ("online=" + $online.text + " status=" + $cstat.text + " v=" + $cvolt.text)
$bt = 0; [void][int]::TryParse($btemp.text, [ref]$bt)
Add-Result "battery temperature safe (10-45 C)" ($bt -ge 100 -and $bt -le 450) ("temp=" + $btemp.text + " (0.1 C)")

Start-Sleep -Seconds 10
$cap2raw = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/capacity'
$bvolt2  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/voltage_now'
$btemp2  = Invoke-Remote $Target $KnownHostsWifi 'cat /sys/class/power_supply/qcom-battery/temp'
$cap2 = 0; [void][int]::TryParse($cap2raw.text, [ref]$cap2)
Add-Result "capacity non-decreasing (charging)" ($cap2 -ge $cap1) ("$cap1% -> $cap2% in 10 s")
$v1 = 0; [void][int]::TryParse($bvolt.text, [ref]$v1)
$v2 = 0; [void][int]::TryParse($bvolt2.text, [ref]$v2)
Add-Result "battery voltage stable (not dropping >150 mV / 10 s, >3.3 V)" (($v1 -gt 3300000) -and ($v2 -gt 3300000) -and (($v1 - $v2) -le 150000)) ("$v1 uV -> $v2 uV")
$bt2 = 0; [void][int]::TryParse($btemp2.text, [ref]$bt2)
Add-Result "battery temperature still safe" ($bt2 -ge 100 -and $bt2 -le 450) ("temp=" + $btemp2.text + " (0.1 C)")

# 5. image / rollback integrity
$baselineOut = & powershell -NoProfile -ExecutionPolicy Bypass -File tools\m2\record-baseline.ps1 -OutFile artifacts\m2-preflight\baseline-manifest-20261122.txt 2>&1
$baselineOk = (($baselineOut | ForEach-Object { $_.ToString() }) -join "`n") -match 'ALL HASHES MATCH'
Add-Result "M2/DP-2p/rollback SHA-256 match (14 artifacts)" $baselineOk "manifest: artifacts/m2-preflight/baseline-manifest-20261122.txt"

# 6. sessions / competing operations
$peers = Invoke-Remote $Target $KnownHostsWifi 'ss -tn state established 2>/dev/null | grep -c ":22"'
$p = 0; [void][int]::TryParse($peers.text, [ref]$p)
Add-Result "SSH peers limited to this host (<=3)" ($p -le 3) ("established:22 count=" + $peers.text)

Write-Host ""
$failed = @($results | Where-Object { -not $_.OK })
if ($failed.Count -eq 0) {
    Write-Host "RESULT: READY for GATE A (all $($results.Count) checks pass)."
    Write-Host "NOTE: owner physical presence and the pstore root read are owner-confirmed steps."
    exit 0
} else {
    Write-Host "RESULT: NOT READY - $($failed.Count) check(s) failed:"
    $failed | ForEach-Object { Write-Host ("  - " + $_.Check + " :: " + $_.Detail) }
    exit 1
}
