#requires -Version 5.1
<#
Timestamped heartbeat / reachability probe for the M2 controlled test.

Every sample records local UTC time, remote boot_id, uptime, battery capacity /
status / voltage / temperature, CPU thermal zone and wlan0 state. A failed SSH
probe is recorded as HEARTBEAT_UNREACHABLE (that is itself evidence: if the
kernel stream also stops, the freeze is system-wide; if only a device-side
subsystem froze, the heartbeat keeps going).

Read-only; no device writes.

Usage (infinite until Ctrl+C):
  powershell -ExecutionPolicy Bypass -File tools\m2\capture-heartbeat.ps1
Bounded self-test:
  powershell -ExecutionPolicy Bypass -File tools\m2\capture-heartbeat.ps1 -DurationSec 20
#>
param(
    [string]$Target = "10.187.1.109",
    [string]$User = "pmos",
    [string]$KeyPath = ".sshwork\id_ed25519",
    [string]$KnownHosts = ".sshwork\known_hosts.displayport",
    [string]$OutFile = "artifacts\m2-validation\heartbeat.log",
    [int]$IntervalSeconds = 5,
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
cap=$(cat /sys/class/power_supply/qcom-battery/capacity 2>/dev/null)
st=$(cat /sys/class/power_supply/qcom-battery/status 2>/dev/null)
v=$(cat /sys/class/power_supply/qcom-battery/voltage_now 2>/dev/null)
t=$(cat /sys/class/power_supply/qcom-battery/temp 2>/dev/null)
c=$(cat /sys/class/thermal/thermal_zone1/temp 2>/dev/null)
w=$(cat /sys/class/net/wlan0/operstate 2>/dev/null)
d=$(cat /sys/class/drm/card0-DSI-1/dpms 2>/dev/null)
dp=$(cat /sys/class/drm/card0-DP-1/status 2>/dev/null)
echo "HB $b $u $cap $st $v $t $c $w $d $dp"
'@

$started = Get-Date
Add-Content -Path $OutFile -Value "=== heartbeat start $(NowUtc) target=$User@$Target interval=${IntervalSeconds}s ===" -Encoding UTF8
while ($true) {
    if ($DurationSec -gt 0 -and ((Get-Date) - $started).TotalSeconds -ge $DurationSec) { break }
    $raw = & $SshExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KnownHosts `
                     -o BatchMode=yes -o ConnectTimeout=4 $User@$Target $remote 2>&1
    $rc = $LASTEXITCODE
    $ts = NowUtc
    if ($rc -ne 0) {
        Add-Content -Path $OutFile -Value ("{0} HEARTBEAT_UNREACHABLE rc={1}" -f $ts, $rc) -Encoding UTF8
    } else {
        $line = (@($raw -split "\r?\n") | Where-Object { $_ -match '^HB ' } | Select-Object -First 1)
        if ($line) {
            Add-Content -Path $OutFile -Value ("{0} {1}" -f $ts, $line) -Encoding UTF8
        } else {
            Add-Content -Path $OutFile -Value ("{0} HEARTBEAT_UNPARSABLE" -f $ts) -Encoding UTF8
        }
    }
    Start-Sleep -Seconds $IntervalSeconds
}
Add-Content -Path $OutFile -Value "=== heartbeat stop $(NowUtc) ===" -Encoding UTF8
Write-Output "heartbeat written to $OutFile"
