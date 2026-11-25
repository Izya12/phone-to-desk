# Phase 2 observation loop (read-only, independent process, anchored).
#
# Records fastboot, ADB, USB-bus inventory and screen-photo prompts on one
# timeline. Never boots, flashes, erases or reboots anything.
#
# Two features needed for the Variant B test:
#   1. ANCHOR: the launcher writes <OutDir>/boot-anchor.json at the moment it
#      reads the fastboot "Booting OKAY" line; every t+X here is relative to that
#      actual response, not to operator timing.
#   2. SESSION IDENTITY: the pre-boot Android session may already carry
#      ro.boot.diagtest=1 (it is the Control A session). To avoid mistaking it for
#      a Variant B result, the observer records the pre-anchor session's kernel
#      boot time (btime), and every post-anchor capture separately; the verdict
#      requires a *new* btime before the token can be attributed to the new image.
#
# Usage:
#   powershell -File tools/phase2/observe.ps1 -OutDir artifacts/phase2/variant-b-run
#   powershell -File tools/phase2/observe.ps1 -OutDir <dir> -AnchorFile <json> -DurationSec 210

param(
    [int]$DurationSec = 210,
    [int]$IntervalSec = 1,
    [string]$Serial = "37d5a1f7",
    [string]$OutDir = "artifacts/phase2/variant-b-run",
    [string]$AnchorFile = "",
    [switch]$SelfTest
)

$ErrorActionPreference = "Continue"

# --- explicit tool paths (never inherited from the caller) ------------------
$pt = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools"
$adb = Join-Path $pt "adb.exe"
$fb = Join-Path $pt "fastboot.exe"
if (-not (Test-Path $adb)) { throw "adb not found at $adb" }
if (-not (Test-Path $fb)) { throw "fastboot not found at $fb" }

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$timeline = Join-Path $OutDir "timeline.txt"
$pnpLog = Join-Path $OutDir "pnp-snapshots.txt"
$summaryPath = Join-Path $OutDir "summary.txt"
$identityPath = Join-Path $OutDir "session-identity.json"
$photoDir = Join-Path $OutDir "photos"
New-Item -ItemType Directory -Force -Path $photoDir | Out-Null
if ([string]::IsNullOrEmpty($AnchorFile)) { $AnchorFile = Join-Path $OutDir "boot-anchor.json" }

$photoTimes = @(0, 5, 15, 30, 60, 120)
$photoPrompted = @{}
$scriptStart = Get-Date
$sw = [System.Diagnostics.Stopwatch]::StartNew()

$prevUsb = @{}
$sawFastboot = $false
$firstFastbootGone = $null
$fastbootReappeared = $null
$lastAdbState = $null
$preSession = $null
$postSession = $null
$preSessionFile = Join-Path $OutDir "session-pre.txt"
$postSessionFile = Join-Path $OutDir "session-post.txt"
$usbTransitions = New-Object System.Collections.ArrayList
$anchor = $null
$anchorAt = $null
$anchorSource = $null

function Log([string]$line) {
    $stamp = (Get-Date).ToString("yyyy-MM-ddTHH:mm:ss.fffzzz")
    "$stamp $line" | Out-File -FilePath $timeline -Append -Encoding utf8
}

function Note([string]$msg) {
    Write-Host $msg
    Log "NOTE $msg"
}

function Read-Anchor {
    if (-not (Test-Path $AnchorFile)) { return $null }
    try {
        $a = Get-Content -Raw -Path $AnchorFile | ConvertFrom-Json
        if ($a -and $a.bootingOkAt) { return $a }
    } catch { }
    return $null
}

function Get-UsbSnapshot {
    # All USB-bus devices (no VID filter), so ADB/fastboot/RNDIS interfaces and
    # any other USB device on the host appear in the diff.
    $map = @{}
    try {
        foreach ($d in (Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue)) {
            $id = $d.InstanceId
            if (-not $id) { continue }
            $isUsb = ($id -match '^(USB|USB4|USBSTOR)\\') -or
                     ($d.Class -eq 'AndroidUsbDeviceClass') -or
                     ($d.Class -eq 'USB')
            if (-not $isUsb) { continue }
            $map[$id] = ("{0}|{1}" -f $d.Class, $d.FriendlyName)
        }
    } catch { Log "USB_ENUM_ERROR $($_.Exception.Message)" }
    return $map
}

