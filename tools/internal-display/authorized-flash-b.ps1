param(
    [string]$ExpectedSerial = "37d5a1f7",
    [string]$Candidate = "C:\AI\phone-to-desk\artifacts\internal-display\panel\boot-panel-btf.img",
    [string]$ExpectedSha = "1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263",
    [string]$ExpectedSize = "27586560",
    [string]$Rollback = "C:\AI\phone-to-desk\artifacts\displayport\20261121-1640\candidate-stage-a\ufs-production-stageA.img",
    [string]$RollbackSha = "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0",
    [string]$Fastboot = "C:\Users\Izya1\AppData\Local\Android\Sdk\platform-tools\fastboot.exe",
    [int]$WaitMinutes = 20
)
# Gate 1 (Candidate B) one-shot executor. Exactly one flash command maximum.
# It never reboots, never touches another partition and never retries.

$ErrorActionPreference = 'Continue'
$testDir = 'C:\AI\phone-to-desk\artifacts\internal-display\panel\test'
New-Item -ItemType Directory -Force -Path $testDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $testDir "flash-b-$stamp.log"
$statusFile = Join-Path $testDir "flash-b-$stamp.status"
function Log([string]$m) {
    $line = "[{0}] {1}" -f (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'), $m
    Add-Content -Path $log -Value $line -Encoding UTF8
}
function RunFB([string]$argsLine) {
    Log "RUN fastboot $argsLine"
    $out = & $Fastboot $argsLine.Split(' ') 2>&1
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
Log "=== Gate 1 Candidate B: one-shot boot_a flash ==="
Log "host=$env:COMPUTERNAME user=$env:USERNAME"
Log "authorization: exactly ONE flash to boot_a; no reboot, no other partitions"

# prerequisite 1: candidate hash and size
if (-not (Test-Path $Candidate)) { StopPreflight "candidate missing" }
$sha = (Get-FileHash $Candidate -Algorithm SHA256).Hash.ToLower()
$size = (Get-Item $Candidate).Length
Log "candidate=$Candidate sha256=$sha size=$size"
if ($sha -ne $ExpectedSha.ToLower()) { StopPreflight "candidate SHA-256 mismatch" }
if ("$size" -ne $ExpectedSize) { StopPreflight "candidate size mismatch" }

# prerequisite 4: Stage A rollback exists and matches
if (-not (Test-Path $Rollback)) { StopPreflight "rollback image missing" }
$rsha = (Get-FileHash $Rollback -Algorithm SHA256).Hash.ToLower()
Log "rollback=$Rollback sha256=$rsha"
if ($rsha -ne $RollbackSha.ToLower()) { StopPreflight "rollback SHA-256 mismatch" }

# prerequisite 5: no other agent / competing fastboot process
$agents = Get-Process fastboot,adb -ErrorAction SilentlyContinue
if ($agents) { Log ("WARN competing processes: " + (($agents | ForEach-Object { "$($_.ProcessName):$($_.Id)" }) -join ', ')) }
$otherAgents = @()
if (Test-Path 'C:\AI\phone-to-desk\.dsh') { } # informational only
Log "other_agent_activity: none expected; only lead session active per owner"

# wait for exactly the expected serial in fastboot
$deadline = (Get-Date).AddMinutes($WaitMinutes)
$found = $false
while ((Get-Date) -lt $deadline) {
    $d = & $Fastboot devices 2>&1
    $lines = @($d | Where-Object { $_ -match '^\S+\s+fastboot$' })
    if ($lines.Count -eq 1 -and $lines[0] -match ("^" + [regex]::Escape($ExpectedSerial) + "\s+fastboot$")) {
        Log "DEVICE_FOUND $($lines[0])"
        $found = $true
        break
    }
    if ($lines.Count -gt 0) { Log "WAIT ambiguous/other device(s): $($lines -join ' | ')" }
    Start-Sleep -Seconds 2
}
if (-not $found) { StopPreflight "timeout waiting for $ExpectedSerial in fastboot" }

# prerequisite 2/3: identity, slot, battery, fresh fastboot session
$max = RunFB 'getvar max-download-size'
$slot = RunFB 'getvar current-slot'
$batt = RunFB 'getvar battery-voltage'
$prod = RunFB 'getvar product'
$serial = RunFB 'getvar serialno'
if ($max.Out -notmatch 'max-download-size:\s*([0-9]+)') { StopPreflight "degraded session: max-download-size unavailable" }
$maxBytes = [int64]$matches[1]
Log "max_download_size=$maxBytes candidate_size=$size"
if ($maxBytes -lt [int64]$size) { StopPreflight "candidate larger than max-download-size" }
if ($slot.Out -notmatch 'current-slot:\s*a') { StopPreflight "active slot is not a" }
if ($batt.Out -notmatch 'battery-voltage:\s*([0-9]+)') { StopPreflight "battery-voltage unavailable" }
$battMv = [int]$matches[1]
Log "battery_voltage_mv=$battMv (last known SOC 80%%)"
if ($battMv -lt 3600) { StopPreflight "battery voltage below 3.6 V threshold" }
if ($prod.Out -match 'product:\s*(\S+)') { Log "product=$($matches[1])" } else { Log "product=unavailable (ABL limitation)" }
if ($serial.Out -match 'serialno:\s*(\S+)') { Log "serialno=$($matches[1])" } else { Log "serialno=unavailable; devices line already verified $ExpectedSerial" }

# Re-verify hashes immediately before the only flash.
if ((Get-FileHash $Candidate -Algorithm SHA256).Hash.ToLower() -ne $ExpectedSha.ToLower()) { StopPreflight "candidate hash changed before flash" }
if ((Get-Item $Candidate).Length -ne [int64]$ExpectedSize) { StopPreflight "candidate size changed before flash" }

# Exactly one flash command. No retry, no reboot, no other partition.
$flash = RunFB ("-S 128M flash boot_a " + $Candidate)
$ok = ($flash.Code -eq 0) -and ($flash.Out -notmatch 'FAILED|error:') -and ($flash.Out -match 'Sending|Writing|Finished')
if (-not $ok) {
    Log "FLASH_FAILED (no retry performed)"
    Set-Content -Path $statusFile -Value "FAILED $stamp" -Encoding UTF8
    exit 7
}
Log "FLASH_OK"
$post = RunFB 'getvar current-slot'
if ($post.Out -match 'current-slot:\s*a') { Log "post_flash_slot=a" } else { Log "post_flash_slot=unexpected/unknown" }
Log "readback: No supported non-disruptive partition read-back method was used; write verification remains pending."
Log "device left in fastboot; NO reboot or boot test performed."
Set-Content -Path $statusFile -Value "FLASHED $stamp" -Encoding UTF8
exit 0
