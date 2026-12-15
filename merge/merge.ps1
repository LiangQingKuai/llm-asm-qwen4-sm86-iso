<#
.SYNOPSIS
    llm.asm SM86 prebuild - merge a Qwen4-35B-A3B GGUF pair into a bootable ISO.

.DESCRIPTION
    Appends the model to dist\base.iso exactly like upstream
    00-engine/baremetal/qwen35/pack_iso.sh does:

        [0 .. 104 MiB)        base.iso  (El Torito UEFI, ESP with BOOTX64.EFI + GSP.DAT)
        [104 MiB .. +4096)    ASMLGGUF superblock: <8sQQQQ = magic, gguf_sz, gguf_off, ple_sz, ple_off
        [gguf_off ..)         shard 1 (weights + in-file MTP blocks)
        [ple_off ..)          shard 2 (per-layer embedding / PLE table), 4096-aligned
        tail                  zero pad to a 65536-byte boundary

    Needs no Python: Windows PowerShell 5.1 or 7 is enough.

.PARAMETER Base
    dist\base.iso from this project (105234432 bytes).

.PARAMETER Shard1
    ...-UD-IQ4_XS-00001-of-00002.gguf (or the primary shard of another quant).

.PARAMETER Shard2
    ...-UD-IQ4_XS-00002-of-00002.gguf - the PLE shard.

.PARAMETER Out
    Output ISO path. Default: llm-asm-x64-sm86.iso in the current directory.

