<#
.SYNOPSIS
Collect read-only evidence for the GM1901 volume-key candidate after a
temporary boot.

.DESCRIPTION
Waits for the device to appear over USB SSH (172.16.42.1) or Wi-Fi SSH
(10.187.1.109), records identity / kernel / input state, locates the
gpio-keys event node, then captures raw evdev records for a bounded window
while the owner presses the volume keys. The capture is decoded locally by
decode_evdev.py.

Nothing is written on the device: every remote command is a read of /proc,
/sys, /dev/input or dmesg. The only files written are under the host
artifacts directory.
#>
[CmdletBinding()]
param(
    [int]$WaitSeconds = 600,
    [int]$EventSeconds = 150,
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)

if (-not $OutDir) {
    $stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    $OutDir = Join-Path $root "artifacts/hardware-gm1901/volume-$stamp"
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$logPath = Join-Path $OutDir 'collect.log'

function Write-Log([string]$Message) {
    $line = "{0} {1}" -f (Get-Date).ToUniversalTime().ToString('HH:mm:ssZ'), $Message
    Write-Host $line
    Add-Content -Path $logPath -Value $line
}

$key = Join-Path $root '.sshwork/id_ed25519'
if (-not (Test-Path $key)) { throw "missing SSH key: $key" }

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
    [pscustomobject]@{ Code = $LASTEXITCODE; Text = ($out | Out-String) }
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
        $probe = Invoke-Remote $target 'true'
        if ($probe.Code -eq 0) { $up = $target; break }
    }
    if (-not $up) { Start-Sleep -Seconds 3 }
}
if (-not $up) {
    Write-Log 'SSH_UNREACHABLE: no boot observed within the wait window'
    exit 2
}
Write-Log "SSH up via $($up.Name) ($($up.Host))"

Save-Remote $up 'uname -a; echo ---; cat /proc/cmdline' 'uname-cmdline.txt' | Out-Null
Save-Remote $up 'cat /proc/bus/input/devices' 'input-devices.txt' | Out-Null
Save-Remote $up 'ls -l /dev/input/ 2>&1; echo ---; id' 'dev-input.txt' | Out-Null
Save-Remote $up 'ls /lib/modules/ 2>/dev/null; echo ---; uname -r' 'modules-release.txt' | Out-Null
Save-Remote $up "dmesg 2>/dev/null | grep -iE 'gpio-keys|input:|rmi4|synaptics|adreno|zap|gmu' | tail -60" 'dmesg-input.txt' | Out-Null
Save-Remote $up 'command -v timeout evtest libinput python3 2>&1; echo ---; ls /lib/firmware/qcom 2>/dev/null; echo ---; ls /lib/firmware/qcom/sm8150 2>/dev/null; echo ---; ls /lib/firmware/qcom/sm8150/oneplus7 2>/dev/null; echo ---; ls /usr/lib/dri 2>/dev/null | head' 'prereqs.txt' | Out-Null

# Locate the gpio-keys event node from the captured /proc/bus/input/devices.
$inputText = Get-Content (Join-Path $OutDir 'input-devices.txt') -Raw
$blocks = ($inputText -split "(\r?\n){2,}") | Where-Object { $_ -match 'Name=' }
$gpioBlock = $blocks | Where-Object { $_ -match 'Name="gpio-keys"' } | Select-Object -First 1
if (-not $gpioBlock) {
    Write-Log 'FAIL: no input device named "gpio-keys"'
    Write-Log 'input device names seen:'
    foreach ($b in $blocks) {
        $n = [regex]::Match($b, 'Name="([^"]+)"')
        if ($n.Success) { Write-Log ("  - " + $n.Groups[1].Value) }
    }
    exit 3
}

$eventMatch = [regex]::Match($gpioBlock, 'event(\d+)')
if (-not $eventMatch.Success) {
    Write-Log 'FAIL: gpio-keys has no event handler'
    exit 3
}
$eventName = $eventMatch.Value
Write-Log "gpio-keys bound to /dev/input/$eventName"

$rawPath = Join-Path $OutDir "evdev-$eventName.raw"
$errPath = Join-Path $OutDir "evdev-$eventName.err"
$sshBase = 'ssh -i "{0}" -o StrictHostKeyChecking=yes -o UserKnownHostsFile="{1}" -o BatchMode=yes -o ConnectTimeout=5 pmos@{2}' -f $key, $up.KnownHosts, $up.Host

function Invoke-Capture {
    param([string]$RemoteCommand, [string]$Label)
    $cmdFile = Join-Path $OutDir 'capture.cmd'
    $lines = @(
        '@echo off',
        ("{0} `"{1}`" > `"{2}`" 2> `"{3}`"" -f $sshBase, $RemoteCommand, $rawPath, $errPath),
        'exit /b %ERRORLEVEL%'
    )
    Set-Content -Path $cmdFile -Value $lines -Encoding ascii
    & cmd /c $cmdFile | Out-Null
    $code = $LASTEXITCODE
    $bytes = if (Test-Path $rawPath) { (Get-Item $rawPath).Length } else { 0 }
    Write-Log "$Label exit=$code bytes=$bytes"
    return $bytes
}

Write-Log "capturing raw evdev for ${EventSeconds}s -- PRESS VOLUME UP AND DOWN NOW"
$size = Invoke-Capture "timeout $EventSeconds cat /dev/input/$eventName" 'direct-read'
if ($size -eq 0) {
    Write-Log 'direct read produced no bytes, retrying through sudo -n'
    $size = Invoke-Capture "timeout $EventSeconds sudo -n cat /dev/input/$eventName" 'sudo-read'
}

if ($size -gt 0) {
    $decoder = Join-Path $PSScriptRoot 'decode_evdev.py'
    $jsonPath = Join-Path $OutDir 'evdev-decoded.json'
    & python $decoder $rawPath --json $jsonPath 2>&1 | Tee-Object -FilePath (Join-Path $OutDir 'evdev-decoded.txt')
    Write-Log 'decoded -> evdev-decoded.txt'
} else {
    Write-Log 'WARN: no evdev bytes captured'
}

Save-Remote $up 'cat /proc/bus/input/devices' 'input-devices-after.txt' | Out-Null
Write-Log "done: $OutDir"
