<#
.SYNOPSIS
Collect read-only evidence for the combined GM1901 GPU+touchscreen candidate.

.DESCRIPTION
Waits for the device over USB SSH (172.16.42.1) or Wi-Fi SSH (10.187.1.109),
then records the Adreno state (driver binding, firmware load, devfreq, DRM,
Xorg GL renderer) and the touchscreen state (I2C device, RMI4 bus, RMI4
function devices, input devices, probe errors).

Every remote command reads /proc, /sys, dmesg or a log file. Nothing on the
device is modified; output is written under the host artifacts directory.
#>
[CmdletBinding()]
param(
    [int]$WaitSeconds = 600,
    [int]$SettleSeconds = 45,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

if (-not $OutDir) {
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    $OutDir = Join-Path $root "artifacts/hardware-gm1901/combo-$stamp"
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null

function Write-Log([string]$Message) {
    $line = "{0} {1}" -f (Get-Date).ToUniversalTime().ToString('HH:mm:ssZ'), $Message
    Write-Host $line
    Add-Content -Path (Join-Path $OutDir 'collect.log') -Value $line
}

$key = Join-Path $root '.sshwork/id_ed25519'
$targets = @(
    [pscustomobject]@{ Name = 'usb';  Host = '172.16.42.1';  KnownHosts = (Join-Path $root '.sshwork/known_hosts.usb') },
    [pscustomobject]@{ Name = 'wifi'; Host = '10.187.1.109'; KnownHosts = (Join-Path $root '.sshwork/known_hosts.displayport') }
)

function Invoke-Remote {
    param($Target, [string]$Command)
    $argv = @(
        '-i', $key,
        '-o', 'StrictHostKeyChecking=yes',
        '-o', "UserKnownHostsFile=$($Target.KnownHosts)",
        '-o', 'BatchMode=yes',
        '-o', 'ConnectTimeout=6',
        "pmos@$($Target.Host)",
        $Command
    )
    $out = & ssh @argv 2>&1
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out | Out-String).TrimEnd() }
}

function Save-Remote {
    param($Target, [string]$Command, [string]$Name)
    $result = Invoke-Remote $Target $Command
    $result.Text | Set-Content -Path (Join-Path $OutDir $Name) -Encoding utf8
    Write-Log ("{0}: exit={1}" -f $Name, $result.Code)
    return $result
}

Write-Log "evidence directory: $OutDir"
Write-Log "waiting up to ${WaitSeconds}s for SSH"

$up = $null
$deadline = (Get-Date).AddSeconds($WaitSeconds)
while ((Get-Date) -lt $deadline -and -not $up) {
    foreach ($target in $targets) {
        if ((Invoke-Remote $target 'true').Code -eq 0) { $up = $target; break }
    }
    if (-not $up) { Start-Sleep -Seconds 3 }
}
if (-not $up) { Write-Log 'SSH_UNREACHABLE'; exit 2 }
Write-Log "SSH up via $($up.Name) ($($up.Host))"

# Let the desktop come up so the Xorg log exists.
Write-Log "settling ${SettleSeconds}s before capture"
Start-Sleep -Seconds $SettleSeconds

