<#
.SYNOPSIS
Collect read-only evidence for the GM1901 Wayland (sway) session.

.DESCRIPTION
Waits for the device over USB SSH (172.16.42.1) or Wi-Fi SSH (10.187.1.109),
lets the compositor come up, then records the sway log (renderer and errors),
the Adreno state and any GPU/IOMMU faults, the DRM connectors, and the
touchscreen binding. Nothing on the device is modified.
#>
[CmdletBinding()]
param(
    [int]$WaitSeconds = 600,
    [int]$SettleSeconds = 60,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

if (-not $OutDir) {
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    $OutDir = Join-Path $root "artifacts/hardware-gm1901/wayland-$stamp"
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
Write-Log "settling ${SettleSeconds}s for the compositor"
Start-Sleep -Seconds $SettleSeconds

Save-Remote $up 'uname -r; echo ---; cat /proc/cmdline' 'uname.txt' | Out-Null
Save-Remote $up 'dmesg' 'dmesg-full.txt' | Out-Null
Save-Remote $up 'cat ~/.sway-session.log 2>/dev/null; echo "--- sway proc:"; for p in /proc/[0-9]*; do c=$(cat $p/comm 2>/dev/null); [ "$c" = "sway" ] && echo "pid=$p $(tr "\0" " " < $p/cmdline)"; done' 'sway-session.txt' | Out-Null
Save-Remote $up 'for d in /sys/class/drm/card0-*; do echo "== $(basename $d) $(cat $d/status 2>/dev/null) $(cat $d/enabled 2>/dev/null)"; done; echo ---; ls /dev/dri/; echo ---; cat /sys/class/devfreq/2c00000.gpu/cur_freq 2>/dev/null; cat /sys/class/devfreq/2c00000.gpu/trans_stat 2>/dev/null | tail -3' 'drm-gpu.txt' | Out-Null
Save-Remote $up 'cat /sys/bus/rmi4/devices/ 2>/dev/null; echo ---; ls /sys/bus/rmi4/devices/ 2>/dev/null; echo ---; grep -E "^N: Name|^H: Handlers" /proc/bus/input/devices' 'input-state.txt' | Out-Null
Save-Remote $up 'ls /run/user/10000/ 2>/dev/null; echo ---; loginctl list-sessions --no-legend 2>&1' 'session-state.txt' | Out-Null

$dmesg = (Get-Content (Join-Path $OutDir 'dmesg-full.txt') -Raw) -as [string]
$sway = (Get-Content (Join-Path $OutDir 'sway-session.txt') -Raw) -as [string]
$drm = (Get-Content (Join-Path $OutDir 'drm-gpu.txt') -Raw) -as [string]
$input = (Get-Content (Join-Path $OutDir 'input-state.txt') -Raw) -as [string]

$faults = ([regex]::Matches($dmesg, '\*\*\* gpu fault')).Count
$hangchecks = ([regex]::Matches($dmesg, 'hangcheck recover')).Count

$checks = @(
    [pscustomobject]@{ Group = 'WAYLAND'; Name = 'sway running'; Ok = ($sway -match 'pid=') }
    [pscustomobject]@{ Group = 'WAYLAND'; Name = 'no compositor fatal error'; Ok = ($sway -notmatch 'Unable to create backend') }
    [pscustomobject]@{ Group = 'GPU'; Name = 'no GPU fault'; Ok = ($faults -eq 0) }
    [pscustomobject]@{ Group = 'GPU'; Name = 'no hangcheck recovery'; Ok = ($hangchecks -eq 0) }
    [pscustomobject]@{ Group = 'GPU'; Name = 'adreno bound + devfreq'; Ok = ($dmesg -match 'adreno 2c00000\.gpu') -and ($drm -match '\d') }
    [pscustomobject]@{ Group = 'TOUCH'; Name = 'S3706B input present'; Ok = ($input -match 'Synaptics S3706B') }
)

Write-Log '--- summary ---'
foreach ($check in $checks) {
    Write-Log ("[{0}] {1,-30} {2}" -f $check.Group, $check.Name, $(if ($check.Ok) { 'PASS' } else { 'CHECK' }))
}
Write-Log "gpu faults=$faults hangchecks=$hangchecks"
$checks | ConvertTo-Json | Set-Content (Join-Path $OutDir 'summary.json')

Write-Log '--- sway log head ---'
foreach ($line in ((Get-Content (Join-Path $OutDir 'sway-session.txt')) | Select-Object -First 25)) { Write-Log "  $line" }
Write-Log "done: $OutDir"