function Capture-Session([string]$tag) {
    $keys = @("ro.boot.diagtest", "sys.boot_completed", "ro.build.version.incremental",
              "ro.build.version.release", "ro.boot.slot_suffix", "ro.boot.bootreason",
              "ro.boot.dtb_idx", "ro.boot.dtbo_idx", "ro.boot.hardware")
    $props = @{}
    $lines = @()
    foreach ($k in $keys) {
        $v = ((& $adb -s $Serial shell "getprop $k" 2>&1) -join "").Trim()
        $props[$k] = $v
        $lines += ("{0}={1}" -f $k, $v)
    }
    $uptime = ((& $adb -s $Serial shell "cat /proc/uptime" 2>&1) -join "").Trim()
    $btLine = ((& $adb -s $Serial shell "grep btime /proc/stat" 2>&1) -join "").Trim()
    $btEpoch = $null
    $btIso = ""
    if ($btLine -match "btime\s+(\d+)") {
        $btEpoch = [int64]$Matches[1]
        $btIso = ([datetimeoffset]::FromUnixTimeSeconds($btEpoch)).ToOffset(
            [timespan]::FromHours(5)).ToString("yyyy-MM-ddTHH:mm:sszzz")
    }
    $lines += ("uptime=" + $uptime)
    $lines += ("btime_epoch=" + $(if ($null -ne $btEpoch) { $btEpoch } else { "" }))
    $lines += ("btime_local=" + $btIso)

    $anchored = [bool]$anchorAt
    $file = if ($anchored) { $postSessionFile } else { $preSessionFile }
    $lines | Out-File -FilePath $file -Encoding utf8
    Log ("SESSION_CAPTURE " + $tag + " anchored=" + $anchored +
         " diagtest='" + $props["ro.boot.diagtest"] + "' boot_completed=" + $props["sys.boot_completed"] +
         " btime=" + $btIso)

    $snap = [pscustomobject]@{
        tag           = $tag
        at            = (Get-Date).ToString("o")
        anchored      = $anchored
        diagtest      = $props["ro.boot.diagtest"]
        boot_completed = $props["sys.boot_completed"]
        build         = $props["ro.build.version.incremental"]
        slot          = $props["ro.boot.slot_suffix"]
        dtb_idx       = $props["ro.boot.dtb_idx"]
        dtbo_idx      = $props["ro.boot.dtbo_idx"]
        bootreason    = $props["ro.boot.bootreason"]
        btime_epoch   = $btEpoch
        btime_local   = $btIso
        uptime        = $uptime
        props         = $props
    }
    if ($anchored) { $script:postSession = $snap } else { $script:preSession = $snap }

    if ($anchored -and $snap.diagtest -ne "" -and $null -ne $snap.diagtest) {
        Note ("POST-BOOT TOKEN PRESENT: ro.boot.diagtest=$($snap.diagtest) (must still be checked for a NEW btime)")
    }
}

function Classify-Session([object]$preB, [object]$postB, [object]$postToken, [object]$anchorAt) {
    # The single decision table used by the normal run and by -SelfTest.
    if ($null -eq $anchorAt) { return "INCONCLUSIVE_UNANCHORED" }
    if ($null -eq $postB) { return "NO_ANDROID_SESSION_AFTER_BOOT" }
    $changed = ($null -ne $preB) -and ($postB -ne $preB)
    $anchorEpoch = ([datetimeoffset]$anchorAt).ToUnixTimeSeconds()
    $fresh = ($postB -ge ($anchorEpoch - 10))
    if (($null -ne $preB) -and (-not $changed)) { return "NO_NEW_SESSION_CONTROL_A_STILL_RUNNING" }
    if (-not $fresh) { return "NEW_SESSION_BUT_BTIME_PREDATES_BOOT" }
    if ("$postToken" -eq "1") { return "SUPPLIED_IMAGE_EXECUTED" }
    return "FRESH_SESSION_WITHOUT_TOKEN"
}

