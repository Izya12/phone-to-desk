#requires -Version 5.1
<#
Deploy the per-user XFCE autostart files to the phone (pmos-owned, no sudo):
  ~/.profile        (starts XFCE on tty1 only)
  ~/.xinitrc        (xterm-pty wrapper -> .xfce-session)
  ~/.xfce-session   (dbus-run-session -- xfce4-session </dev/null)

Existing files, if any, are backed up as <name>.bak-<stamp> before writing.
Verify on the device with sha256sum afterwards.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\deploy-xfce-user-files.ps1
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

$files = [ordered]@{
    "~/.profile"      = "tools/m2/xfce-autostart/profile"
    "~/.xinitrc"      = "tools/m2/xfce-autostart/xinitrc"
    "~/.xfce-session" = "tools/m2/xfce-autostart/xfce-session"
}
$modes = [ordered]@{ "~/.profile" = "0644"; "~/.xinitrc" = "0755"; "~/.xfce-session" = "0755" }

$sshArgs = @("-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
             "-o", "UserKnownHostsFile=$KnownHosts", "-o", "BatchMode=yes",
             "-o", "ConnectTimeout=10", "$User@$Target")

function Invoke-Ssh([string[]]$Arguments) {
    $saved = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & $SshExe @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    finally { $ErrorActionPreference = $saved }
    return [pscustomobject]@{ Output = @($out); Rc = $code }
}

$stamp = (Get-Date -Format "yyyyMMdd-HHmmss")
foreach ($remote in $files.Keys) {
    $local = $files[$remote]
    if (-not (Test-Path $local)) { throw "missing $local" }
    $bytes = [IO.File]::ReadAllBytes((Resolve-Path $local))
    $b64 = [Convert]::ToBase64String($bytes)
    $hash = (Get-FileHash -Algorithm SHA256 -Path $local).Hash.ToLower()
    $escaped = $remote.Replace('~', '$HOME')
    $script = "set -e; f=`"$escaped`"; if [ -e `"`$f`" ]; then cp -p `"`$f`" `"`$f.bak-$stamp`"; fi; " +
              "printf '%s' '$b64' | base64 -d > `"`$f`"; chmod $($modes[$remote]) `"`$f`"; " +
              "sha256sum `"`$f`""
    $r = Invoke-Ssh ($sshArgs + @($script))
    $text = (($r.Output | ForEach-Object { "$_" }) -join "`n")
    if ($r.Rc -ne 0) { throw "deploy of $remote failed: $text" }
    if ($text -notmatch [regex]::Escape($hash)) { throw "hash mismatch for $remote : $text (expected $hash)" }
    Write-Host ("[PASS] {0}  {1}  (sha256 {2})" -f $remote, $modes[$remote], $hash.Substring(0,16))
}
Write-Host ""
Write-Host "User-side autostart files deployed. Root step (inittab autologin) is separate:"
Write-Host "  powershell -ExecutionPolicy Bypass -File tools\m2\install-xfce-autostart-root.ps1"
exit 0
