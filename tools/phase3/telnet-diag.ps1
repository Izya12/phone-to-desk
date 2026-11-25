# Minimal telnet-style client for the pmOS initramfs debug shell (172.16.42.1:23).
# Sends a batch of read-only diagnostic commands and captures the raw response.
param(
    [string]$HostIP = "172.16.42.1",
    [int]$Port = 23,
    [string]$OutFile = ""
)
$ErrorActionPreference = "Stop"

function Read-UntilIdle {
    param([System.IO.Stream]$Stream, [int]$IdleMs = 1200, [int]$MaxMs = 8000, [int]$MaxBytes = 4000000)
    $buf = New-Object byte[] 65536
    $sb = New-Object System.Text.StringBuilder
    $start = Get-Date
    $last = Get-Date
    while (((Get-Date) - $start).TotalMilliseconds -lt $MaxMs) {
        try {
            $n = $Stream.Read($buf, 0, $buf.Length)
            if ($n -gt 0) {
                [void]$sb.Append([System.Text.Encoding]::UTF8.GetString($buf, 0, $n))
                $last = Get-Date
                if ($sb.Length -gt $MaxBytes) { break }
                continue
            }
        } catch [System.IO.IOException] {
            # timeout from ReadTimeout
        }
        if (((Get-Date) - $last).TotalMilliseconds -ge $IdleMs) { break }
        Start-Sleep -Milliseconds 100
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
[void]$out.AppendLine("### connected to ${HostIP}:${Port} at $(Get-Date -Format o)")
[void]$out.Append((Read-UntilIdle -Stream $stream -IdleMs 1500 -MaxMs 5000))

# Telnet negotiation: refuse/suppress options politely, then proceed.
$iac = [byte[]](255, 251, 1, 255, 251, 3, 255, 252, 1, 255, 252, 3)  # WILL ECHO/SGA, WONT ECHO/SGA
$stream.Write($iac, 0, $iac.Length)
$stream.Flush()

$cmds = @(
    "export TERM=dumb; export PS1=''; unset PROMPT_COMMAND",
    "echo MARK1; id; uname -a; cat /proc/uptime",
    "echo MARK2; ls -l /dev | grep -E 'sd|loop|disk' | head -20; cat /proc/partitions",
    "echo MARK3; ls /sys/bus/platform/devices/ | grep -iE 'ufs|ice|phy' ",
    "echo MARK4; dmesg | grep -iE 'ufshcd|ufs_|qcom-ice| phy |scsi|sd 0' | head -80",
    "echo MARK5; cat /proc/device-tree/soc@0/*ufshc*/status 2>/dev/null | tr '\\0' ' '; echo; cat /proc/device-tree/soc@0/*ufshc*/compatible 2>/dev/null | tr '\\0' ' '; echo",
    "echo MARK6; ls /proc/device-tree/soc@0/ 2>/dev/null | head -40",
    "echo MARK7; ls /sys/class/scsi_host/ 2>/dev/null; for h in /sys/class/scsi_host/*/proc_name; do cat \$h 2>/dev/null; echo; done; cat /sys/class/scsi_host/*/state 2>/dev/null",
    "echo MARK8; ls /sys/bus/platform/drivers/ | grep -iE 'ufs|ice'",
    "echo MARK9; cat /proc/cmdline",
    "echo MARK10; cat /proc/config.gz 2>/dev/null | gunzip 2>/dev/null | grep -E 'CONFIG_SCSI_UFS|CONFIG_PHY_QCOM_UFS|CONFIG_QCOM_ICE|CONFIG_ICE' ",
    "echo MARK11; ls -l /dev/ttyGS* /dev/ttyACM* 2>/dev/null; cat /sys/class/tty/ttyGS0/device/uevent 2>/dev/null",
    "echo MARK12; cat /proc/mounts | head -20; df -h 2>/dev/null | head -10",
    "echo MARK_END"
)

foreach ($c in $cmds) {
    Send-Line -Stream $stream -Line $c
    Start-Sleep -Milliseconds 700
    [void]$out.Append((Read-UntilIdle -Stream $stream -IdleMs 900 -MaxMs 12000))
}

[void]$out.AppendLine("### end at $(Get-Date -Format o)")
$text = $out.ToString()
# strip telnet IAC sequences for readability
$text = [regex]::Replace($text, "\xFF[\xFB-\xFE][\x00-\xFF]", "")
$text = [regex]::Replace($text, "\xFF[\xF0-\xFF]", "")

if ($OutFile) {
    $text | Set-Content -Path $OutFile -Encoding UTF8
    Write-Output "saved to $OutFile ($($text.Length) chars)"
} else {
    Write-Output $text
}
$client.Close()
