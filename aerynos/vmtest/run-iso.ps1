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

& $vb storageattach $Vm --storagectl SATA --port 0 --device 0 --type dvddrive --medium $Iso | Out-Null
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
