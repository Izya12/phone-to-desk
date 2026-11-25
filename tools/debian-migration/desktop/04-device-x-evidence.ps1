# 04-device-x-evidence.ps1 -- host-side driver: stream the read-only remote
# evidence script over SSH and store it under artifacts/debian-migration/desktop.
#
# Read-only by construction: the remote script performs no writes/installs and
# only reads X/DRM/session state (`xset q` is a read).  Canonical SSH access per
# docs/debian-migration/_established-facts.md §9.
param(
    [string]$RepoRoot = 'C:\AI\phone-to-desk'
)
$ErrorActionPreference = 'Stop'
$remoteScript = Join-Path $RepoRoot 'tools\debian-migration\desktop\04-device-x-evidence.remote.sh'
$outFile      = Join-Path $RepoRoot 'artifacts\debian-migration\desktop\04-device-x-evidence.txt'
$sshKey       = Join-Path $RepoRoot '.sshwork\id_ed25519'
$knownHosts   = Join-Path $RepoRoot '.sshwork\known_hosts.displayport'
$target       = 'pmos@10.187.1.109'

$remote = Get-Content -Raw -LiteralPath $remoteScript
$out = $remote | ssh -i $sshKey `
        -o StrictHostKeyChecking=yes `
        -o UserKnownHostsFile=$knownHosts `
        -o BatchMode=yes -o ConnectTimeout=10 `
        $target 'sh -s' 2>&1
$text = ($out | Out-String)
Set-Content -LiteralPath $outFile -Value $text -Encoding utf8NoBOM
Write-Host "wrote $outFile ($($text.Length) chars)"
