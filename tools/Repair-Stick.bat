@echo off
:: Repair-Stick.bat
:: For a Project Dessert x86 USB stick that stopped starting after it was plugged into Windows ("no DESSERT (USB) or DESSERTSYS
:: (NVMe) volume"), or right after writing the image, so it does not happen. Run it as Administrator in Windows.
::
:: The image's partition table ends where the image ends, not where the stick ends. Windows can "repair" that and leave a
:: table Linux reads as empty. This writes the table again for the stick's real size. Only the table's own sectors (the first two and
:: the last 33) are written; the partitions and their files are not touched. It only offers USB disks that hold Project Dessert x86,
:: and asks before it writes. If the list of partitions itself is gone it stops: write the image to the stick again.

net session >nul 2>&1
if %errorlevel% neq 0 (
    echo.
    echo  ERROR: Administrator privileges required.
    echo  Right-click this file and choose 'Run as administrator'.
    echo.
    pause
    exit /b 1
)

powershell -NoProfile -ExecutionPolicy Bypass -Command "$s=[IO.File]::ReadAllText('%~f0'); iex $s.Substring($s.LastIndexOf('#'+'PS-START'))"
set RC=%errorlevel%
echo.
pause
exit /b %RC%

#PS-START
$ErrorActionPreference = 'Stop'
$image = $env:DESSERT_REPAIR_IMAGE   # tools/test_repair_stick.py: an image file instead of a disk
$known = @('Project Dessert x86 EFI', 'Project Dessert x86', 'DESSERT_EFI', 'DESSERTSYS', 'DESSERT_META', 'DESSERT_DATA')
function Stop-Here($m) { Write-Host "STOPPED: $m" -ForegroundColor Red; exit 1 }

$table = New-Object 'uint32[]' 256
for ($i = 0; $i -lt 256; $i++) {
    [uint32]$c = $i
    for ($k = 0; $k -lt 8; $k++) { if ($c -band 1) { $c = ($c -shr 1) -bxor [uint32]3988292384 } else { $c = $c -shr 1 } }
    $table[$i] = $c
}
function Get-Crc([byte[]]$b, [int]$n) {
    [uint32]$c = [uint32]::MaxValue
    for ($i = 0; $i -lt $n; $i++) { $c = $table[($c -bxor $b[$i]) -band 255] -bxor ($c -shr 8) }
    return [uint32]($c -bxor [uint32]::MaxValue)
}
function Put([byte[]]$b, [int]$at, $bytes) { [Array]::Copy([byte[]]$bytes, 0, $b, $at, $bytes.Length) }
# buffer size 1 = no buffering: a raw disk only takes whole, aligned sectors
function Open-Disk([string]$path, [string]$access) { return New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]$access, [IO.FileShare]::ReadWrite, 1) }
function Read-Lba($fs, [long]$lba, [int]$n) {
    $b = New-Object byte[] ($n * 512); $null = $fs.Seek($lba * 512, 'Begin'); $got = 0
    while ($got -lt $b.Length) { $r = $fs.Read($b, $got, $b.Length - $got); if ($r -le 0) { throw "cannot read sector $lba" }; $got += $r }
    return ,$b
}
function Write-Lba($fs, [long]$lba, [byte[]]$b) { $null = $fs.Seek($lba * 512, 'Begin'); $fs.Write($b, 0, $b.Length) }
function Same([byte[]]$a, [byte[]]$b) { return [Convert]::ToBase64String($a) -eq [Convert]::ToBase64String($b) }

function Get-Parts([byte[]]$e) {   # the used entries of a partition list
    $res = @()
    for ($i = 0; $i -lt 128; $i++) {
        $o = $i * 128
        if ([BitConverter]::ToUInt64($e, $o) -eq 0 -and [BitConverter]::ToUInt64($e, $o + 8) -eq 0) { continue }
        $res += [pscustomobject]@{ First = [BitConverter]::ToUInt64($e, $o + 32); Last = [BitConverter]::ToUInt64($e, $o + 40)
                                   Name = [Text.Encoding]::Unicode.GetString($e, $o + 56, 72).TrimEnd([char]0) }
    }
    return ,$res
}
function Test-Dessert($parts) { return $parts.Count -ge 2 -and $known -ccontains $parts[0].Name -and $known -ccontains $parts[1].Name }

function New-Header([long]$my, [long]$alt, [long]$last, [long]$list, [uint32]$listCrc, [byte[]]$guid) {
    $h = New-Object byte[] 512
    Put $h 0 ([Text.Encoding]::ASCII.GetBytes('EFI PART')); Put $h 8 ([byte[]](0, 0, 1, 0, 92, 0, 0, 0))
    Put $h 24 ([BitConverter]::GetBytes([uint64]$my)); Put $h 32 ([BitConverter]::GetBytes([uint64]$alt))
    Put $h 40 ([BitConverter]::GetBytes([uint64]34)); Put $h 48 ([BitConverter]::GetBytes([uint64]$last)); Put $h 56 $guid
    Put $h 72 ([BitConverter]::GetBytes([uint64]$list)); Put $h 80 ([BitConverter]::GetBytes([uint32]128))
    Put $h 84 ([BitConverter]::GetBytes([uint32]128)); Put $h 88 ([BitConverter]::GetBytes($listCrc))
    Put $h 16 ([BitConverter]::GetBytes((Get-Crc $h 92)))
    return ,$h
}

