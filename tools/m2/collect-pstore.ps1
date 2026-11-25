#requires -Version 5.1
<#
Collect and verify the pending pstore/ramoops records using the restricted
helper that must have been installed first (separate owner approval).

Read-only on the phone: runs `sudo -n /usr/local/sbin/pstore-export-ro` over
SSH (no password needed), saves a timestamped capture, verifies every record's
size and SHA-256 on the host, extracts the decoded binary records byte-exactly,
and prints the result.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\collect-pstore.ps1
#>
param(
    [string]$Target = "10.187.1.109",
    [string]$User = "pmos",
    [string]$KeyPath = ".sshwork\id_ed25519",
    [string]$KnownHosts = ".sshwork\known_hosts.displayport",
    [string]$SshExe = "ssh"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

$outDir = "artifacts/m2-validation"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
$stamp = (Get-Date -Format "yyyyMMdd-HHmmss")
$capture = Join-Path $outDir "pstore-$stamp.txt"
$recordsDir = Join-Path $outDir "pstore-$stamp-records"

Write-Host "=== collecting pstore via the restricted helper (no password) ==="
$remote = 'sudo -n /usr/local/sbin/pstore-export-ro'
$raw = & $SshExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KnownHosts `
                 -o BatchMode=yes -o ConnectTimeout=15 $User@$Target $remote 2>&1
$rc = $LASTEXITCODE
# The capture is pure ASCII; write it verbatim.
$raw | Set-Content -Path $capture -Encoding Ascii
if ($rc -ne 0) {
    Write-Host "ERROR: helper did not run (rc=$rc). Is the restricted helper installed and approved?"
    Write-Host ($raw -join "`n")
    exit 1
}
if (-not (($raw -join "`n") -match "PSTORE-EXPORT-RO v1")) {
    Write-Host "ERROR: unexpected helper output; capture saved for inspection: $capture"
    exit 1
}
Write-Host "[PASS] capture written: $capture"
Write-Host ("[INFO] capture sha256: " + (Get-FileHash -Algorithm SHA256 -Path $capture).Hash.ToLower())

Write-Host "=== verifying records on the host ==="
python tools\m2\verify-pstore-capture.py $capture --extract $recordsDir
$vrc = $LASTEXITCODE
Write-Host ""
Write-Host "capture      : $capture"
Write-Host "records dir  : $recordsDir"
if ($vrc -ne 0) {
    Write-Host "RESULT: VERIFY FAILED - do not trust the capture; inspect errors above."
    exit 1
}
Write-Host "RESULT: VERIFY PASS - records are byte-identical and hash-verified."
Write-Host "NOTE: pstore files were read only; nothing was cleared on the device."
exit 0
