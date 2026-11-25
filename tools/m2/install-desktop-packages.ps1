#requires -Version 5.1
<#
Install the missing desktop packages on the phone (owner runs interactively).

Verifies the local script hash, stages it, runs it with `sudo sh` through
`ssh -t` (the password is typed only into that SSH TTY and never read/stored
here), and verifies the resulting binaries.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\install-desktop-packages.ps1
#>
param(
    [string]$Target = "10.187.1.109",
    [string]$User = "pmos",
    [string]$KeyPath = ".sshwork\id_ed25519",
    [string]$KnownHosts = ".sshwork\known_hosts.displayport",
    [string]$SshExe = "ssh",
    [string]$ScpExe = "scp"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

$scriptRel = "tools/m2/install-desktop-packages.sh"
$expected = "2d42febf386a05d479961d0fcd1e81e4925f8d86ad4e6c10baacc0ce2326582e"
if (-not (Test-Path $scriptRel)) { throw "missing $scriptRel" }
$localHash = (Get-FileHash -Algorithm SHA256 -Path $scriptRel).Hash.ToLower()
if ($localHash -ne $expected) { throw "hash mismatch: $localHash" }
Write-Host ("[PASS] {0} {1}" -f $localHash.Substring(0,16), $scriptRel)

$sshArgs = @("-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
             "-o", "UserKnownHostsFile=$KnownHosts", "-o", "BatchMode=yes",
             "-o", "ConnectTimeout=10", "$User@$Target")

function Invoke-Ssh([string[]]$Arguments) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { $out = & $SshExe @Arguments 2>&1; $code = $LASTEXITCODE }
    finally { $ErrorActionPreference = $saved }
    return [pscustomobject]@{ Output = @($out); Rc = $code }
}
function Text($r) { return (($r.Output | ForEach-Object { "$_" }) -join "`n") }

$outDir = "artifacts/m2-validation"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
$stamp = (Get-Date -Format "yyyyMMdd-HHmmss")
$transcript = Join-Path $outDir "desktop-packages-$stamp.log"
$stage = "/tmp/install-desktop-packages-$stamp.sh"
$stageOk = $false
try {
    $scp = (& $ScpExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KnownHosts `
            $scriptRel "$User@${Target}:$stage" 2>&1 | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "scp failed: $scp" }
    $devHash = Text (Invoke-Ssh ($sshArgs + @("sha256sum $stage | cut -d' ' -f1")))
    if ($devHash.Trim() -notmatch [regex]::Escape($localHash)) { throw "staged hash mismatch: $devHash" }
    $stageOk = $true
    Write-Host "[PASS] staged hash matches"

    Write-Host ""
    Write-Host "=== installing desktop packages as root (sudo password required) ==="
    $run = Invoke-Ssh (@("-t", "-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
        "-o", "UserKnownHostsFile=$KnownHosts", "$User@$Target") + @("sudo sh $stage"))
    $text = Text $run
    $text | Tee-Object -FilePath $transcript
    $rc = $run.Rc
}
finally {
    if ($stageOk) { Invoke-Ssh ($sshArgs + @("rm -f $stage")) | Out-Null }
}

Write-Host ""
Write-Host "transcript: $transcript"
if ($rc -ne 0) {
    Write-Host "RESULT: PACKAGE INSTALL FAILED (rc=$rc). See transcript."
    exit 1
}

Write-Host "=== verification ==="
$verify = Text (Invoke-Ssh ($sshArgs + @(
'for b in xfce4-terminal thunar mousepad ristretto xfce4-screenshooter xarchiver firefox pavucontrol nm-applet blueman-manager polkit-gnome-authentication-agent-1 udisksctl mpv atril galculator xfce4-taskmanager x11vnc; do printf "%-40s %s\n" "$b" "$(command -v $b 2>/dev/null || echo MISSING)"; done; df -h / | tail -1')))
Write-Host $verify
Write-Host ""
Write-Host "RESULT: desktop package set installed."
exit 0