if ($SelfTest) {
    $tAnchor = [datetimeoffset]::Parse("2026-11-20T18:00:00+05:00")
    $t = $tAnchor.ToUnixTimeSeconds()
    $cases = @(
        @{ name = "existing Control A session, token=1, no reboot";
           pre = $t; post = $t; token = "1"; anchor = $tAnchor;
           want = "NO_NEW_SESSION_CONTROL_A_STILL_RUNNING" },
        @{ name = "fresh session after boot, token=1 (Variant B executed)";
           pre = $t - 300; post = $t + 4; token = "1"; anchor = $tAnchor;
           want = "SUPPLIED_IMAGE_EXECUTED" },
        @{ name = "fresh session after boot, no token (fallback/stock slot)";
           pre = $t - 300; post = $t + 4; token = ""; anchor = $tAnchor;
           want = "FRESH_SESSION_WITHOUT_TOKEN" },
        @{ name = "fresh session, no pre-boot sample available, token=1";
           pre = $null; post = $t + 4; token = "1"; anchor = $tAnchor;
           want = "SUPPLIED_IMAGE_EXECUTED" },
        @{ name = "new session whose btime predates the boot command";
           pre = $t - 300; post = $t - 60; token = "1"; anchor = $tAnchor;
           want = "NEW_SESSION_BUT_BTIME_PREDATES_BOOT" },
        @{ name = "no Android session appeared";
           pre = $t - 300; post = $null; token = $null; anchor = $tAnchor;
           want = "NO_ANDROID_SESSION_AFTER_BOOT" },
        @{ name = "no anchor (boot command produced no Booting OKAY)";
           pre = $t - 300; post = $t + 4; token = "1"; anchor = $null;
           want = "INCONCLUSIVE_UNANCHORED" }
    )
    $failed = 0
    Write-Host "Session classification self-test"
    foreach ($c in $cases) {
        $got = Classify-Session $c.pre $c.post $c.token $c.anchor
        $ok = ($got -eq $c.want)
        if (-not $ok) { $failed++ }
        Write-Host ("  [{0}] {1} -> {2}{3}" -f $(if ($ok) { "PASS" } else { "FAIL" }), $c.name, $got,
            $(if ($ok) { "" } else { " (expected $($c.want))" }))
    }
    Write-Host ("SELF-TEST: " + $(if ($failed -eq 0) { "PASS" } else { "FAIL" }) +
                " (" + ($cases.Count - $failed) + "/" + $cases.Count + ")")
    exit $(if ($failed -eq 0) { 0 } else { 1 })
}

Write-Host "=============================================================="
Write-Host "Phase 2 observation loop (read-only, anchored, session-aware)"
Write-Host "  out dir    : $OutDir"
Write-Host "  duration   : $DurationSec s, interval $IntervalSec s"
Write-Host "  serial     : $Serial"
Write-Host "  anchor file: $AnchorFile"
Write-Host "  t+0 is the moment the launcher reads fastboot 'Booting OKAY'."
Write-Host "  The pre-boot session is recorded separately; its token/boot time"
Write-Host "  is NOT attributed to the new image."
Write-Host "=============================================================="
Log "OBSERVE_START duration=${DurationSec}s interval=${IntervalSec}s serial=$Serial anchor=$AnchorFile"
Log ("SCRIPT_START_ABS " + $scriptStart.ToString("o"))

