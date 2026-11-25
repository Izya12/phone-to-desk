#requires -Version 5.1
<#
Host-side kernel-log capture for the M2 controlled test.

Polls `dmesg` over SSH (read-only; `dmesg -w` is not permitted to user pmos on
this device), timestamps every line locally in UTC, detects reboots by boot_id /
line-count reset, and keeps retrying across connection loss so the capture
survives the GATE A/GATE B reboot.

It never writes to the device and never touches key material beyond using the
key file that already exists in .sshwork/.

Usage (infinite until Ctrl+C):
  powershell -ExecutionPolicy Bypass -File tools\m2\capture-dmesg.ps1
Bounded self-test:
  powershell -ExecutionPolicy Bypass -File tools\m2\capture-dmesg.ps1 -DurationSec 20
#>
param(
    [string]$Target = "10.187.1.109",
    [string]$User = "pmos",
    [string]$KeyPath = ".sshwork\id_ed25519",
    [string]$KnownHosts = ".sshwork\known_hosts.displayport",
    [string]$OutFile = "artifacts\m2-validation\dmesg-stream.log",
    [int]$PollSeconds = 2,
    [int]$DurationSec = 0,
    [string]$SshExe = "ssh"
)

$ErrorActionPreference = "Continue"
function NowUtc { (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ") }

$outDir = Split-Path -Parent $OutFile
if ($outDir -and -not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }

$remote = @'
b=$(cat /proc/sys/kernel/random/boot_id)
u=$(awk '{print $1}' /proc/uptime)
n=$(dmesg | wc -l)
echo "META $b $u $n"
dmesg
'@

$started = Get-Date
$lastBoot = ""
$lastCount = -1
$sshLostNoted = $false
Add-Content -Path $OutFile -Value "=== capture start $(NowUtc) target=$User@$Target ===" -Encoding UTF8

while ($true) {
    if ($DurationSec -gt 0 -and ((Get-Date) - $started).TotalSeconds -ge $DurationSec) { break }

    $raw = & $SshExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KnownHosts `
                     -o BatchMode=yes -o ConnectTimeout=5 $User@$Target $remote 2>&1
    $rc = $LASTEXITCODE
    if ($rc -ne 0) {
        if (-not $sshLostNoted) {
            Add-Content -Path $OutFile -Value "=== SSH unreachable $(NowUtc) rc=$rc (will retry) ===" -Encoding UTF8
            $sshLostNoted = $true
        }
        Start-Sleep -Seconds ([Math]::Max($PollSeconds, 2))
        continue
    }
    $sshLostNoted = $false

    $lines = @($raw -split "\r?\n")
    $meta = $null
    foreach ($l in $lines) {
        if ($l -match '^META (\S+) ([\d.]+) (\d+)\s*$') { $meta = $Matches; break }
    }
    if (-not $meta) {
        Add-Content -Path $OutFile -Value "=== unparsable poll $(NowUtc) ===" -Encoding UTF8
        Start-Sleep -Seconds $PollSeconds
        continue
    }
    $boot = $meta[1]; $uptime = $meta[2]; $count = [int]$meta[3]

    if ($boot -ne $lastBoot -or $count -lt $lastCount) {
        Add-Content -Path $OutFile -Value "=== NEW BOOT $(NowUtc) boot_id=$boot uptime=$uptime lines=$count ===" -Encoding UTF8
        $dmesgStart = 0
    } else {
        $dmesgStart = $lastCount
    }

    $dmesgLines = @($lines | Where-Object { $_ -notmatch '^META ' })
    if ($dmesgLines.Count -ne $count) {
        # ssh merged stderr or wrapped; fall back to writing everything on boot change
        $dmesgLines = @($dmesgLines)
    }
    for ($i = $dmesgStart; $i -lt $dmesgLines.Count; $i++) {
        Add-Content -Path $OutFile -Value ("{0} {1}" -f (NowUtc), $dmesgLines[$i]) -Encoding UTF8
    }
    $lastBoot = $boot
    $lastCount = [Math]::Max($count, $dmesgLines.Count)
    Start-Sleep -Seconds $PollSeconds
}
Add-Content -Path $OutFile -Value "=== capture stop $(NowUtc) ===" -Encoding UTF8
Write-Output "capture written to $OutFile"
