<#
.SYNOPSIS
  Build the GM1901 subsystem kernel offline (Windows/PowerShell entry point).

.DESCRIPTION
  Mirrors tools/bringup/build_kernel.sh for hosts without bash. The kernel tree
  lives in a Docker volume (native Linux filesystem) because a 7.0 build over a
  Windows bind mount is dominated by per-file I/O.

  The tree is materialised inside the volume from the repository's git objects
  (`git -C build/kernel-src archive HEAD`), never from a Windows tar: a
  Windows-created tar normalises file-name case (xt_TCPMSS.c -> xt_tcpmss.c)
  and loses POSIX exec bits, both of which break Kbuild. A pristine copy is
  kept at /build/pristine; each build can reset /build/src from it.

.EXAMPLE
  powershell -File tools/bringup/build-kernel.ps1 -Reset -Out build/bringup-kernel -LocalVersion -sm8150-subsys
#>
param(
    [switch]$Reset,
    [switch]$Reseed,
    [switch]$NoPatches,
    [string]$Out = "build/bringup-kernel",
    [int]$Jobs = 8,
    [string]$LocalVersion = "-sm8150-subsys",
    [string]$Volume = "gm1901-kbuild",
    [string]$BaseConfig = "build/matched/config-panel-matched.aarch64",
    [string]$Fragment = "tools/bringup/config-fragment.aarch64",
    [string]$Image = "pmos-kbuild:7.0"
)

$ErrorActionPreference = "Stop"
$root = (Get-Location).Path.Replace("\", "/")
$outHost = (Join-Path (Get-Location).Path $Out).Replace("\", "/")

Write-Host "=== docker volume $Volume ==="
docker volume create $Volume | Out-Null

$hasPristine = $false
if (-not $Reseed) {
    docker run --rm -v "${Volume}:/build" $Image test -f /build/pristine/Makefile 2>$null | Out-Null
    $hasPristine = ($LASTEXITCODE -eq 0)
}
if (-not $hasPristine) {
    Write-Host "=== materialising pristine kernel tree from git HEAD (volume $Volume) ==="
    docker run --rm -v "${Volume}:/build" -v "${root}:/w" $Image bash -c @'
set -e
cd /w/build/kernel-src
rm -rf /build/src /build/pristine
mkdir -p /build/src
git -c core.autocrlf=false archive --format=tar HEAD | tar -x -C /build/src
find /build/src -type f -exec chmod u+x {} +
cp -a /build/src /build/pristine
echo PRISTINE_OK
'@
    if ($LASTEXITCODE -ne 0) { throw "pristine kernel tree materialisation failed" }
}
elseif ($Reset.IsPresent -or $Reseed.IsPresent) {
    Write-Host "=== resetting /build/src from pristine ==="
    docker run --rm -v "${Volume}:/build" $Image bash -c 'rm -rf /build/src && cp -a /build/pristine /build/src'
    if ($LASTEXITCODE -ne 0) { throw "kernel tree reset failed" }
}

$patchFlag = @()
if ($NoPatches) { $patchFlag = @("--no-patches") }

Write-Host "=== building ($Jobs jobs) ==="
docker run --rm -v "${Volume}:/build" -v "${root}:/w" `
    -e BRINGUP_INSIDE=1 -e REPO=/w $Image `
    bash /w/tools/bringup/build_kernel_inside.sh `
        --src /build/src --out /build/out --jobs $Jobs `
        --base-config "/w/$BaseConfig" --fragment "/w/$Fragment" `
        --localversion $LocalVersion @patchFlag
$buildRc = $LASTEXITCODE

Write-Host "=== copying artifacts to $Out ==="
New-Item -ItemType Directory -Force -Path $outHost | Out-Null
docker run --rm -v "${Volume}:/build" -v "${outHost}:/out" $Image `
    bash -c 'mkdir -p /out && cp -a /build/out/. /out/'

if ($buildRc -ne 0) {
    Write-Host "BUILD_FAILED rc=$buildRc (logs copied to $Out)"
    exit $buildRc
}
Write-Host "BUILD_EVIDENCE=$Out"