while ($sw.Elapsed.TotalSeconds -lt $DurationSec) {
    if ($null -eq $anchor) {
        $a = Read-Anchor
        if ($a) {
            $anchor = $a
            $anchorAt = [datetimeoffset]::Parse($anchor.bootingOkAt).LocalDateTime
            $anchorSource = $anchor.anchorSource
            $skew = [math]::Round(($anchorAt - $scriptStart).TotalSeconds, 2)
            Note ("ANCHOR_LOADED bootingOkAt=$($anchor.bootingOkAt) source=$anchorSource script_start_to_anchor=${skew}s")
        }
    }

    if ($anchorAt) {
        $t = [math]::Round(((Get-Date) - $anchorAt).TotalSeconds, 1)
        $tag = "t+${t}s"
    } else {
        $t = [math]::Round($sw.Elapsed.TotalSeconds, 1)
        $tag = "pre+${t}s"
    }

    if ($anchorAt) {
        foreach ($p in $photoTimes) {
            if ($t -ge $p -and -not $photoPrompted.ContainsKey($p)) {
                $photoPrompted[$p] = $true
                Note ("PHOTO_REQUIRED t+${p}s - photograph the phone screen now; save as photos/t+${p}.jpg")
            }
        }
    }

    # --- fastboot --------------------------------------------------------
    $fbText = ((& $fb devices 2>&1) -join "`n").Trim()
    $fbState = "absent"
    if ($fbText -match "\?\?\?\?\?\?\?\?\?\?\?\?\s+fastboot") { $fbState = "garbled" }
    elseif ($fbText -match "\S+\s+fastboot") { $fbState = "present" }
    if ($fbState -ne "absent") { $sawFastboot = $true }
    if ($fbState -eq "absent" -and $sawFastboot -and $null -eq $firstFastbootGone) {
        $firstFastbootGone = $t
        Note "FASTBOOT_GONE $tag"
    }
    if ($fbState -ne "absent" -and $null -ne $firstFastbootGone -and $null -eq $fastbootReappeared) {
        $fastbootReappeared = $t
        Note "FASTBOOT_REAPPEARED $tag"
    }

    # --- adb -------------------------------------------------------------
    $adbText = ((& $adb devices 2>&1) -join "`n").Trim()
    $adbDevice = $adbText -match ("{0}\s+device" -f [regex]::Escape($Serial))
    $adbUnauth = $adbText -match ("{0}\s+unauthorized" -f [regex]::Escape($Serial))
    $adbState = if ($adbDevice) { "device" } elseif ($adbUnauth) { "unauthorized" } else { "absent" }
    if ($adbState -eq "device") {
        # Capture on a transition into 'device', and also once after the anchor
        # even if ADB never dropped: the btime comparison then proves whether the
        # session is new. Without this, a still-running pre-boot session could be
        # silently ignored instead of being classified.
        $needCapture = ($lastAdbState -ne "device") -or
                       ($anchorAt -and $null -eq $postSession)
        if ($needCapture) {
            Note "ADB_ONLINE $tag"
            Capture-Session ("t{0}" -f ($t -replace "\.", "_"))
        }
    }
    $lastAdbState = $adbState

    # --- USB diff --------------------------------------------------------
    $usb = Get-UsbSnapshot
    $added = @($usb.Keys | Where-Object { -not $prevUsb.ContainsKey($_) })
    $removed = @($prevUsb.Keys | Where-Object { -not $usb.ContainsKey($_) })
    if ($added.Count -gt 0 -or $removed.Count -gt 0) {
        $fixt = (Get-Date).ToString("HH:mm:ss.fff")
        "---- $fixt $tag ----" | Out-File -FilePath $pnpLog -Append -Encoding utf8
        foreach ($x in $added)   { "  + $x  $($usb[$x])"     | Out-File -FilePath $pnpLog -Append -Encoding utf8 }
        foreach ($x in $removed) { "  - $x  $($prevUsb[$x])" | Out-File -FilePath $pnpLog -Append -Encoding utf8 }
        [void]$usbTransitions.Add([pscustomobject]@{ t = $t; anchored = [bool]$anchorAt
                                                     added = $added; removed = $removed })
        Log ("USB_CHANGE $tag added=" + (($added -join ",")) + " removed=" + (($removed -join ",")))
        foreach ($x in $added) { Write-Host ("  $tag USB + {0} {1}" -f $x, $usb[$x]) }
        foreach ($x in $removed) { Write-Host ("  $tag USB - {0} {1}" -f $x, $prevUsb[$x]) }
    }
    $prevUsb = $usb

    Log ("{0} fb={1} adb={2} usb_devices={3} rndis={4}" -f $tag, $fbState, $adbState, $usb.Count,
         (($usb.Values | Where-Object { $_ -match "RNDIS|Remote NDIS" }).Count))
    if ($anchorAt -and ([int]$t % 10 -eq 0)) {
        Write-Host ("  {0} fb={1} adb={2} usb={3}" -f $tag, $fbState, $adbState, $usb.Count)
    }

    Start-Sleep -Seconds $IntervalSec
}

