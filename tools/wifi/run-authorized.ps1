# tools/wifi/run-authorized.ps1 — host-side helper for the owner-authorized Wi-Fi session.
#
# Read-only by default. The single destructive step (starting MPSS through rmtfs) only runs with
# -Bringup, which is the owner's authorization act. Nothing is flashed; nothing persistent changes.
#
# Usage:
#   .\run-authorized.ps1                       # preflight only (read-only)
#   .\run-authorized.ps1 -Bringup              # preflight + one bring-up attempt + verify
#   .\run-authorized.ps1 -Rollback             # stop the experiment / modem, verify BT+USB
#
# Parameters are passed via environment or arguments; no credentials are stored here.

[CmdletBinding()]
param(
    [string]$Device = '172.16.42.1',
    [string]$User = 'pmos',
    [string]$KeyPath = 'C:\AI\phone-to-desk\.sshwork\id_ed25519',
    [string]$KnownHosts = 'C:\AI\phone-to-desk\.sshwork\known_hosts.displayport',
    [switch]$Bringup,
    [switch]$Rollback
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$scripts = @('deploy-0-preflight.sh', 'deploy-1-bringup.sh', 'deploy-2-verify.sh', 'rollback.sh')

# Host-key policy: the pinned known_hosts file is authoritative. A changed or
# unknown host key is a hard failure - investigate it, never accept it blindly.
$sshCommon = @('-i', $KeyPath, '-o', 'StrictHostKeyChecking=yes',
               '-o', "UserKnownHostsFile=$KnownHosts", '-o', 'BatchMode=yes')

function Invoke-Remote {
    param([string]$Command)
    & ssh @sshCommon -o ConnectTimeout=10 "$User@$Device" $Command
    return $LASTEXITCODE
}

Write-Host "=== target $User@$Device (USB management path) ==="
if ((Invoke-Remote 'uname -r; cat /proc/device-tree/model; echo') -ne 0) {
    throw "device unreachable — do not continue"
}

Write-Host "=== uploading scripts to /tmp (ephemeral, reversible) ==="
foreach ($s in $scripts) {
    $p = Join-Path $repo "tools\wifi\$s"
    if (-not (Test-Path $p)) { throw "missing $p" }
    Get-Content -Raw $p | & ssh @sshCommon "$User@$Device" "cat > /tmp/$s"
    Write-Host "  uploaded $s"
}

Write-Host ""
Write-Host "=== preflight (read-only) ==="
$rc = Invoke-Remote "printf '%s\n' `$GM1901_PW | sudo -S -p '' sh /tmp/deploy-0-preflight.sh 2>&1" -ErrorAction Continue
if ($rc -ne 0) {
    Write-Warning "PREFLIGHT FAILED — stopping. Resolve the FAIL lines above first."
    exit 1
}

if ($Rollback) {
    Write-Host ""
    Write-Host "=== rollback ==="
    Invoke-Remote "printf '%s\n' `$GM1901_PW | sudo -S -p '' sh /tmp/rollback.sh 2>&1"
    exit $LASTEXITCODE
}

if ($Bringup) {
    Write-Host ""
    Write-Host "=== BRING-UP (authorized): modprobe qcom_pd_mapper + rc-service rmtfs start ==="
    Write-Host "Keep a second terminal open with: ssh $User@$Device 'printf ... | sudo -S dmesg -w'"
    Invoke-Remote "printf '%s\n' `$GM1901_PW | sudo -S -p '' sh /tmp/deploy-1-bringup.sh 2>&1"
    $rc = $LASTEXITCODE
    Write-Host ""
    Write-Host "=== verify (read-only) ==="
    Invoke-Remote "printf '%s\n' `$GM1901_PW | sudo -S -p '' sh /tmp/deploy-2-verify.sh 2>&1"
    exit $rc
}

Write-Host ""
Write-Host "Preflight only. Re-run with -Bringup to perform the authorized experiment, or -Rollback to undo."
exit 0
