# The Windows timer resolution in ms (NtQueryTimerResolution, read-only): apps can lower it, and a VM's timers follow it.
Add-Type -Namespace W -Name T -MemberDefinition '[DllImport("ntdll.dll")] public static extern int NtQueryTimerResolution(out uint min, out uint max, out uint cur);'
$a = [uint32]0; $b = [uint32]0; $c = [uint32]0
[void][W.T]::NtQueryTimerResolution([ref]$a, [ref]$b, [ref]$c)
"{0:N3}" -f ($c / 10000)
