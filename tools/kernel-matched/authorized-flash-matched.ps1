param(
    [string]$ExpectedSerial = "37d5a1f7",
    [string]$Candidate = "C:\AI\phone-to-desk\build\matched\boot-panel-matched.img",
    [string]$ExpectedSha = "923ae3d776e1303384458227577c2198d4f8780f0555ebc90a544c86fcbe3f12",
    [string]$ExpectedSize = "27590656",
    [string]$RollbackB = "C:\AI\phone-to-desk\artifacts\internal-display\panel\boot-panel-btf.img",
    [string]$RollbackBSha = "1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263",
    [string]$RollbackA = "C:\AI\phone-to-desk\artifacts\displayport\20261121-1640\candidate-stage-a\ufs-production-stageA.img",
    [string]$RollbackASha = "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0",
    [string]$Fastboot = "C:\Users\Izya1\AppData\Local\Android\Sdk\platform-tools\fastboot.exe",
    [int]$WaitMinutes = 20
)
# Gate M2 (matched kernel 7.0.0-sm8150-panel): ONE-SHOT boot_a flash executor.
# Exactly one flash command maximum. Never reboots, never touches another
# partition, never retries. Requires prior owner authorization for M2 only.
# Precondition: M1 module tree already installed on the device and verified.

$ErrorActionPreference = 'Continue'
$testDir = 'C:\AI\phone-to-desk\build\matched'
New-Item -ItemType Directory -Force -Path $testDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $testDir "flash-matched-$stamp.log"
$statusFile = Join-Path $testDir "flash-matched-$stamp.status"
function Log([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'), $m
    Add-Content -Path $log -Value $line -Encoding UTF8
}
function RunFB([string[]]$fbArgs) {
    Log ("RUN fastboot " + ($fbArgs -join ' '))
    $out = & $Fastboot @fbArgs 2>&1
    $code = $LASTEXITCODE
    $out | ForEach-Object { Log "OUT $_" }
    Log "RC $code"
    return [pscustomobject]@{ Out = ($out -join "`n"); Code = $code }
}
function StopPreflight([string]$why) {
    Log "STOP_PREFLIGHT: $why"
    Set-Content -Path $statusFile -Value "STOPPED $stamp $why" -Encoding UTF8
    exit 6
}

Set-Content -Path $statusFile -Value "WAITING $stamp" -Encoding UTF8
Log "=== Gate M2: one-shot boot_a flash of matched kernel image ==="
Log "host=$env:COMPUTERNAME user=$env:USERNAME"
Log "authorization: exactly ONE flash to boot_a; no reboot, no other partitions"

if (-not (Test-Path $Fastboot)) { StopPreflight "fastboot binary missing" }
if (-not (Test-Path $Candidate)) { StopPreflight "candidate missing" }
$sha = (Get-FileHash $Candidate -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item $Candidate).Length
Log "candidate=$Candidate sha256=$sha size=$size"
if ($sha -ne $ExpectedSha.ToLower()) { StopPreflight "candidate SHA-256 mismatch" }
if ("$size" -ne $ExpectedSize) { StopPreflight "candidate size mismatch" }

if (-not (Test-Path $RollbackB)) { StopPreflight "Candidate B rollback missing" }
if ((Get-FileHash $RollbackB -Algorithm SHA256).Hash.ToLower() -ne $RollbackBSha.ToLower()) { StopPreflight "Candidate B rollback hash mismatch" }
if (-not (Test-Path $RollbackA)) { StopPreflight "Stage A rollback missing" }
if ((Get-FileHash $RollbackA -Algorithm SHA256).Hash.ToLower() -ne $RollbackASha.ToLower()) { StopPreflight "Stage A rollback hash mismatch" }
Log "rollbacks verified: Candidate B 1fa6dabb…, Stage A 3b55051b…"

$agents = Get-Process fastboot,adb -ErrorAction SilentlyContinue
if ($agents) { Log ("WARN competing processes: " + (($agents | ForEach-Object { "$($_.ProcessName):$($_.Id)" }) -join ', ')) }

# wait for the fastboot device (owner puts the phone into fastboot manually)
$devArgs = @('-s', $ExpectedSerial, 'getvar', 'product')
$deadline = (Get-Date).AddMinutes($WaitMinutes)
$found = $false
while ((Get-Date) -lt $deadline) {
    $r = RunFB $devArgs
    if ($r.Code -eq 0 -and $r.Out -match 'msmnile|guacamole|product') { $found = $true; break }
    Start-Sleep -Seconds 5
}
if (-not $found) { StopPreflight "fastboot device $ExpectedSerial not found within $WaitMinutes min" }

$slot = RunFB @('-s', $ExpectedSerial, 'getvar', 'current-slot')
if ($slot.Code -ne 0 -or $slot.Out -notmatch 'current-slot:\s*a') { StopPreflight "current-slot is not a" }
$batt = RunFB @('-s', $ExpectedSerial, 'getvar', 'battery-voltage')
$maxd = RunFB @('-s', $ExpectedSerial, 'getvar', 'max-download-size')
if ($maxd.Out -notmatch 'max-download-size') { StopPreflight "degraded fastboot session (max-download-size not found) - refresh bootloader and rerun" }
Log "slot=a OK; battery line: $(($batt.Out -split "`n")[0]); max-download-size line: $(($maxd.Out -split "`n")[0])"

# exactly one write
$flash = RunFB @('-s', $ExpectedSerial, '-S', '128M', 'flash', 'boot_a', $Candidate)
if ($flash.Code -ne 0) {
    Log "FLASH_FAILED rc=$($flash.Code)"
    Set-Content -Path $statusFile -Value "FAILED $stamp rc=$($flash.Code)" -Encoding UTF8
    exit 7
}
if ($flash.Out -notmatch "Writing 'boot_a'\s+OKAY") {
    Log "FLASH_OUTPUT_UNEXPECTED"
    Set-Content -Path $statusFile -Value "UNCONFIRMED $stamp" -Encoding UTF8
    exit 8
}
$post = RunFB @('-s', $ExpectedSerial, 'getvar', 'current-slot')
Log "post-flash slot line: $(($post.Out -split "`n")[0])"
Log "FLASHED_OK - device left in fastboot; reboot is Gate M3 (separate authorization)"
Set-Content -Path $statusFile -Value "FLASHED $stamp" -Encoding UTF8
exit 0
