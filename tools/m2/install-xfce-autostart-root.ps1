#requires -Version 5.1
<#
Enable XFCE autostart on the phone's console (owner runs this interactively).

Steps: verify local artifact hash -> stage the root script via scp -> verify the
staged hash -> run it with `sudo sh` through `ssh -t` (the password is typed only
into that SSH TTY, never read/stored/logged here) -> remove the staged file ->
poll up to ~100 s for the XFCE session and print a verification report.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\install-xfce-autostart-root.ps1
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

$scriptRel = "tools/m2/install-xfce-autostart-root.sh"
$expected = "161db19d4b48d47361a6648944838e2f99f776b6ab7a36c4c98a5b19907f6335"
if (-not (Test-Path $scriptRel)) { throw "missing $scriptRel" }
$localHash = (Get-FileHash -Algorithm SHA256 -Path $scriptRel).Hash.ToLower()
if ($localHash -ne $expected) { throw "local script hash mismatch: $localHash (expected $expected)" }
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
$transcript = Join-Path $outDir "xfce-autostart-install-$stamp.log"
$stage = "/tmp/xfce-autostart-root-$stamp.sh"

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
    Write-Host "=== running root step (you will be asked for the sudo password) ==="
    $install = Invoke-Ssh (@("-t", "-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
        "-o", "UserKnownHostsFile=$KnownHosts", "$User@$Target") + @("sudo sh $stage"))
    $installText = Text $install
    $installText | Tee-Object -FilePath $transcript
    $rc = $install.Rc
}
finally {
    if ($stageOk) { Invoke-Ssh ($sshArgs + @("rm -f $stage")) | Out-Null }
}

Write-Host ""
Write-Host "transcript: $transcript"
if ($rc -ne 0) {
    Write-Host "RESULT: ROOT STEP FAILED (rc=$rc) - /etc/inittab was rolled back automatically. See transcript."
    exit 1
}

Write-Host "=== waiting for the XFCE session on tty1 (up to ~100 s) ==="
$up = $false
for ($i = 0; $i -lt 50; $i++) {
    Start-Sleep -Seconds 2
    $r = Invoke-Ssh ($sshArgs + @('pgrep -x Xorg >/dev/null && pgrep -x xfce4-session >/dev/null && echo XFCE_UP || echo WAIT'))
    if (((Text $r).Trim()) -match "XFCE_UP") { $up = $true; break }
}
Write-Host ""
Write-Host "=== verification ==="
$verifyScript = @'
echo "--- uptime / console"; awk '{print "uptime_s=" $1}' /proc/uptime; cat /sys/class/tty/tty0/active
echo "--- X / XFCE processes (STAT: T = stopped/SIGTTIN is bad)"
ps -eo pid,ppid,pgid,stat,tty,args | grep -E 'Xorg|xterm|xfce4-session|xfwm4|xfce4-panel|xfdesktop|xfsettingsd' | grep -v grep
echo "--- stopped (T) GUI processes count"
ps -eo stat,args | grep -E 'Xorg|xfce|xterm' | grep -v grep | grep -c '^T' || true
echo "--- DRM connectors"
for f in /sys/class/drm/card0-*/status; do echo "$(basename $(dirname $f))=$(cat $f)"; done
echo "--- DP-1 enabled/mode"; cat /sys/class/drm/card0-DP-1/enabled 2>/dev/null; head -1 /sys/class/drm/card0-DP-1/modes 2>/dev/null
echo "--- DSI-1 enabled/mode"; cat /sys/class/drm/card0-DSI-1/enabled 2>/dev/null; head -1 /sys/class/drm/card0-DSI-1/modes 2>/dev/null
echo "--- Xorg errors"; grep -c '(EE)' /var/log/Xorg.0.log 2>/dev/null || echo "log-unreadable"
echo "--- Xorg driver/screens"; grep -E 'Using (fbdev|modesetting) driver|Output .* (connected|enabled)|Virtual screen' /var/log/Xorg.0.log 2>/dev/null | head -8
echo "--- xset (DISPLAY=:0)"
XAUTH=$(ls -t /home/pmos/.serverauth.* 2>/dev/null | head -1)
DISPLAY=:0 XAUTHORITY="$XAUTH" xset q 2>&1 | head -6
echo "--- .xfce-autostart-disabled marker"; ls -l /home/pmos/.xfce-autostart-disabled 2>&1
echo "--- inittab tty1"; grep '^tty1' /etc/inittab
echo "--- backups"; ls -l /etc/inittab.bak-xfce-* 2>&1 | tail -3
'@
$stamp2 = (Get-Date -Format "yyyyMMdd-HHmmss")
$devScript = "/tmp/xfce-verify-$stamp2.sh"
$b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes(($verifyScript -replace "`r`n","`n")))
$write = Invoke-Ssh ($sshArgs + @("printf '%s' '$b64' | base64 -d > $devScript"))
$verify = Text (Invoke-Ssh ($sshArgs + @("sh $devScript")))
$verify | Tee-Object -FilePath (Join-Path $outDir "xfce-autostart-verify-$stamp2.txt")
Invoke-Ssh ($sshArgs + @("rm -f $devScript")) | Out-Null

Write-Host ""
if (-not $up) {
    Write-Host "RESULT: XFCE session did not appear within ~100 s. Check the verification block and /var/log/Xorg.0.log."
    Write-Host "        A failed start also creates ~/.xfce-autostart-disabled and leaves a console shell on tty1."
    exit 1
}
Write-Host "RESULT: XFCE session is running on tty1 (autologin + startx)."
Write-Host "        Disable autostart: touch /home/pmos/.xfce-autostart-disabled"
exit 0