Save-Remote $up 'uname -r; echo ---; cat /proc/cmdline' 'uname.txt' | Out-Null
Save-Remote $up 'dmesg' 'dmesg-full.txt' | Out-Null
Save-Remote $up 'cat /proc/bus/input/devices' 'input-devices.txt' | Out-Null
Save-Remote $up 'ls -l /dev/input/ 2>&1; echo ---; id' 'dev-input.txt' | Out-Null
Save-Remote $up 'ls /sys/bus/i2c/devices/ 2>&1; echo ---; ls /sys/bus/rmi4/devices/ 2>&1; echo ---; ls /sys/bus/rmi4/drivers/ 2>&1' 'rmi4-state.txt' | Out-Null
Save-Remote $up 'for d in /sys/bus/i2c/devices/*0020* /sys/bus/i2c/devices/17-0020; do echo "== $d"; ls -l "$d/driver" 2>&1; cat "$d/name" 2>/dev/null; done' 'i2c-touch.txt' | Out-Null
Save-Remote $up 'for d in /sys/class/drm/card0-*; do echo "== $(basename $d) $(cat $d/status 2>/dev/null) $(cat $d/enabled 2>/dev/null)"; done; echo ---; ls /dev/dri/; echo ---; cat /sys/class/devfreq/2c00000.gpu/cur_freq 2>/dev/null' 'drm-gpu.txt' | Out-Null
Save-Remote $up 'cat /var/log/Xorg.0.log 2>/dev/null' 'Xorg.0.log' | Out-Null
Save-Remote $up 'cat /sys/class/devfreq/2c00000.gpu/trans_stat 2>/dev/null; echo ---; cat /proc/interrupts | grep -E "gpu-irq"' 'gpu-state.txt' | Out-Null

$dmesg = (Get-Content (Join-Path $OutDir 'dmesg-full.txt') -Raw) -as [string]
$input = (Get-Content (Join-Path $OutDir 'input-devices.txt') -Raw) -as [string]
$rmi = (Get-Content (Join-Path $OutDir 'rmi4-state.txt') -Raw) -as [string]
$xorg = (Get-Content (Join-Path $OutDir 'Xorg.0.log') -Raw) -as [string]
$i2c = (Get-Content (Join-Path $OutDir 'i2c-touch.txt') -Raw) -as [string]

$checks = @(
    [pscustomobject]@{ Group = 'GPU'; Name = 'adreno driver bound'; Ok = ($dmesg -match 'adreno 2c00000\.gpu') -and ($dmesg -notmatch 'failed to init adreno') }
    [pscustomobject]@{ Group = 'GPU'; Name = 'GMU firmware loaded'; Ok = ($dmesg -match 'Loaded GMU firmware') }
    [pscustomobject]@{ Group = 'GPU'; Name = 'no firmware load failure'; Ok = ($dmesg -notmatch 'Direct firmware load for .* failed') }
    [pscustomobject]@{ Group = 'GPU'; Name = 'glamor on FD640'; Ok = ($xorg -match 'acceleration enabled on FD640') }
    [pscustomobject]@{ Group = 'GPU'; Name = 'no GPU fault recorded'; Ok = ($dmesg -notmatch 'gpu fault') }
    [pscustomobject]@{ Group = 'TOUCH'; Name = 'RMI4 i2c driver bound'; Ok = ($rmi -match 'i2c') -or ($dmesg -match 'rmi4_i2c') }
    [pscustomobject]@{ Group = 'TOUCH'; Name = 'RMI4 function devices'; Ok = ($rmi -match 'rmi4-f\d+') }
    [pscustomobject]@{ Group = 'TOUCH'; Name = 'touch input device present'; Ok = ($input -match 'Name=".*(rmi4|synaptics|touch).*"') }
    [pscustomobject]@{ Group = 'TOUCH'; Name = 'no touch probe error'; Ok = ($dmesg -notmatch 'rmi4.*(error|failed)') -and ($i2c -notmatch 'No such device') }
)

Write-Log '--- summary ---'
foreach ($check in $checks) {
    Write-Log ("[{0}] {1,-32} {2}" -f $check.Group, $check.Name, $(if ($check.Ok) { 'PASS' } else { 'CHECK' }))
}
$checks | ConvertTo-Json | Set-Content (Join-Path $OutDir 'summary.json')

Write-Log '--- touch probe lines ---'
foreach ($line in ((Get-Content (Join-Path $OutDir 'dmesg-full.txt')) | Where-Object { $_ -match 'rmi4|syna|touchscreen|i2c.*c80000' } | Select-Object -First 20)) {
    Write-Log "  $line"
}
Write-Log "done: $OutDir"
