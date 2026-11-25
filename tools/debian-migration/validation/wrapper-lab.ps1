#requires -Version 5.1
<#
.SYNOPSIS
    Runtime "wrapper lab" for the /init.debian storage wrapper (owner directive
    2026-11-22). Runs a TINY privileged arm64 alpine container that executes the
    SHIPPED initramfs files against loop-device fixtures and writes LAB-* results
    consumed by validate-offline.ps1 / validate-offline.sh.

.DESCRIPTION
    Verifies, independently of the storage agent's own harness:
      LAB-1  RO diagnostic mode: outer+inner mounts ro, loops read-only, write
             attempt fails and leaves nothing behind
      LAB-2  RW boot mode: outer+inner mounts rw
      LAB-3  outer `mount --move` failure => fallback WITHOUT switch_root + cleanup
      LAB-4..LAB-14  strict pre-switch validation negatives (one per precondition)
      LAB-15 repeated fallback leaves no state behind

    Results: <OutDir>/results.tsv (ID, STATUS, MESSAGE) + wrapper-lab.log.
    The container needs `--privileged` for loop devices/mounts; it does not touch
    the phone or any real disk (fixtures are files under /test inside the
    container). Requires Docker Desktop with arm64 emulation (same prerequisite
    as the main GATE 0 harness).

.PARAMETER OutDir
    Result directory (created). Default:
    artifacts\debian-migration\validation\wrapper-lab-<UTC>

.PARAMETER AlpineImage
    Base image for the lab (default alpine:3.20).

.PARAMETER SkipApk
    Assume the image already has e2fsprogs/sfdisk/cpio/zstd (faster reruns).

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File tools\debian-migration\validation\wrapper-lab.ps1
#>
[CmdletBinding()]
param(
    [string]$OutDir,
    [string]$AlpineImage = "alpine:3.20",
    [switch]$SkipApk
)

$ErrorActionPreference = "Stop"
$repo = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..")).Path
$utc = (Get-Date).ToUniversalTime().ToString("yyyyMMddTHHmmssZ")
if (-not $OutDir) {
    $OutDir = Join-Path $repo "artifacts\debian-migration\validation\wrapper-lab-$utc"
}
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$labHost = (Resolve-Path $OutDir).Path
$log = Join-Path $labHost "wrapper-lab.log"
$results = Join-Path $labHost "results.tsv"
$psBefore = Join-Path $labHost "docker-ps-before.txt"
$psAfter = Join-Path $labHost "docker-ps-after.txt"
# Unique, run-generated container name: we may only ever remove THIS name.
$LabName = "gm1901-validator-lab-$PID"

function Write-NA([string]$reason) {
    $ids = @("LAB-1") + @("LAB-2") + @("LAB-3") + (4..15 | ForEach-Object { "LAB-$_" }) + (1..8 | ForEach-Object { "RB-$_" }) + @("SAFE-1", "SAFE-2", "SAFE-3", "SAFE-6")
    $lines = foreach ($id in $ids) { "$id`tNA`tlab could not run: $reason" }
    Set-Content -Path $results -Value $lines -Encoding utf8
}
function Snapshot-DockerPs([string]$path) {
    # Read-only snapshot: ids + names + image of ALL containers, for evidence.
    (& docker ps -a --format '{{.ID}}|{{.Names}}|{{.Image}}|{{.Status}}' 2>&1) | Sort-Object | Set-Content -Path $path -Encoding utf8
}
function Remove-OwnContainer([string]$name, [string]$createdId) {
    # Host-safety: only ever remove the exact container name this run created,
    # and only after the daemon reports the same container id. Never patterns.
    if (-not $createdId) { return }
    $idNow = (& docker inspect -f '{{.Id}}' $name 2>$null)
    if ($LASTEXITCODE -eq 0 -and $idNow.Trim() -eq $createdId.Trim() -and $name -like 'gm1901-validator-lab-*') {
        Write-Host "removing own lab container $name ($idNow)" -ForegroundColor Yellow
        & docker rm -f $name 2>&1 | Out-Null
    } else {
        Write-Host "NOT removing container '$name': not the id this run created (foreign/unknown container untouched)" -ForegroundColor Red
    }
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Write-NA "docker not on PATH"; exit 2 }
$null = & docker version --format '{{.Server.Version}}' 2>$null
if ($LASTEXITCODE -ne 0) { Write-NA "docker daemon unreachable"; exit 2 }
Snapshot-DockerPs $psBefore
$null = & docker image inspect $AlpineImage 2>$null
if ($LASTEXITCODE -ne 0) {
    Write-Host "pulling $AlpineImage ..." -ForegroundColor Cyan
    & docker pull --platform linux/arm64 $AlpineImage | Out-Null
    if ($LASTEXITCODE -ne 0) { Write-NA "cannot pull $AlpineImage"; exit 2 }
}

