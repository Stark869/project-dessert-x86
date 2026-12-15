# Copies Project Dessert x86's logs (dessert\logs and dessert.cfg) from the hidden DESSERTSYS partition on this laptop's NVMe to
# C:\Users\Public\dessert\nvmelogs. READ-ONLY: it reads the disk's raw sectors and parses FAT32 itself; Windows never mounts the
# partition and nothing is written to the NVMe. Run in an Administrator PowerShell:
#   powershell -ExecutionPolicy Bypass -File Read-Dessert-Logs.ps1   (copy it to C: first: elevated PowerShell cannot read \\wsl.localhost)
# From WSL on the laptop itself (the user accepts the UAC prompt; output in C:\Users\Public\dessert\read-logs.log):
#   powershell.exe -Command "Start-Process powershell.exe -Verb RunAs -Wait -WindowStyle Hidden -ArgumentList '-NoProfile','-ExecutionPolicy','Bypass','-Command','& C:\Users\Public\dessert\Read-Dessert-Logs.ps1 *> C:\Users\Public\dessert\read-logs.log'"
# (-Source FILE -Offset 0 reads a FAT32 image file instead, for testing.)
param([string]$Source = '', [long]$Offset = -1, [string]$Out = 'C:\Users\Public\dessert\nvmelogs')
$ErrorActionPreference = 'Stop'
function Fail($m) { Write-Host "STOPPED: $m" -ForegroundColor Red; exit 1 }

