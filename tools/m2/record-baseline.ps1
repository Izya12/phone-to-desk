#requires -Version 5.1
<#
Record / re-verify the protected M2 / DP-2p / rollback baseline before GATE A.

Hashes every image and archive that the deployment depends on, compares to the
expected SHA-256 values, and writes a timestamped manifest with size+mtime so
any later accidental modification is detectable.

Read-only with respect to the build and rollback artifacts.

Usage:
  powershell -ExecutionPolicy Bypass -File tools\m2\record-baseline.ps1
#>
param(
    [string]$OutFile = "artifacts\m2-preflight\baseline-manifest-20261122.txt"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
Set-Location $root

$expected = [ordered]@{
    "build/matched/boot-dp2p-btf.img"                                                   = "45055780f4757f4d70e6d3a4e785891199a7e243b49c468c561b4f9968035df2"
    "build/m2-dp2p/boot-m2-dp2p.img"                                                    = "f92c067ea1e65f2371546746480295c919b433e42939d8bb024091bac5a04b95"
    "build/m2-dp2p/Image-m2-dp2p.gz"                                                    = "1ab5a8e1c006d43ec6a26b2aca097f4aef6df9f0798e3c7bab7339616b57abdb"
    "artifacts/displayport/20261122-dp/dp2p-panel.dtb"                                  = "8d1944903f290fed347a5703a021d10db463b0916dc0f51ec1b872001e3f7749"
    "build/m2-dp2p/modules-7.0.0-sm8150-panel.tar.zst"                                  = "d5957374272967963320796877d862d52426a42ddde2c53036eef12c1f7fde7b"
    "build/m2-dp2p/modules-7.0.0-sm8150-panel.tar"                                      = "068bce883b3cd1939e5263af36c66c18b9ce1fbe9c322d1dd4fa46e1c04f9385"
    "build/matched/modules-7.0.0-sm8150-panel.tar.gz"                                   = "fe6c571a1ea64de650ca92d848d0689bd2db916c123c38cccb091f45d48f3ede"
    "artifacts/internal-display/panel/boot-panel-btf.img"                               = "1fa6dabb8c305a50ad696f00a4f873ecb2d06a3b7e44055bf9abfc8a3fc17263"
    "artifacts/displayport/20261121-1640/candidate-stage-a/ufs-production-stageA.img"    = "3b55051be2a7a48835e400f52ea6ec57f25a387a1b77cf98d7b6d5eac57195a0"
    "artifacts/device/2026-11-20-slot-b/boot_b.img"                                     = "09f1d4fec6f877059a54046e15235589ba013604069d38da4ff0baed4d2c612d"
    "artifacts/device/2026-11-20-slot-b/dtbo_b.img"                                     = "9ddc90cf56196654c175ca3476b74229a189f0da740620456e9888635b4f8e75"
    "artifacts/device/2026-11-20-slot-b/vbmeta_b.img"                                   = "b2b061535dac070dbc9a2796e1e0d2bee71f96fc565702e4ec21dd987adb8bbe"
    "build/m2-dp2p/config-m2-dp2p.aarch64"                                              = "498c7381d73fa90510f014625f5ba9fbc5afad4d7b8bfb73ab7d92f704a41fe3"
    "build/stageA.dtb"                                                                  = "e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479"
}

$lines = New-Object System.Collections.Generic.List[string]
$lines.Add("=== M2 / DP-2p protected baseline manifest ===")
$lines.Add("recorded_local=$(Get-Date -Format 'yyyy-MM-ddTHH:mm:sszzz')")
$lines.Add("recorded_utc=$((Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ'))")
$lines.Add("")
$fail = 0
foreach ($rel in $expected.Keys) {
    if (-not (Test-Path $rel)) {
        $lines.Add("MISSING  $rel")
        $fail++
        continue
    }
    $f = Get-Item $rel
    $h = (Get-FileHash -Algorithm SHA256 -Path $rel).Hash.ToLower()
    $ok = $h -eq $expected[$rel]
    if (-not $ok) { $fail++ }
    $status = if ($ok) { "PASS" } else { "FAIL" }
    $lines.Add(("[{0}] {1}" -f $status, $rel))
    $lines.Add(("       sha256={0}" -f $h))
    $lines.Add(("       size={0}  mtime={1}" -f $f.Length, $f.LastWriteTime.ToString("yyyy-MM-ddTHH:mm:ss")))
}
$lines.Add("")
$lines.Add("result=" + $(if ($fail -eq 0) { "ALL HASHES MATCH ($($expected.Count)/$($expected.Count))" } else { "MISMATCHES=$fail" }))
$lines.Add("")
$lines.Add("Device-side references captured read-only on 2026-11-22 09:20Z")
$lines.Add("  /etc/deviceinfo                    38f45d3c30ee89e3ef72acf8890533a4ef6d762577658af202d0470cae914ec1")
$lines.Add("  /boot/sm8150-oneplus-guacamoleb.dtb e23b31e0b88c033ae4d9f64914425c78e09f79a1da64fb34c160ec9e30ab2479")
$lines.Add("  boot_a partition (sysfs sde11)     196608 sectors = 100663296 bytes")
$lines.Add("  /lib/modules/7.0.0-sm8150-panel    825 modules, byte-identical to M2 archive (see device-preflight3)")
$lines.Add("  /lib/modules/7.0.0-sm8150          826 modules (Stage A fallback, untouched)")

$outDir = Split-Path -Parent $OutFile
if ($outDir -and -not (Test-Path $outDir)) { New-Item -ItemType Directory -Force -Path $outDir | Out-Null }
$lines | Set-Content -Path $OutFile -Encoding UTF8
$lines | ForEach-Object { Write-Output $_ }
if ($fail -ne 0) { exit 1 }