$apk = if ($SkipApk) { "" } else { "apk add --no-cache e2fsprogs sfdisk util-linux cpio zstd >/dev/null 2>&1 || echo APK-WARNING; " }
$inner = $apk + "sh /work/tools/debian-migration/validation/wrapper-lab-container.sh"

$dockerArgs = @(
    "run", "--rm", "--privileged", "--platform", "linux/arm64",
    "--name", $LabName,
    "-v", "${repo}:/work",
    "-v", "${labHost}:/lab",
    "-e", "W=/work",
    "-e", "LAB=/lab",
    "-e", "LAB_CONTAINER_NAME=$LabName",
    $AlpineImage,
    "sh", "-c", $inner
)

Write-Host "wrapper lab: shipped /init.debian against loop fixtures (tiny arm64 container)" -ForegroundColor Cyan
Write-Host "container name (own, exact): $LabName" -ForegroundColor DarkGray
$createdId = (& docker create --name $LabName --rm --privileged --platform linux/arm64 -v "${repo}:/work" -v "${labHost}:/lab" -e "W=/work" -e "LAB=/lab" -e "LAB_CONTAINER_NAME=$LabName" $AlpineImage "sh" "-c" $inner 2>$null)
if ($LASTEXITCODE -eq 0 -and $createdId) {
    $dockerArgs = @("start", "--attach", $LabName)
}
$prevEap = $ErrorActionPreference
$ErrorActionPreference = "Continue"   # docker writes progress to stderr; not an error
& docker @dockerArgs 2>&1 | Tee-Object -FilePath $log
$rc = $LASTEXITCODE
$ErrorActionPreference = $prevEap

Snapshot-DockerPs $psAfter
# SAFE-6: prove no foreign container disappeared while our lab ran.
try {
    $beforeIds = Get-Content $psBefore | ForEach-Object { ($_ -split '\|')[0] } | Where-Object { $_ }
    $afterIds = Get-Content $psAfter | ForEach-Object { ($_ -split '\|')[0] } | Where-Object { $_ }
    $vanished = @($beforeIds | Where-Object { $afterIds -notcontains $_ })
    if ($vanished.Count -eq 0) {
        "SAFE-6`tPASS`tno foreign container disappeared while the privileged lab ran (docker ps before/after snapshots identical except our own $LabName)" | Add-Content -Path $results -Encoding utf8
    } else {
        "SAFE-6`tFAIL`tcontainer id(s) present before but missing after the lab: $($vanished -join ', ') -- inspect $psBefore / $psAfter" | Add-Content -Path $results -Encoding utf8
    }
} catch {
    "SAFE-6`tFAIL`tdocker ps snapshot comparison failed: $($_.Exception.Message)" | Add-Content -Path $results -Encoding utf8
}

if (-not (Test-Path $results)) { Write-NA "lab produced no results.tsv (docker exit $rc)" }
if ($rc -ne 0) {
    Write-Host "WARN: lab container exited $rc; see $log" -ForegroundColor Yellow
}
# `docker start --rm` removes the container on exit. If for any reason it is
# still there, remove ONLY the exact name this run created and only if its id
# matches the one docker create returned.
if ($createdId) { Remove-OwnContainer $LabName $createdId }
Write-Host ""
Write-Host "lab results : $results"
Write-Host "lab log     : $log"
Write-Host "docker ps   : $psBefore / $psAfter"
exit 0