if ($Source -eq '') {
    $id = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    if (-not $id.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { Fail 'run this in an Administrator PowerShell' }
    if ((Get-Disk -Number 0).BusType -ne 'NVMe') { Fail 'disk 0 is not the NVMe' }
    $cands = @(Get-Partition -DiskNumber 0 | Where-Object { $_.Size -eq 12GB -and -not $_.IsBoot -and -not $_.IsSystem })
    $Source = '\\.\PhysicalDrive0'
}
$fs = [System.IO.File]::Open($Source, 'Open', 'Read', 'ReadWrite')
function ReadAt([long]$pos, [int]$len) {   # sector-aligned reads (raw disks refuse others)
    $a = $pos - ($pos % 512); $n = [int]([Math]::Ceiling(($pos + $len - $a) / 512.0) * 512)
    $b = New-Object byte[] $n; $null = $fs.Seek($a, 'Begin'); $got = 0
    while ($got -lt $n) { $r = $fs.Read($b, $got, $n - $got); if ($r -le 0) { break }; $got += $r }
    if ($pos -eq $a -and $n -eq $len) { return ,$b }
    $c = New-Object byte[] $len; [Array]::Copy($b, [int]($pos - $a), $c, 0, $len); return ,$c
}
function Label([long]$o) { $bs = ReadAt $o 512; return @{ bs = $bs; lab = [Text.Encoding]::ASCII.GetString($bs, 71, 11).Trim(); fat = [Text.Encoding]::ASCII.GetString($bs, 82, 8).Trim() } }
if ($Offset -lt 0) {
    foreach ($p in $cands) { $l = Label $p.Offset; if ($l.lab -eq 'DESSERTSYS' -and $l.fat -eq 'FAT32') { $Offset = $p.Offset; Write-Host "DESSERTSYS = disk 0 partition $($p.PartitionNumber)"; break } }
    if ($Offset -lt 0) { $fs.Close(); Fail 'no 12 GiB FAT32 partition labelled DESSERTSYS on disk 0' }
}
$l = Label $Offset; $bs = $l.bs
if ($l.fat -ne 'FAT32') { $fs.Close(); Fail "not a FAT32 volume ($($l.fat))" }
$bps = [BitConverter]::ToUInt16($bs, 11); $spc = $bs[13]; $rsv = [BitConverter]::ToUInt16($bs, 14); $nf = $bs[16]
$fsz = [BitConverter]::ToUInt32($bs, 36); $rootc = [BitConverter]::ToUInt32($bs, 44)
$cb = [long]$bps * $spc; $data = $Offset + ([long]$rsv + [long]$nf * $fsz) * $bps
$fat = ReadAt ($Offset + [long]$rsv * $bps) ([int]($fsz * $bps))
$maxc = [int]($fsz * $bps / 4)
function Chain([uint32]$c, [long]$cap) {   # cluster list, stops at end-of-chain, a bad link, a loop or $cap clusters
    $l = New-Object System.Collections.Generic.List[uint32]; $seen = @{}
    while ($c -ge 2 -and $c -lt 0x0FFFFFF8 -and $c -lt $maxc -and -not $seen.ContainsKey($c) -and $l.Count -lt $cap) {
        $seen[$c] = 1; $l.Add($c); $c = [BitConverter]::ToUInt32($fat, [int]($c * 4)) -band 0x0FFFFFFF }
    return ,$l
}
function ClusterBytes($list) {
    $ms = New-Object System.IO.MemoryStream
    foreach ($c in $list) { $b = ReadAt ($data + ([long]$c - 2) * $cb) ([int]$cb); $ms.Write($b, 0, $b.Length) }
    return ,$ms.ToArray()
}
function Entries([uint32]$dirc) {   # name, attr, first cluster, size of each entry (long names joined)
    $buf = ClusterBytes (Chain $dirc 4096); $res = @(); $lfn = ''
    for ($i = 0; $i + 32 -le $buf.Length; $i += 32) {
        $f = $buf[$i]; if ($f -eq 0) { break }; if ($f -eq 0xE5) { $lfn = ''; continue }
        $at = $buf[$i + 11]
        if ($at -eq 0x0F) {
            $ch = New-Object byte[] 26; [Array]::Copy($buf, $i + 1, $ch, 0, 10); [Array]::Copy($buf, $i + 14, $ch, 10, 12); [Array]::Copy($buf, $i + 28, $ch, 22, 4)
            $part = [Text.Encoding]::Unicode.GetString($ch); $z = $part.IndexOf([char]0); if ($z -ge 0) { $part = $part.Substring(0, $z) }
            $lfn = $part + $lfn; continue }
        if ($at -band 0x08) { $lfn = ''; continue }
        if ($lfn -ne '') { $name = $lfn } else {
            $b = [Text.Encoding]::ASCII.GetString($buf, $i, 8).Trim(); $e = [Text.Encoding]::ASCII.GetString($buf, $i + 8, 3).Trim()
            $name = if ($e) { "$b.$e" } else { $b } }
        $lfn = ''
        if ($name -eq '.' -or $name -eq '..') { continue }
        $c = ([uint32][BitConverter]::ToUInt16($buf, $i + 20) -shl 16) -bor [BitConverter]::ToUInt16($buf, $i + 26)
        $res += ,@{ name = $name; dir = [bool]($at -band 0x10); c = [uint32]$c; size = [BitConverter]::ToUInt32($buf, $i + 28) }
    }
    return $res
}
function Find([uint32]$dirc, [string]$name) { foreach ($e in (Entries $dirc)) { if ($e.name -ieq $name) { return $e } }; return $null }
$script:files = 0; $script:bytes = 0
function Copy-Tree([uint32]$dirc, [string]$dst, [int]$depth) {
    if ($depth -gt 4) { return }
    New-Item -ItemType Directory -Force $dst | Out-Null
    foreach ($e in (Entries $dirc)) {
        $safe = ($e.name -replace '[\\/:*?"<>|]', '_'); $p = Join-Path $dst $safe
        if ($e.dir) { Copy-Tree $e.c $p ($depth + 1); continue }
        # A file still open when the laptop went down may have a stale size: copy its whole cluster chain (padding is zeros).
        $n = [Math]::Max([long]1, [long][Math]::Ceiling($e.size / [double]$cb)); $chain = Chain $e.c ([Math]::Max($n, [long](64MB / $cb)))
        $b = ClusterBytes $chain; $len = [Math]::Min([long]$b.Length, [Math]::Max([long]$e.size, [long]$b.Length))
        if ($e.size -gt 0 -and $chain.Count -le $n) { $len = [Math]::Min([long]$e.size, [long]$b.Length) }
        $o = [System.IO.File]::Create($p); $o.Write($b, 0, [int]$len); $o.Close(); $script:files++; $script:bytes += $len
    }
}
$dd = Find $rootc 'dessert'; if (-not $dd) { $fs.Close(); Fail 'no dessert folder on DESSERTSYS' }
if (Test-Path $Out) { Remove-Item -Recurse -Force $Out }
New-Item -ItemType Directory -Force $Out | Out-Null
$lg = Find $dd.c 'logs'; if ($lg) { Copy-Tree $lg.c (Join-Path $Out 'logs') 0 } else { Write-Host 'no dessert\logs folder' }
$cfg = Find $dd.c 'dessert.cfg'
if ($cfg) { $b = ClusterBytes (Chain $cfg.c ([long][Math]::Ceiling($cfg.size / [double]$cb))); $o = [IO.File]::Create((Join-Path $Out 'dessert.cfg')); $o.Write($b, 0, [int][Math]::Min([long]$cfg.size, [long]$b.Length)); $o.Close() }
$fs.Close()
Write-Host ("Done: {0} log files, {1:N1} MB in {2} (the NVMe was only read)" -f $script:files, ($script:bytes / 1MB), $Out) -ForegroundColor Green
