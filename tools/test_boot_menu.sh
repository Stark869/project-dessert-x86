#!/bin/sh
# Setup-Boot-Menu.bat's helpers in Windows PowerShell (WSL) with a fake UEFI variable store; nothing on the PC is read or changed
# (DESSERT_BOOTMENU_TEST stops the script before its first action):
#   rEFInd's signature is checked against DESSERT_MOK.cer, Windows' Boot#### entry is found in the startup order, and refind.conf's Windows
#   entry switches between "loader" and "firmware_bootnum" (BitLocker) and back without touching anything else.
# Usage: tools/test_boot_menu.sh  -> test_boot_menu: PASS (or SKIP without powershell.exe)
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
PS=$(command -v powershell.exe || echo /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe)
[ -x "$PS" ] || { echo "test_boot_menu: SKIP (no powershell.exe)"; exit 0; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cat > "$T/t.ps1" <<'PS'
param($root)
$ErrorActionPreference = 'Stop'; $env:DESSERT_BOOTMENU_TEST = '1'; $script:fail = 0
function Check($ok, $what) { if ($ok) { Write-Host "ok   $what" } else { Write-Host "FAIL $what"; $script:fail = 1 } }
$s = [IO.File]::ReadAllText("$root\usb\Setup-Boot-Menu.bat"); $code = $s.Substring($s.IndexOf('#' + 'PS-START'))
$errs = $null; [void][Management.Automation.Language.Parser]::ParseInput($code, [ref]$null, [ref]$errs)
Check (-not $errs) "the script parses $errs"
# a fake variable store instead of kernel32's
$code = [regex]::Replace($code, '(?s)Add-Type -TypeDefinition @".*?\n"@', '')
Add-Type -TypeDefinition 'using System.Collections.Generic; public static class GbUefi { public static Dictionary<string,byte[]> V = new Dictionary<string,byte[]>(); public static byte[] Get(string n) { return V.ContainsKey(n) ? V[n] : null; } public static void Set(string n, byte[] d) { V[n] = d; } public static bool Enable() { return true; } }'
. ([scriptblock]::Create($code))
Check (Test-SignedBy "$root\usb\refind\refind_x64.efi" "$root\usb\secureboot\DESSERT_MOK.cer") 'rEFInd is signed with the Dessert MOK'
Check (-not (Test-SignedBy "$root\usb\secureboot\shimx64.efi" "$root\usb\secureboot\DESSERT_MOK.cer")) 'a file signed by someone else is not accepted'
Check (-not (Test-SignedBy "$root\usb\refind\none.efi" "$root\usb\secureboot\DESSERT_MOK.cer")) 'a missing file is not accepted'
$g = [Guid]::NewGuid()
[GbUefi]::Set('Boot0001', (New-LoadOption 1 2048 204800 $g 'Windows Boot Manager' $winLdr))
[GbUefi]::Set('Boot001A', (New-LoadOption 1 2048 204800 $g 'Windows Boot Manager' $winLdr))
[GbUefi]::Set('Boot0003', (New-LoadOption 1 2048 204800 $g $gbLabel $kernel))
[GbUefi]::Set('BootOrder', [byte[]](3, 0, 0x1a, 0, 1, 0))
Check (((Get-BootOrder) -join ',') -eq '3,26,1') 'BootOrder is read'
Check ((Get-WindowsBootNum) -eq 0x1a) "Windows' entry: the first in the startup order"
$esp = [pscustomobject]@{ PartitionNumber = 1; Offset = 1MB; Size = 100MB; Guid = "{$g}" }
$a = Set-BootEntry $rfLabel $refind $esp 512; $b = Set-BootEntry $rfLabel $rfShim $esp 512
Check ($a -ne $b -and (Set-BootEntry $rfLabel $rfShim $esp 512) -eq $b) 'rEFInd through shim gets its own entry, once'
[GbUefi]::Set('BootOrder', [byte[]](3, 0))
Check ($null -eq (Get-WindowsBootNum)) 'no Windows entry: none is made up'
$conf = [IO.File]::ReadAllText("$root\usb\refind\refind.conf") + "`nmenuentry `"Mine`" {`n    firmware_bootnum 0007`n}`n"
$bl = Set-WindowsStart $conf 0x1a
Check ($bl.Contains("    firmware_bootnum 001A # BitLocker`n") -and -not $bl.Contains("loader $winLdr") -and $bl.Contains("firmware_bootnum 0007`n")) 'BitLocker: Windows starts through its own entry, other entries stay'
Check ((Set-WindowsStart $bl 2).Contains('firmware_bootnum 0002 # BitLocker')) 'a new entry number is written'
Check ((Set-WindowsStart $bl $null) -ceq $conf) 'BitLocker off again: the original refind.conf'
$crlf = $conf.Replace("`n", "`r`n"); Check ((Set-WindowsStart (Set-WindowsStart $crlf 5) $null) -ceq $crlf) 'CRLF line endings are kept'
Check ((Set-WindowsStart $conf $null) -ceq $conf) 'nothing to change: unchanged'
exit $script:fail
PS
W=$(wslpath -w "$ROOT")
if "$PS" -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$T/t.ps1")" -root "$W" | tr -d '\r' > "$T/out"; then :; fi
cat "$T/out"
if [ "$(grep -c '^ok ' "$T/out")" = 13 ] && ! grep -q '^FAIL' "$T/out"; then echo "test_boot_menu: PASS"; else echo "test_boot_menu: FAIL"; exit 1; fi
