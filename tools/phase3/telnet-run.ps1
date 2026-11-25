# Generic telnet command runner for the pmOS initramfs debug shell.
# Reads one shell command per line from a file, sends them sequentially with
# markers, and saves the combined raw output.
param(
    [Parameter(Mandatory = $true)][string]$CmdFile,
    [string]$OutFile = "",
    [string]$HostIP = "172.16.42.1",
    [int]$Port = 23,
    [int]$PerCommandTimeoutMs = 12000,
    [int]$PerCommandPauseMs = 800
)
$ErrorActionPreference = "Stop"

function Read-UntilIdle {
    param([System.IO.Stream]$Stream, [int]$IdleMs = 1000, [int]$MaxMs = 8000, [int]$MaxBytes = 4000000)
    $buf = New-Object byte[] 65536
    $sb = New-Object System.Text.StringBuilder
    $start = Get-Date; $last = Get-Date
    while (((Get-Date) - $start).TotalMilliseconds -lt $MaxMs) {
        try {
            $n = $Stream.Read($buf, 0, $buf.Length)
            if ($n -gt 0) {
                [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $n))
                $last = Get-Date
                if ($sb.Length -gt $MaxBytes) { break }
                continue
            }
        } catch [System.IO.IOException] { }
        if (((Get-Date) - $last).TotalMilliseconds -ge $IdleMs) { break }
        Start-Sleep -Milliseconds 80
    }
    return $sb.ToString()
}

function Send-Line {
    param([System.IO.Stream]$Stream, [string]$Line)
    $bytes = [System.Text.Encoding]::ASCII.GetBytes($Line + "`n")
    $Stream.Write($bytes, 0, $bytes.Length)
    $Stream.Flush()
}

$client = New-Object System.Net.Sockets.TcpClient
$client.Connect($HostIP, $Port)
$stream = $client.GetStream()
$stream.ReadTimeout = 400

$out = New-Object System.Text.StringBuilder
[void]$out.AppendLine("### connected ${HostIP}:${Port} $(Get-Date -Format o)")
[void]$out.Append((Read-UntilIdle -Stream $stream -IdleMs 1200 -MaxMs 5000))

$iac = [byte[]](255, 251, 1, 255, 251, 3, 255, 252, 1, 255, 252, 3)
$stream.Write($iac, 0, $iac.Length); $stream.Flush()

$commands = Get-Content -Path $CmdFile | Where-Object { $_ -notmatch '^\s*#' -and $_.Trim() -ne "" }
$i = 0
foreach ($c in $commands) {
    $i++
    $marker = "==CMD$i=="
    Send-Line -Stream $stream -Line "echo $marker; $c"
    Start-Sleep -Milliseconds $PerCommandPauseMs
    [void]$out.Append((Read-UntilIdle -Stream $stream -IdleMs 700 -MaxMs $PerCommandTimeoutMs))
}
Send-Line -Stream $stream -Line "echo ==ALL_DONE=="
Start-Sleep -Milliseconds 700
[void]$out.Append((Read-UntilIdle -Stream $stream -IdleMs 900 -MaxMs 8000))
[void]$out.AppendLine("### end $(Get-Date -Format o)")

$text = $out.ToString()
$text = [regex]::Replace($text, "\xFF[\xFB-\xFE][\x00-\xFF]", "")
$text = [regex]::Replace($text, "\xFF[\xF0-\xFF]", "")

if ($OutFile) {
    $text | Set-Content -Path $OutFile -Encoding UTF8
    Write-Output "saved to $OutFile ($($text.Length) chars)"
} else {
    Write-Output $text
}
$client.Close()