# Which disk
if ($image) { $path = $image; $size = (Get-Item -LiteralPath $image).Length; $what = $image }
else {
    $found = @(); $other = 0
    foreach ($d in @(Get-Disk | Where-Object { $_.BusType -eq 'USB' -and -not $_.IsBoot -and -not $_.IsSystem -and $_.Size -gt 0 })) {
        if ($d.LogicalSectorSize -ne 512) { $other++; continue }
        try {
            $fs = Open-Disk "\\.\PhysicalDrive$($d.Number)" 'Read'
            try { $ok = Test-Dessert (Get-Parts (Read-Lba $fs 2 32)) } finally { $fs.Close() }
        } catch { $ok = $false }
        if ($ok) { $found += $d } else { $other++ }
    }
    if ($found.Count -eq 0) { Stop-Here "no USB stick with Project Dessert x86's partition list found ($other other USB disks). If yours is plugged in, write the image to it again." }
    if ($found.Count -gt 1) { Stop-Here 'more than one Project Dessert x86 stick is plugged in. Leave only the one to repair.' }
    $d = $found[0]; $path = "\\.\PhysicalDrive$($d.Number)"; $size = [long]$d.Size
    $what = "disk $($d.Number): $($d.FriendlyName), $([Math]::Round($size / 1GB, 1)) GB"
}

# Read and check everything before anything is written
$total = [long][Math]::Floor($size / 512); $end = $total - 1; $last = $total - 34
$fs = Open-Disk $path 'Read'
try { $mbr = Read-Lba $fs 0 1; $h1 = Read-Lba $fs 1 1; $list = Read-Lba $fs 2 32; $list2 = Read-Lba $fs ($total - 33) 32; $h2 = Read-Lba $fs $end 1 }
finally { $fs.Close() }
$parts = Get-Parts $list
if (-not (Test-Dessert $parts)) { Stop-Here "$what does not hold Project Dessert x86's partition list" }
[long]$prev = 33
foreach ($p in @($parts | Sort-Object First)) {
    if ($p.First -le $prev -or $p.Last -lt $p.First -or $p.Last -gt $last) { Stop-Here "the partition list is damaged ($($p.Name): sectors $($p.First)-$($p.Last)). Write the image to the stick again." }
    $prev = $p.Last
}
$guid = New-Object byte[] 16
if ([Text.Encoding]::ASCII.GetString($h1, 0, 8) -ceq 'EFI PART') { [Array]::Copy($h1, 56, $guid, 0, 16) } else { $guid = [Guid]::NewGuid().ToByteArray() }
$crc = Get-Crc $list $list.Length
$new1 = New-Header 1 $end $last 2 $crc $guid
$new2 = New-Header $end 1 $last ($total - 33) $crc $guid
$newMbr = New-Object byte[] 512   # the "protective" entry that tells old tools the disk is in use, over the whole stick
Put $newMbr 446 ([byte[]](0, 0, 2, 0, 238, 255, 255, 255, 1, 0, 0, 0)); Put $newMbr 458 ([BitConverter]::GetBytes([uint32][Math]::Min($end, [long][uint32]::MaxValue)))
Put $newMbr 510 ([byte[]](85, 170)); Put $newMbr 0 $mbr[0..445]

Write-Host $what
foreach ($p in $parts) { Write-Host ("  {0,-24} {1,8} MB" -f $p.Name, [Math]::Round(($p.Last - $p.First + 1) / 2048)) }
if ((Same $h1 $new1) -and (Same $h2 $new2) -and (Same $list2 $list) -and (Same $mbr $newMbr)) { Write-Host 'Nothing to repair: the partition table already fits this stick.'; exit 0 }
if (-not $image) {
    Write-Host 'The partition table will be written again for this stick. The files on it stay.'
    if ((Read-Host 'Type YES to go on') -cne 'YES') { Stop-Here 'nothing was changed' }
}
# The end of the stick first: until the first header is written, the old table is still there
$fs = Open-Disk $path 'ReadWrite'
try { Write-Lba $fs ($total - 33) $list; Write-Lba $fs $end $new2; Write-Lba $fs 1 $new1; Write-Lba $fs 0 $newMbr; $fs.Flush($true) } finally { $fs.Close() }
$fs = Open-Disk $path 'Read'
try { $ok = (Same (Read-Lba $fs 1 1) $new1) -and (Same (Read-Lba $fs $end 1) $new2) -and (Same (Read-Lba $fs ($total - 33) 32) $list) } finally { $fs.Close() }
if (-not $ok) { Stop-Here 'the stick did not keep what was written. It may be worn out or write protected.' }
if (-not $image) { try { Update-Disk -Number $d.Number } catch { } }
Write-Host 'Repaired. Eject the stick and start the laptop from it.' -ForegroundColor Green
exit 0
