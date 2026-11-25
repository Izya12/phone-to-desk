<#
.SYNOPSIS
    Windows host wrapper for the reproducible GM1901 Debian STAGE 1 build.

.DESCRIPTION
    Runs tools/debian-migration/build-debian-rootfs.sh (host mode) through
    Git Bash, which starts exactly ONE privileged arm64 Docker build container
    and builds build/debian-rootfs/debian-root1.img from scratch.

    Afterwards this wrapper measures the NTFS side, which Docker containers
    cannot report faithfully:
      * logical file size
      * allocated (real) size via GetCompressedFileSizeW (sparse file aware)
      * NTFS sparse flag
      * SHA-256 and comparison with the in-container value
    and appends the allocation block to build/debian-rootfs/manifest.txt.

.PARAMETER SkipBuild
    Only measure the existing image (no build).

.PARAMETER KeepContainer
    Keep the build container running after a successful build for inspection.

.NOTES
    The build takes a while (debootstrap + package install under arm64 qemu
    binfmt, module tree decompression, image creation).  Run it in a background
    terminal; the full log is artifacts/debian-migration/rootfs/build-log.txt.
#>
[CmdletBinding()]
param(
    [switch]$SkipBuild,
    [switch]$KeepContainer
)

$ErrorActionPreference = 'Stop'

$repo      = (Resolve-Path (Join-Path $PSScriptRoot '..\..\..')).Path
$buildDir  = Join-Path $repo 'build\debian-rootfs'
$artDir    = Join-Path $repo 'artifacts\debian-migration\rootfs'
$img       = Join-Path $buildDir 'debian-root1.img'
$buildSh   = Join-Path $repo 'tools\debian-migration\build-debian-rootfs.sh'

New-Item -ItemType Directory -Force -Path $buildDir, $artDir | Out-Null
if (-not (Test-Path $buildSh)) { throw "build script missing: $buildSh" }

# ---- locate Git Bash ---------------------------------------------------------
$candidates = @(
    (Join-Path $env:ProgramFiles 'Git\bin\bash.exe')
)
if (${env:ProgramFiles(x86)}) {
    $candidates += (Join-Path ${env:ProgramFiles(x86)} 'Git\bin\bash.exe')
}
$git = Get-Command git -ErrorAction SilentlyContinue
if ($git) {
    $root = Split-Path -Parent (Split-Path -Parent $git.Source)
    $candidates += (Join-Path $root 'bin\bash.exe')
}
$bash = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $bash) { throw 'Git Bash (bash.exe) not found; install Git for Windows or run the bash script from Linux.' }

$repoMsys   = $repo.Replace('\', '/')
$buildMsys  = $buildSh.Replace('\', '/')

Write-Host '=================================================================='
Write-Host ' GM1901 Debian 13 arm64 STAGE 1 build (Windows wrapper)'
Write-Host " repo:  $repo"
Write-Host " image: $img  (8 GiB nominal, sparse)"
Write-Host " log:   $artDir\build-log.txt"
Write-Host '=================================================================='

if (-not $SkipBuild) {
    # host image placeholder: truncate to 0 and mark it NTFS-sparse HERE, where
    # no MSYS path conversion or quoting can interfere with fsutil.
    [System.IO.File]::Create($img).Close()
    & fsutil sparse setflag $img | Out-Null
    $flag = (& fsutil sparse queryflag $img | Out-String).Trim()
    if ($flag -match 'is set as sparse') { Write-Host '    NTFS sparse placeholder: OK' }
    else { Write-Warning "NTFS sparse flag not confirmed: $flag" }
    $env:GM1901_HOST_IMAGE_READY = '1'

    if ($KeepContainer) { $env:GM1901_KEEP_CONTAINER = '1' } else { Remove-Item Env:\GM1901_KEEP_CONTAINER -ErrorAction SilentlyContinue }
    Write-Host '>>> running reproducible build (bash host mode, one arm64 container) ...'
    & $bash --login -c "cd '$repoMsys' && bash '$buildMsys'"
    $rc = $LASTEXITCODE
    if ($rc -ne 0) { throw "build-debian-rootfs.sh failed with exit code $rc (see $artDir\build-log.txt)" }
}

if (-not (Test-Path $img)) { throw "image not found: $img" }

# ---- NTFS measurement --------------------------------------------------------
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class NtfsFileSize {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern uint GetCompressedFileSizeW(string lpFileName, out uint lpFileSizeHigh);
}
'@ -ErrorAction Stop
} catch {
    # type already loaded from a previous run in this session
}

$item     = Get-Item -LiteralPath $img
$logical  = $item.Length
$high     = [uint32]0
$low      = [NtfsFileSize]::GetCompressedFileSizeW($img, [ref]$high)
$allocated = if ($low -eq [uint32]::MaxValue) { -1 } else { ([int64]$high -shl 32) -bor [int64]$low }

$sha = (Get-FileHash -Algorithm SHA256 -LiteralPath $img).Hash.ToLower()
$shaFile = Join-Path $buildDir 'image.sha256'
$expected = ''
if (Test-Path $shaFile) {
    $expected = ((Get-Content -LiteralPath $shaFile -TotalCount 1) -split '\s+')[0].ToLower()
}
$sparseText = (& fsutil sparse queryflag $img | Out-String).Trim()
$isSparse = $sparseText -match 'is set as sparse'

# ---- append host allocation block to the manifest ----------------------------
$manifest = Join-Path $buildDir 'manifest.txt'
if (Test-Path $manifest) {
    $already = Select-String -LiteralPath $manifest -Pattern '^HOST \(NTFS\) SPARSE ALLOCATION -- measured on the Windows host' -Quiet
    if (-not $already) {
        $cmp = if ($expected) { if ($sha -eq $expected) { 'YES' } else { "NO (host=$sha container=$expected)" } } else { 'unknown' }
        Add-Content -LiteralPath $manifest -Value @(
            '',
            'HOST (NTFS) SPARSE ALLOCATION -- measured on the Windows host',
            '--------------------------------------------------------------',
            "Logical size      : $logical bytes",
            "Allocated (real)  : $allocated bytes on NTFS",
            "Sparse flag       : $(if ($isSparse) { 'set' } else { 'NOT set' })",
            "Host SHA-256      : $sha",
            "Host = in-container SHA-256: $cmp"
        )
    }
}

Write-Host ''
Write-Host '=== STAGE 1 image (Windows host measurement) ==='
Write-Host ("  path:             {0}" -f $img)
Write-Host ("  logical size:     {0} bytes ({1:N2} GiB)" -f $logical, ($logical / 1GB))
Write-Host ("  allocated (NTFS): {0} bytes ({1:N1} MiB)" -f $allocated, ($allocated / 1MB))
Write-Host ("  sparse flag:      {0}" -f $(if ($isSparse) { 'set' } else { 'NOT set' }))
Write-Host ("  sha256:           {0}" -f $sha)
if ($expected) {
    Write-Host ("  matches in-container sha256: {0}" -f $(if ($sha -eq $expected) { 'YES' } else { 'NO' }))
}
Write-Host ("  manifest:         {0}" -f $manifest)
Write-Host ("  validation:       {0}" -f (Join-Path $buildDir 'metadata-validation.txt'))
Write-Host ("  build log:        {0}" -f (Join-Path $artDir 'build-log.txt'))
Write-Host '================================================='
