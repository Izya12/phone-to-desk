param(
    [string]$ExpectedSerial = "37d5a1f7",
    [string]$Candidate = "C:\AI\phone-to-desk\artifacts\internal-display\panel\boot-panel.img",
    [string]$ExpectedSha = "2139e5064bafe5e4fa9b6a7c8bff9ca0ee5cdeb412263454c0bdd4da4e254ebc",
    [string]$Fastboot = "C:\Users\Izya1\AppData\Local\Android\Sdk\platform-tools\fastboot.exe",
    [int]$WaitMinutes = 20
)
# Authorized Gate 1 executor: waits for the expected device in fastboot, verifies
# identity/slot/hash, flashes boot_a ONLY, logs everything, and NEVER reboots.
# boot_b is never addressed.

$ErrorActionPreference = 'Continue'
$root = 'C:\AI\phone-to-desk'
$testDir = Join-Path $root 'artifacts\internal-display\panel\test'
New-Item -ItemType Directory -Force -Path $testDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$log = Join-Path $testDir "flash-$stamp.log"
$statusFile = Join-Path $testDir "flash-$stamp.status"

function Log([string]$msg) {
    $line = "[{0}] {1}" -f (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'), $msg
    $line | Tee-Object -FilePath $log -Append
}
function RunFB([string]$argsLine) {
    Log "RUN fastboot $argsLine"
    $out = & $Fastboot $argsLine.Split(' ') 2>&1
    $code = $LASTEXITCODE
    $out | ForEach-Object { Log "OUT $_" }
    Log "RC $code"
    return @{ Out = ($out -join "`n"); Code = $code }
}

Set-Content -Path $statusFile -Value "STARTED $stamp" -Encoding UTF8
Log "=== Gate 1 authorized boot_a flash ==="
Log "host=$env:COMPUTERNAME user=$env:USERNAME"
Log "fastboot=$Fastboot"
if (-not (Test-Path $Fastboot)) { Log "FATAL fastboot missing"; Set-Content $statusFile "FAILED fastboot missing"; exit 2 }
Log "candidate=$Candidate"
$sha = (Get-FileHash $Candidate -Algorithm SHA256).Hash.ToLower()
Log "candidate_sha256=$sha"
if ($sha -ne $ExpectedSha.ToLower()) { Log "FATAL candidate hash mismatch"; Set-Content $statusFile "FAILED candidate hash"; exit 2 }
$rollback = Join-Path $root 'artifacts\displayport\20261121-1640\candidate-stage-a\ufs-production-stageA.img'
Log "rollback=$rollback sha256=$((Get-FileHash $rollback -Algorithm SHA256).Hash.ToLower())"
Log "NOTE: slot B is never touched; no reboot is issued by this script."

# Wait for exactly the expected serial in fastboot.
$deadline = (Get-Date).AddMinutes($WaitMinutes)
$found = $false
while ((Get-Date) -lt $deadline) {
    $devOut = & $Fastboot devices 2>&1
    $lines = @($devOut | Where-Object { $_ -match '^\S+\s+fastboot$' })
    if ($lines.Count -eq 1 -and $lines[0] -match ("^" + [regex]::Escape($ExpectedSerial) + "\s+fastboot$")) {
        Log "DEVICE_FOUND $($lines[0])"
        $found = $true
        break
    }
    if ($lines.Count -gt 0) { Log "WAIT other/ambiguous devices: $($lines -join ' | ')" }
    Start-Sleep -Seconds 2
}
if (-not $found) { Log "TIMEOUT waiting for $ExpectedSerial in fastboot"; Set-Content $statusFile "FAILED timeout"; exit 3 }

# Read-only identity/slot checks.
$slot = RunFB 'getvar current-slot'
if ($slot.Out -notmatch 'current-slot:\s*a') { Log "FATAL current-slot is not a"; Set-Content $statusFile "FAILED slot"; exit 4 }
$psize = RunFB 'getvar partition-size:boot_a'
$soc = RunFB 'getvar battery-soc'
Log "last_known_battery_before_fastboot=78% Charging"

# Flash only boot_a.
$flash = RunFB ("flash boot_a `"" + $Candidate + "`"")
$ok = ($flash.Code -eq 0) -and ($flash.Out -notmatch 'FAILED|error:|Invalid') -and ($flash.Out -match 'Finished|OKAY|Writing')
if (-not $ok) { Log "FLASH_FAILED"; Set-Content $statusFile "FAILED flash"; exit 5 }
Log "FLASH_COMMAND_OK"
$check = RunFB 'getvar current-slot'
if ($check.Out -notmatch 'current-slot:\s*a') { Log "WARN post-flash slot read unexpected"; }
Log "FLASH_COMPLETE; device left in fastboot; NO reboot issued."
Set-Content $statusFile "OK $stamp"
exit 0
