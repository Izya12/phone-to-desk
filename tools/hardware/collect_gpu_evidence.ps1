<#
.SYNOPSIS
Collect read-only evidence for the GM1901 Adreno 640 candidate after a
temporary boot.

.DESCRIPTION
Waits for the device over USB SSH (172.16.42.1) or Wi-Fi SSH (10.187.1.109),
then records whether the Adreno 640 bound, whether the ZAP/GMU/SQE firmware
loaded from the initramfs, the DRM render node state and the Mesa Freedreno
availability.

Every remote command is a read of /proc, /sys, dmesg or a version query; no
device state is modified. Files are written only under the host artifacts
directory.
#>
[CmdletBinding()]
param(
    [int]$WaitSeconds = 600,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

if (-not $OutDir) {
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    $OutDir = Join-Path $root "artifacts/hardware-gm1901/gpu-$stamp"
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
        '-o', 'ConnectTimeout=5',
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
Write-Log "waiting up to ${WaitSeconds}s for SSH (usb, then wifi)"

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

Save-Remote $up 'uname -r; echo ---; cat /proc/cmdline' 'uname.txt' | Out-Null
Save-Remote $up "dmesg | grep -iE 'adreno|a640|zap|gmu|sqe|iommu|arm-smmu|2c00000|drm' | tail -80" 'dmesg-gpu.txt' | Out-Null
Save-Remote $up 'for d in /sys/bus/platform/devices/*2c00000* /sys/bus/platform/devices/*2c6a000*; do echo "== $d"; ls -l "$d/driver" 2>&1; done' 'driver-binding.txt' | Out-Null
Save-Remote $up 'ls /sys/class/drm/; echo ---; ls -l /dev/dri/; echo ---; cat /sys/class/drm/card0/device/uevent 2>/dev/null | head -12' 'drm-nodes.txt' | Out-Null
Save-Remote $up 'find /proc/device-tree -maxdepth 4 -name "gpu@*" -o -maxdepth 4 -name "gmu@*" 2>/dev/null | while read n; do echo "== $n"; tr -d "\0" < "$n/status" 2>/dev/null; echo; tr -d "\0" < "$n/compatible" 2>/dev/null; echo; done' 'dt-status.txt' | Out-Null
Save-Remote $up 'ls /lib/firmware/qcom 2>/dev/null; echo ---; ls /lib/firmware/qcom/sm8150/oneplus7 2>/dev/null; echo ---; ls /usr/share/vulkan/icd.d 2>/dev/null; echo ---; ls /usr/lib/dri 2>/dev/null | grep -iE "msm|kgsl"' 'userspace.txt' | Out-Null
Save-Remote $up 'command -v glxinfo vulkaninfo kmscube es2_info eglinfo modetest 2>/dev/null; echo ---; (glxinfo -B 2>&1 | head -20) 2>/dev/null' 'gl-tools.txt' | Out-Null

$dmesg = (Get-Content (Join-Path $OutDir 'dmesg-gpu.txt') -Raw) -as [string]
$binding = (Get-Content (Join-Path $OutDir 'driver-binding.txt') -Raw) -as [string]
$drm = (Get-Content (Join-Path $OutDir 'drm-nodes.txt') -Raw) -as [string]

$checks = @()
$checks += [pscustomobject]@{ Name = 'GPU platform device bound to a driver'; Ok = ($binding -ne '') -and ($binding -notmatch 'No such file') -and ($binding -match 'driver ->') }
$checks += [pscustomobject]@{ Name = 'no firmware load failure in dmesg'; Ok = ($dmesg -notmatch 'Direct firmware load for .* failed') -and ($dmesg -notmatch 'failed to load') }
$checks += [pscustomobject]@{ Name = 'render node present'; Ok = ($drm -match 'renderD128') }
$checks += [pscustomobject]@{ Name = 'adreno driver mention in dmesg'; Ok = ($dmesg -match 'adreno|a640') }
$checks += [pscustomobject]@{ Name = 'no SMMU fault in dmesg'; Ok = ($dmesg -notmatch 'arm-smmu.*fault|Unhandled context fault') }

Write-Log '--- summary ---'
foreach ($check in $checks) { Write-Log ("{0,-40} {1}" -f $check.Name, $(if ($check.Ok) { 'PASS' } else { 'CHECK' })) }
$checks | ConvertTo-Json | Set-Content (Join-Path $OutDir 'summary.json')
Write-Log "done: $OutDir"
