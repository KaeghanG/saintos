# Boot a SaintOS ISO in a VirtualBox VM, open a terminal on its desktop, run one of the www/ scripts in it and wait
# for the script's report in results/. Needs serve.py running (it serves www/ to the VM at 10.0.2.2:8765).
#   powershell -File run-iso.ps1 -Iso D:\saintos.iso                                       live-session tests
#   powershell -File run-iso.ps1 -Iso D:\saintos.iso -Script install.sh -Result install.txt  unattended install
#   powershell -File run-iso.ps1 -Iso D:\saintos.iso -Script "bench.sh | bash -s stock-1" -Result bench-stock-1.txt -PowerOff
# The VM: EFI, 8 GB RAM, 4 CPUs, NAT networking, the ISO on SATA port 0 (see README.md).
param([Parameter(Mandatory = $true)][string]$Iso, [string]$Vm = "saintos-test", [string]$Script = "live.sh",
      [string]$Result = "live.txt", [int]$BootWait = 110, [int]$TestMinutes = 25, [switch]$PowerOff)
$ErrorActionPreference = "Stop"
$vb = Join-Path $env:ProgramFiles "Oracle\VirtualBox\VBoxManage.exe"
$res = Join-Path $PSScriptRoot "results"
New-Item -ItemType Directory -Force $res | Out-Null
function Key([string]$codes) { & $vb controlvm $Vm keyboardputscancode $codes.Split(" ") | Out-Null }
function Shot([string]$name) { & $vb controlvm $Vm screenshotpng (Join-Path $res "$name.png") | Out-Null; "shot $name.png at $(Get-Date -Format HH:mm:ss)" }
function State { (& $vb showvminfo $Vm --machinereadable | Select-String '^VMState=').ToString() }

if (-not (Test-Path $Iso)) { throw "no ISO at $Iso" }
if ((State) -notmatch '"poweroff"|"aborted"') { throw "$Vm is not powered off ($(State))" }
$tag = [IO.Path]::GetFileNameWithoutExtension($Result)
Remove-Item (Join-Path $res $Result) -ErrorAction SilentlyContinue

# After an install, the firmware boots the installed disk's "Linux Boot Manager" before the CD-ROM: put the CD-ROM
# first again. The firmware also forgets the CD-ROM's entry after a start with the drive empty, and adds it back
# (last) the next time it starts with a disc in. Returns "first" when the CD-ROM now boots first, "none" when the
# firmware has no entry for it.
function Iso-First {
    $tmp = Join-Path $env:TEMP "saintos-vmtest-nvram"
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $of = Join-Path $tmp "BootOrder.bin"
    Remove-Item $of -ErrorAction SilentlyContinue
    & $vb modifynvram $Vm queryvar --name=BootOrder --filename=$of | Out-Null
    if (-not (Test-Path $of)) { return "none" }
    $order = [IO.File]::ReadAllBytes($of)
    $ids = @(for ($i = 0; $i -lt $order.Length; $i += 2) { [BitConverter]::ToUInt16($order, $i) })
    $cd = $null
    foreach ($id in $ids) {
        $name = "Boot{0:X4}" -f $id
        $f = Join-Path $tmp "$name.bin"
        Remove-Item $f -ErrorAction SilentlyContinue
        & $vb modifynvram $Vm queryvar --name=$name --filename=$f | Out-Null
        if (-not (Test-Path $f)) { continue }
        $b = [IO.File]::ReadAllBytes($f)
        $end = 6
        while ($end + 1 -lt $b.Length -and ($b[$end] -ne 0 -or $b[$end + 1] -ne 0)) { $end += 2 }
        if ([Text.Encoding]::Unicode.GetString($b, 6, $end - 6) -like "*CD-ROM*") { $cd = $id; break }
    }
    if ($null -eq $cd) { return "none" }
    if ($ids[0] -eq $cd) { return "first" }
    $new = @($cd) + @($ids | Where-Object { $_ -ne $cd })
    $bytes = New-Object byte[] ($new.Count * 2)
    for ($i = 0; $i -lt $new.Count; $i++) { [BitConverter]::GetBytes([uint16]$new[$i]).CopyTo($bytes, $i * 2) }
    [IO.File]::WriteAllBytes($of, $bytes)
    & $vb modifynvram $Vm changevar --name=BootOrder --filename=$of | Out-Null
    "CD-ROM moved to the front of the boot order" | Out-Host
    "first"
}
& $vb storageattach $Vm --storagectl SATA --port 0 --device 0 --type dvddrive --medium $Iso | Out-Null
if ((Iso-First) -ne "first") {
    "no CD-ROM boot entry (the VM last started with its drive empty): a short start lets the firmware add it back"
    & $vb startvm $Vm --type headless | Out-Null
    Start-Sleep 5
    & $vb controlvm $Vm poweroff | Out-Null
    for ($i = 0; $i -lt 30 -and (State) -notmatch '"poweroff"'; $i++) { Start-Sleep 2 }
    if ((Iso-First) -ne "first") { "still no CD-ROM boot entry: stopping rather than typing into whatever boots"; exit 1 }
}
& $vb startvm $Vm --type headless | Out-Null
"started at $(Get-Date -Format HH:mm:ss)"
Start-Sleep 30; Shot "$tag-boot"
Start-Sleep ($BootWait - 30); Shot "$tag-desktop"

Key "01 81"; Start-Sleep 1                     # Esc: close a welcome popup
Key "e0 5b 1c 9c e0 db"; Start-Sleep 5         # Super+Enter: a terminal
$cmd = if ($Script -match '\|') { "curl -s 10.0.2.2:8765/$Script" } else { "curl -s 10.0.2.2:8765/$Script | bash" }
& $vb controlvm $Vm keyboardputstring $cmd | Out-Null
Key "1c 9c"; Start-Sleep 20; Shot "$tag-running"

$deadline = (Get-Date).AddMinutes($TestMinutes)
while (-not (Test-Path (Join-Path $res $Result)) -and (Get-Date) -lt $deadline) { Start-Sleep 15 }
if (Test-Path (Join-Path $res $Result)) { "$Result arrived at $(Get-Date -Format HH:mm:ss)" } else { "$Result did not arrive within $TestMinutes min" }
if ((State) -match '"running"') { Shot "$tag-end" }
if ($PowerOff -and (State) -match '"running"') {
    & $vb controlvm $Vm poweroff | Out-Null
    for ($i = 0; $i -lt 30 -and (State) -notmatch '"poweroff"'; $i++) { Start-Sleep 2 }
    "powered off"
}