.EXAMPLE
    .\merge.ps1 -Base ..\dist\base.iso `
                -Shard1 D:\models\Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf `
                -Shard2 D:\models\Qwen4-35B-A3B-UD-IQ4_XS-00002-of-00002.gguf `
                -Out E:\llm-asm-x64-sm86.iso
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Base,
    [Parameter(Mandatory = $true)][string]$Shard1,
    [Parameter(Mandatory = $true)][string]$Shard2,
    [string]$Out = "llm-asm-x64-sm86.iso"
)

$ErrorActionPreference = 'Stop'

$SUPER_OFF = 104 * 1024 * 1024
$SB_SIZE = 4096
$MAGIC = 'ASMLGGUF'
$CHUNK = 16MB

function Fail($msg) { Write-Host "[FAIL] $msg" -ForegroundColor Red; exit 1 }
function Human([double]$n) {
    foreach ($u in 'B', 'KB', 'MB', 'GB', 'TB') {
        if ($n -lt 1024 -or $u -eq 'TB') { if ($u -eq 'B') { return "$([int]$n)$u" } else { return ('{0:N2}{1}' -f $n, $u) } }
        $n = $n / 1024
    }
}

foreach ($f in @($Base, $Shard1, $Shard2)) {
    if (-not (Test-Path -LiteralPath $f -PathType Leaf)) { Fail "file not found: $f" }
}

$baseInfo = Get-Item -LiteralPath $Base
$s1 = Get-Item -LiteralPath $Shard1
$s2 = Get-Item -LiteralPath $Shard2

# ---- GGUF sanity ----
function Test-Gguf($path, $label) {
    $fs = [System.IO.File]::OpenRead($path)
    try {
        $h = New-Object byte[] 24
        $n = $fs.Read($h, 0, 24)
        if ($n -lt 24 -or [System.Text.Encoding]::ASCII.GetString($h, 0, 4) -ne 'GGUF') {
            Fail "$label is not a GGUF file: $path"
        }
        $ver = [BitConverter]::ToUInt32($h, 4)
        $nt = [BitConverter]::ToUInt64($h, 8)
        Write-Host ("  {0,-11} {1,14:N0} bytes  GGUF v{2}  tensors={3}" -f $label, $fs.Length, $ver, $nt)
    } finally { $fs.Dispose() }
}
Write-Host "=== llm.asm SM86 prebuild - merge ===" -ForegroundColor Cyan
Test-Gguf $Shard1 'shard 1'
Test-Gguf $Shard2 'shard 2'
if ($baseInfo.Length -gt $SUPER_OFF) { Fail "base.iso is $($baseInfo.Length) bytes, larger than the 104 MiB superblock offset" }
Write-Host ("  {0,-11} {1,14:N0} bytes  (limit {2:N0})" -f 'base.iso', $baseInfo.Length, $SUPER_OFF)

# ---- layout ----
$ggufSz = [int64]$s1.Length
$pleSz  = [int64]$s2.Length
$ggufOff = $SUPER_OFF + $SB_SIZE
$pleOff  = [int64]([math]::Ceiling(($ggufOff + $ggufSz) / 4096.0) * 4096)
$finalSz = [int64]([math]::Ceiling(($pleOff + $pleSz) / 65536.0) * 65536)

Write-Host ''
Write-Host '  layout:'
Write-Host ("    superblock @ {0,14:N0} (0x{0:X8})" -f $SUPER_OFF)
Write-Host ("    shard 1    @ {0,14:N0}  size {1,14:N0}" -f $ggufOff, $ggufSz)
Write-Host ("    shard 2    @ {0,14:N0}  size {1,14:N0}  (pad {2})" -f $pleOff, $pleSz, ($pleOff - $ggufOff - $ggufSz))
Write-Host ("    final ISO    {0,14:N0} bytes  ({1})" -f $finalSz, (Human $finalSz))

$outFull = [System.IO.Path]::GetFullPath($Out)
$outDir = [System.IO.Path]::GetDirectoryName($outFull)
if (-not (Test-Path -LiteralPath $outDir)) { Fail "output directory does not exist: $outDir" }
$vol = New-Object System.IO.DriveInfo ([System.IO.Path]::GetPathRoot($outFull))
if ($vol.AvailableFreeSpace -lt ($finalSz + 512MB)) {
    Fail ("not enough free space on {0}: need {1}, have {2}" -f $vol.Name, (Human $finalSz), (Human $vol.AvailableFreeSpace))
}
if ($vol.DriveFormat -eq 'FAT32') { Fail "FAT32 cannot hold a file > 4 GiB - use NTFS or exFAT" }
Write-Host ("  target volume {0} {1}, free {2}" -f $vol.Name, $vol.DriveFormat, (Human $vol.AvailableFreeSpace))

# ---- write ----
$tmp = "$outFull.part"
if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }

$sb = New-Object byte[] $SB_SIZE
[System.Text.Encoding]::ASCII.GetBytes($MAGIC).CopyTo($sb, 0)
[BitConverter]::GetBytes([uint64]$ggufSz).CopyTo($sb, 8)
[BitConverter]::GetBytes([uint64]$ggufOff).CopyTo($sb, 16)
[BitConverter]::GetBytes([uint64]$pleSz).CopyTo($sb, 24)
[BitConverter]::GetBytes([uint64]$pleOff).CopyTo($sb, 32)
if (-not [BitConverter]::IsLittleEndian) { Fail 'big-endian host is not supported by this script' }

function Copy-Range($dst, $srcPath, [int64]$len, [string]$label, [int64]$doneBefore) {
    $src = [System.IO.File]::OpenRead($srcPath)
    $buf = New-Object byte[] $CHUNK
    $written = [int64]0
    $next = [int64]0
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try {
        while ($written -lt $len) {
            $want = [int]([math]::Min([int64]$CHUNK, $len - $written))
            $n = $src.Read($buf, 0, $want)
            if ($n -le 0) { break }
            $dst.Write($buf, 0, $n)
            $written += $n
            if ($written -ge $next) {
                $pct = 100.0 * ($doneBefore + $written) / ($ggufSz + $pleSz)
                $spd = ($written / 1MB) / [math]::Max($sw.Elapsed.TotalSeconds, 0.001)
                Write-Progress -Activity "merging $label" -Status ("{0} / {1}   {2:N0} MB/s   total {3:N1}%" -f (Human $written), (Human $len), $spd, $pct) -PercentComplete ([int][math]::Min(100, $pct))
                $next = $written + 512MB
            }
        }
    } finally { $src.Dispose() }
    if ($written -ne $len) { Fail "$label short read: $written of $len" }
}

$fs = New-Object System.IO.FileStream($tmp, [System.IO.FileMode]::Create, [System.IO.FileAccess]::Write, [System.IO.FileShare]::None, 1048576)
try {
    Write-Host ''
    Write-Host "  [1/4] base + zero pad to 104 MiB"
    Copy-Range $fs $Base ([int64]$baseInfo.Length) 'base.iso' 0
    $padLen = $SUPER_OFF - [int64]$baseInfo.Length
    if ($padLen -gt 0) { $fs.Write((New-Object byte[] $padLen), 0, $padLen) }
    Write-Host "  [2/4] ASMLGGUF superblock"
    $fs.Write($sb, 0, $SB_SIZE)
    Write-Host "  [3/4] shard 1"
    Copy-Range $fs $Shard1 $ggufSz 'shard 1' 0
    Write-Host "  [4/4] shard 2 + tail pad"
    $padLen = [int64]$pleOff - $fs.Position
    if ($padLen -gt 0) { $fs.Write((New-Object byte[] ([int]$padLen)), 0, [int]$padLen) }
    Copy-Range $fs $Shard2 $pleSz 'shard 2' $ggufSz
    $padLen = [int64]($finalSz - $fs.Position)
    if ($padLen -gt 0) { $fs.Write((New-Object byte[] ([int]$padLen)), 0, [int]$padLen) }
    $fs.Flush($true)
} finally { $fs.Dispose() }
Write-Progress -Activity 'merging' -Completed

$got = (Get-Item -LiteralPath $tmp).Length
if ($got -ne $finalSz) { Fail "output size $got, expected $finalSz" }
if (Test-Path -LiteralPath $outFull) { Remove-Item -LiteralPath $outFull -Force }
Move-Item -LiteralPath $tmp -Destination $outFull -Force

# ---- verify ----
$fs = [System.IO.File]::OpenRead($outFull)
try {
    $fs.Position = $SUPER_OFF
    $hdr = New-Object byte[] 64
    $fs.Read($hdr, 0, 64) | Out-Null
    $m = [System.Text.Encoding]::ASCII.GetString($hdr, 0, 8)
    $gs = [BitConverter]::ToUInt64($hdr, 8); $go = [BitConverter]::ToUInt64($hdr, 16)
    $ps = [BitConverter]::ToUInt64($hdr, 24); $po = [BitConverter]::ToUInt64($hdr, 32)
    Write-Host ''
    Write-Host '  verify:'
    Write-Host ("    magic={0} shard1={1}@{2} shard2={3}@{4}" -f $m, $gs, $go, $ps, $po)
    if ($m -ne 'ASMLGGUF' -or $gs -ne $ggufSz -or $go -ne $ggufOff -or $ps -ne $pleSz -or $po -ne $pleOff) { Fail 'superblock readback mismatch' }
    foreach ($off in @($ggufOff, $pleOff)) {
        $fs.Position = $off
        $mm = New-Object byte[] 4
        $fs.Read($mm, 0, 4) | Out-Null
        if ([System.Text.Encoding]::ASCII.GetString($mm) -ne 'GGUF') { Fail "no GGUF magic at $off" }
        Write-Host ("    offset {0,14:N0}: GGUF ok" -f $off)
    }
} finally { $fs.Dispose() }

Write-Host ''
Write-Host ("[OK] {0}  {1:N0} bytes ({2})" -f $outFull, (Get-Item -LiteralPath $outFull).Length, (Human (Get-Item -LiteralPath $outFull).Length)) -ForegroundColor Green
Write-Host "     write it with Rufus (DD mode) or: dd if=<iso> of=\\.\PhysicalDriveN bs=4M"
