#requires -Version 5.1
<#
Install AnyDesk on the phone as a Debian arm64 chroot (AnyDesk has no
Alpine/musl build; gcompat was tested and aborts in GLib/GIO).

Owner runs this interactively. Steps: verify local script + payload hashes,
copy, verify on device, extract the payload as pmos, run the installer as root
with `ssh -t` (password only in that TTY), then poll for the AnyDesk process and
report its ID.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\install-anydesk-chroot.ps1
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

$scriptRel = "tools/m2/install-anydesk-chroot.sh"
$bundleRel = "artifacts/anydesk/anydesk-bundle.tar.gz"
$scriptSha = "b2be917ee3c05aa6620290a4bc767a4c9207223ab3f8f609048fef9eb1266a45"
$bundleSha = "bad132d4333d841bef5bf514f2f801c375966aff8728cdbcf9001daa5979e48b"

foreach ($f in @($scriptRel, $bundleRel)) { if (-not (Test-Path $f)) { throw "missing $f" } }
$sh = (Get-FileHash -Algorithm SHA256 -Path $scriptRel).Hash.ToLower()
$bh = (Get-FileHash -Algorithm SHA256 -Path $bundleRel).Hash.ToLower()
if ($sh -ne $scriptSha) { throw "script hash mismatch: $sh" }
if ($bh -ne $bundleSha) { throw "bundle hash mismatch: $bh" }
Write-Host ("[PASS] script  {0}" -f $sh.Substring(0,16))
Write-Host ("[PASS] bundle  {0}  ({1:N1} MB)" -f $bh.Substring(0,16), ((Get-Item $bundleRel).Length/1MB))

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
$transcript = Join-Path $outDir "anydesk-install-$stamp.log"

Write-Host "=== copying payload (about 47 MB) ==="
$scpBundle = (& $ScpExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KnownHosts `
    $bundleRel "$User@${Target}:/tmp/anydesk-bundle.tar.gz" 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) { throw "bundle copy failed: $scpBundle" }
$stage = "/tmp/install-anydesk-$stamp.sh"
$scpScript = (& $ScpExe -i $KeyPath -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$KnownHosts `
    $scriptRel "$User@${Target}:$stage" 2>&1 | Out-String)
if ($LASTEXITCODE -ne 0) { throw "script copy failed: $scpScript" }

$devHashes = Text (Invoke-Ssh ($sshArgs + @(
    "sha256sum /tmp/anydesk-bundle.tar.gz $stage | cut -d' ' -f1")))
if ($devHashes -notmatch [regex]::Escape($bh) -or $devHashes -notmatch [regex]::Escape($sh)) {
    throw "device-side hash mismatch: $devHashes"
}
Write-Host "[PASS] payload hashes verified on the device"

Write-Host "=== extracting payload as pmos ==="
$extract = Text (Invoke-Ssh ($sshArgs + @(
    "cd /tmp && rm -rf anydesk-bundle && tar xzf anydesk-bundle.tar.gz && ls -l anydesk-bundle")))
Write-Host $extract
if ($extract -notmatch "anydesk" -or $extract -notmatch "debian-rootfs") { throw "payload extraction failed" }

Write-Host ""
Write-Host "=== installing the Debian chroot + AnyDesk as root (sudo password required) ==="
Write-Host "    this downloads Debian packages over Wi-Fi; expect several minutes."
$run = Invoke-Ssh (@("-t", "-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
    "-o", "UserKnownHostsFile=$KnownHosts", "$User@$Target") + @("sudo sh $stage"))
$text = Text $run
$text | Tee-Object -FilePath $transcript
$rc = $run.Rc

Write-Host "=== cleaning staged files ==="
Invoke-Ssh ($sshArgs + @("rm -f /tmp/anydesk-bundle.tar.gz $stage")) | Out-Null

Write-Host ""
Write-Host "transcript: $transcript"
if ($rc -ne 0) {
    Write-Host "RESULT: ANYDESK INSTALL FAILED (rc=$rc). See transcript; the launcher/chroot may be partially present."
    exit 1
}

Write-Host "=== waiting for AnyDesk to start in the session (up to ~90 s) ==="
$up = $false
for ($i = 0; $i -lt 45; $i++) {
    Start-Sleep -Seconds 2
    $r = Text (Invoke-Ssh ($sshArgs + @('pgrep -u 10000 -f /opt/anydesk/anydesk >/dev/null && echo AD_UP || echo WAIT')))
    if ($r -match "AD_UP") { $up = $true; break }
}
Write-Host ""
Write-Host "=== verification ==="
$verify = @'
echo "--- process"
pgrep -u 10000 -af /opt/anydesk/anydesk || echo "not running"
echo "--- chroot"
ls -ld /opt/debian /opt/debian/opt/anydesk/anydesk 2>&1
echo "--- logs"
tail -15 /var/log/anydesk-start.log 2>/dev/null
echo "--- anydesk config dir"
ls -la /home/pmos/.anydesk 2>/dev/null | head -12
echo "--- anydesk ID candidates"
grep -rhoE 'ad\.anynet\.id[^ ]*|[0-9]{9,10}' /home/pmos/.anydesk/*.conf /home/pmos/.anydesk/system.conf 2>/dev/null | head -8
echo "--- xsession"
pgrep -u 10000 -f xfce4-session >/dev/null && echo XFCE_UP
echo "--- disk"
df -h / | tail -1
'@
$stamp2 = (Get-Date -Format "yyyyMMdd-HHmmss")
$devScript = "/tmp/anydesk-verify-$stamp2.sh"
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($verify -replace "`r`n","`n")))
Invoke-Ssh ($sshArgs + @("printf '%s' '$b64' | base64 -d > $devScript")) | Out-Null
$vtext = Text (Invoke-Ssh ($sshArgs + @("sh $devScript")))
$vtext | Tee-Object -FilePath (Join-Path $outDir "anydesk-verify-$stamp2.txt")
Invoke-Ssh ($sshArgs + @("rm -f $devScript")) | Out-Null

Write-Host ""
if (-not $up) {
    Write-Host "RESULT: installed, but AnyDesk is not running yet. Inspect the log above and /var/log/anydesk-start.log."
    exit 1
}
Write-Host "RESULT: AnyDesk is running inside the Debian chroot on DISPLAY=:0 (user pmos)."
exit 0
