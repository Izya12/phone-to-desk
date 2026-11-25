#requires -Version 5.1
<#
Install the restricted pstore diagnostic helper on the phone (owner-authorized,
interactive, one-time). This script does NOT grant general sudo: it installs
only /usr/local/sbin/pstore-export-ro and the single-entry sudoers drop-in,
validated by visudo and by functional/negative tests inside the installer.

The owner's sudo password is typed into the SSH TTY (ssh -t) and is never read,
stored, echoed or logged by this script.

Usage (owner runs this in their own terminal):
  powershell -ExecutionPolicy Bypass -File tools\m2\install-pstore-helper.ps1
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

$expected = [ordered]@{
    "tools/m2/install-pstore-helper.sh"          = "6494f74702cc7f44784fabb22f8187c6df1ddcb1022bfcf5629361bfe5f2207c"
    "tools/m2/pstore-export-ro"                  = "c347e53baf4adf091bf3aef96e6ea0a5d1e3f23aeab8e732fbc087a7346d188c"
    "tools/m2/sudoers/90-pmos-agent-diagnostics" = "86f9a8d3950db0eba3653c10a1ca7fa0029a728d79ece66bb09662d51ec908b8"
}

# Native commands (ssh/scp) write normal diagnostics to stderr; with
# ErrorActionPreference=Stop that is raised as a terminating NativeCommandError
# (this used to abort the wrapper after a successful install). Run them with the
# local preference Continue and judge success by the exit code only.
function Invoke-Native {
    param(
        [Parameter(Mandatory = $true)][string]$Exe,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )
    $saved = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = & $Exe @Arguments 2>&1
        $code = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $saved
    }
    return [pscustomobject]@{ Output = @($out); Rc = $code }
}

function Format-NativeOutput {
    param($Result)
    return (($Result.Output | ForEach-Object { "$_" }) -join "`n")
}

Write-Host "=== verifying local artifacts ==="
foreach ($rel in $expected.Keys) {
    if (-not (Test-Path $rel)) { throw "missing $rel" }
    $h = (Get-FileHash -Algorithm SHA256 -Path $rel).Hash.ToLower()
    if ($h -ne $expected[$rel]) { throw "hash mismatch for $rel : $h" }
    Write-Host ("[PASS] {0} {1}" -f $h.Substring(0, 16), $rel)
}

$installer = (Resolve-Path "tools/m2/install-pstore-helper.sh").Path
$localHash = (Get-FileHash -Algorithm SHA256 -Path $installer).Hash.ToLower()

$outDir = "artifacts/m2-validation"
if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
$stamp = (Get-Date -Format "yyyyMMdd-HHmmss")
$transcript = Join-Path $outDir "install-pstore-helper-$stamp.log"

$sshArgs = @("-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
             "-o", "UserKnownHostsFile=$KnownHosts", "-o", "BatchMode=yes",
             "-o", "ConnectTimeout=10", "$User@$Target")

Write-Host "=== pre-check: active SSH sessions on the phone ==="
$peers = Invoke-Native -Exe $SshExe -Arguments ($sshArgs + @('ss -tn state established 2>/dev/null | grep ":22"'))
Format-NativeOutput $peers | ForEach-Object { if ($_) { Write-Host ("  " + $_) } }

$stage = "/tmp/m2-install-$stamp.sh"
$stageHashOk = $false
try {
    Write-Host "=== staging installer at $stage (pmos-writable, hash-verified before use) ==="
    $scp = Invoke-Native -Exe $ScpExe -Arguments @(
        "-i", $KeyPath, "-o", "StrictHostKeyChecking=yes",
        "-o", "UserKnownHostsFile=$KnownHosts", $installer, "$User@${Target}:$stage")
    if ($scp.Rc -ne 0) { throw "scp failed: $(Format-NativeOutput $scp)" }

    $devHashRes = Invoke-Native -Exe $SshExe -Arguments ($sshArgs + @("sha256sum $stage | cut -d' ' -f1"))
    if ($devHashRes.Rc -ne 0) { throw "device hash check failed: $(Format-NativeOutput $devHashRes)" }
    $devHash = ((Format-NativeOutput $devHashRes).Trim() -split "`n")[-1].Trim()
    if ($devHash -ne $localHash) { throw "staged installer hash mismatch: device=$devHash local=$localHash" }
    $stageHashOk = $true
    Write-Host "[PASS] staged installer hash matches ($localHash)"

    Write-Host ""
    Write-Host "=== running installer as root (you will be asked for the sudo password) ==="
    Write-Host "    the password is typed only into the SSH terminal; it is not logged."
    $install = Invoke-Native -Exe $SshExe -Arguments (@("-t", "-i", $KeyPath,
        "-o", "StrictHostKeyChecking=yes", "-o", "UserKnownHostsFile=$KnownHosts",
        "$User@$Target") + @("sudo sh $stage"))
    $installText = Format-NativeOutput $install
    $installText | Tee-Object -FilePath $transcript
    $rc = $install.Rc
}
finally {
    if ($stageHashOk) {
        Write-Host "=== removing staged installer ==="
        Invoke-Native -Exe $SshExe -Arguments ($sshArgs + @("rm -f $stage")) | Out-Null
    }
}

Write-Host ""
Write-Host "transcript: $transcript"
if ($rc -ne 0) {
    Write-Host "RESULT: INSTALL FAILED (rc=$rc). The installer rolls back on failure; inspect the transcript."
    exit 1
}
Write-Host "RESULT: INSTALL SUCCEEDED. Next: powershell -ExecutionPolicy Bypass -File tools\m2\collect-pstore.ps1"
exit 0