# ---------------------------------------------------------------- verdict
$preB = if ($preSession) { $preSession.btime_epoch } else { $null }
$postB = if ($postSession) { $postSession.btime_epoch } else { $null }
$postToken = if ($postSession) { $postSession.diagtest } else { $null }
$sessionChanged = ($null -ne $preB -and $null -ne $postB -and $postB -ne $preB)
$anchorFresh = $false
if ($null -ne $postB -and $anchorAt) {
    $anchorEpoch = ([datetimeoffset]$anchorAt).ToUnixTimeSeconds()
    $anchorFresh = ($postB -ge ($anchorEpoch - 10))    # btime after the boot command (10 s tolerance)
}

if ($null -eq $anchor) { $verdict = "INCONCLUSIVE_UNANCHORED" }
elseif ($null -eq $postSession) { $verdict = "NO_ANDROID_SESSION_AFTER_BOOT" }
else {
    $verdict = Classify-Session $preB $postB $postToken $anchorAt
}

$identity = [ordered]@{
    anchor_present      = [bool]$anchor
    anchor_booting_ok_at = $(if ($anchor) { $anchor.bootingOkAt } else { $null })
    pre_session         = $preSession
    post_session        = $postSession
    session_changed     = $sessionChanged
    post_btime_after_anchor = $anchorFresh
    verdict             = $verdict
}
$identity | ConvertTo-Json -Depth 6 | ForEach-Object {
    [System.IO.File]::WriteAllText((Join-Path (Resolve-Path $OutDir).Path "session-identity.json"),
        $_, (New-Object System.Text.UTF8Encoding($false)))
}

$lines = @(
    "Phase 2 observation summary (session-aware)",
    "started_local   : $($scriptStart.ToString('yyyy-MM-ddTHH:mm:sszzz'))",
    "ended_local     : $((Get-Date).ToString('yyyy-MM-ddTHH:mm:sszzz'))",
    "duration_s      : $([math]::Round($sw.Elapsed.TotalSeconds,1))",
    "serial          : $Serial",
    "anchor_present  : $([bool]$anchor)",
    "anchor_source   : $anchorSource",
    "booting_ok_at   : $(if ($anchor) { $anchor.bootingOkAt } else { '' })",
    "pre_session_btime  : $(if ($preSession) { $preSession.btime_local } else { '' })",
    "pre_session_diagtest: $(if ($preSession) { $preSession.diagtest } else { '' })",
    "post_session_btime : $(if ($postSession) { $postSession.btime_local } else { '' })",
    "post_session_diagtest: $(if ($postSession) { $postSession.diagtest } else { '' })",
    "session_changed : $sessionChanged",
    "post_btime_after_anchor : $anchorFresh",
    "fastboot_seen   : $sawFastboot",
    "fastboot_gone_t : $firstFastbootGone",
    "fastboot_back_t : $fastbootReappeared",
    "usb_changes     : $($usbTransitions.Count)",
    "VERDICT         : $verdict",
    "",
    "Session files: session-pre.txt / session-post.txt; full identity: session-identity.json",
    "Rule: a token on a session whose btime did not change is NOT evidence - it is",
    "the pre-existing Control A session."
)
$lines | Out-File -FilePath $summaryPath -Encoding utf8
Log "OBSERVE_END verdict=$verdict"
Write-Host ""
Write-Host "=============================================================="
$lines | ForEach-Object { Write-Host $_ }
Write-Host "=============================================================="
