# Bounded, chunked read-only capture of the kernel trace buffer from the pmOS
# initramfs debug shell, for the GM1901 UFS G3 experiment (handoff section 10).
#
# For each line range it writes a one-command host file and invokes the existing
# telnet-run.ps1 runner into a separate output file, then hashes that file.
# It never clears, pauses, disables or otherwise modifies tracing, and it never
# writes to the phone.
#
# Usage:
#   .\capture-trace-chunks.ps1 -EvidenceDir <dir> -TotalLines 12345
#
# -TotalLines is the line count printed by the __TRACE_META__ marker in the main
# read-only capture. Chunks default to 4000 lines, which keeps each transfer well
# under the 3 MiB guidance even for long trace lines.

param(
    [Parameter(Mandatory = $true)][string]$EvidenceDir,
    [Parameter(Mandatory = $true)][int]$TotalLines,
    [string]$HostIP = '172.16.42.1',
    [int]$Port = 23,
    [int]$ChunkSize = 4000,
    [int]$PerCommandTimeoutMs = 20000,
    [int]$PerCommandPauseMs = 800,
    [int]$MaxChunks = 40
)

$ErrorActionPreference = 'Stop'

if ($TotalLines -le 0) { throw "TotalLines must be positive, got $TotalLines" }
if ($ChunkSize -le 0) { throw "ChunkSize must be positive" }

$runner = Join-Path $PSScriptRoot 'telnet-run.ps1'
if (-not (Test-Path -LiteralPath $runner -PathType Leaf)) { throw "runner missing: $runner" }
if (-not (Test-Path -LiteralPath $EvidenceDir -PathType Container)) { throw "evidence dir missing: $EvidenceDir" }

$cmdDir   = Join-Path $EvidenceDir 'trace-cmds'
$traceDir = Join-Path $EvidenceDir 'trace'
New-Item -ItemType Directory -Path $cmdDir   -Force | Out-Null
New-Item -ItemType Directory -Path $traceDir -Force | Out-Null

$index = Join-Path $EvidenceDir 'trace-chunks-index.txt'
"### chunked trace capture`n### host time start $(Get-Date -Format o)`n### total lines reported: $TotalLines / chunk size: $ChunkSize" |
    Set-Content -LiteralPath $index -Encoding utf8

$chunk = 0
for ($start = 1; $start -le $TotalLines; $start += $ChunkSize) {
    $chunk++
    if ($chunk -gt $MaxChunks) {
        "STOPPED: reached MaxChunks=$MaxChunks; remaining lines not captured" | Add-Content -LiteralPath $index -Encoding utf8
        Write-Warning "MaxChunks reached; some ranges were not captured"
        break
    }
    $end = [Math]::Min($start + $ChunkSize - 1, $TotalLines)

    $cmdFile = Join-Path $cmdDir ("trace-{0:D6}-{1:D6}.cmd.txt" -f $start, $end)
    $outFile = Join-Path $traceDir ("trace-{0:D6}-{1:D6}.txt" -f $start, $end)

    # One command per chunk file. Resolve the trace path read-only the same way
    # the safe command list does, and never modify the buffer.
    @(
        "trace=/sys/kernel/tracing/trace; [ -r `"`$trace`" ] || trace=/sys/kernel/debug/tracing/trace; sed -n '$start,${end}p' `"`$trace`""
    ) | Set-Content -LiteralPath $cmdFile -Encoding utf8

    $t0 = Get-Date
    & $runner -CmdFile $cmdFile -OutFile $outFile -HostIP $HostIP -Port $Port `
        -PerCommandTimeoutMs $PerCommandTimeoutMs -PerCommandPauseMs $PerCommandPauseMs
    $rc = $LASTEXITCODE
    $t1 = Get-Date

    if (Test-Path -LiteralPath $outFile) {
        $len = (Get-Item -LiteralPath $outFile).Length
        $hash = (Get-FileHash -Algorithm SHA256 -LiteralPath $outFile).Hash.ToLowerInvariant()
        $line = "chunk={0} range={1}-{2} runner_exit={3} bytes={4} seconds={5:N1} sha256={6}" -f `
            $chunk, $start, $end, $rc, $len, ($t1 - $t0).TotalSeconds, $hash
    } else {
        $line = "chunk={0} range={1}-{2} runner_exit={3} OUTPUT_MISSING" -f $chunk, $start, $end, $rc
    }
    $line | Add-Content -LiteralPath $index -Encoding utf8
    Write-Output $line

    # Bounded pause between transfers so the unauthenticated shell can settle.
    Start-Sleep -Milliseconds 500
}

"### end $(Get-Date -Format o)" | Add-Content -LiteralPath $index -Encoding utf8
Write-Output ""
Write-Output "index: $index"
Write-Output "chunks written: $chunk"
