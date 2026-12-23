#!/bin/bash
# Kernel A/B with the kernels alternating boot by boot, so both see the same host conditions (a VM's timers follow
# whatever the host is doing, so runs done one kernel after the other mislead). Each boot: one bench-extra.py run.
#   vmtest/ab-interleaved.sh CREDENTIALS [ROUNDS] [START] [KERNEL_A] [KERNEL_B]   (defaults: 4 1 stable saintos)
# Both kernels must be installed; each boot uses a one-shot boot entry, the default stays as it is. A later START
# appends to the results (results/ab-interleaved.txt); compare with: python3 vmtest/ab-compare.py results/ab-interleaved.txt
# A reboot request lost to a VM stall is asked again; a VM that doesn't answer within ~8 minutes is screenshotted
# (results/ab-hang-ROUND-KERNEL.png), power-cycled, and the round goes on. Read its journal before blaming the kernel.
set -uo pipefail
V="$(cd "$(dirname "$0")" && pwd)"
c="${1:?usage: ab-interleaved.sh CREDENTIALS [ROUNDS] [START] [KERNEL_A] [KERNEL_B]}"
ROUNDS="${2:-4}"; START="${3:-1}"; KA="${4:-stable}"; KB="${5:-saintos}"
VM="${SAINTOS_VMTEST_VM:-dustdevil-test}"
VB="${VBOXMANAGE:-/c/Program Files/Oracle/VirtualBox/VBoxManage.exe}"
OUT="$V/results/ab-interleaved.txt"
u="$(sed -n 's/^user:[[:space:]]*//p' "$c" | tr -d '\r' | sed 's/[[:space:]]*$//')"
pw() { sed -n 's/^password:[[:space:]]*//p' "$c" | tr -d '\r' | sed 's/[[:space:]]*$//'; }
SSH=(ssh -p "${SAINTOS_VMTEST_PORT:-2226}" -i "$V/keys/vmtest_ed25519" -o UserKnownHostsFile="$V/keys/known_hosts"
     -o ConnectTimeout=20 -o ServerAliveInterval=15 -o ServerAliveCountMax=8 "$u@127.0.0.1")
# The Windows host's timer resolution (ms) when run from Windows; empty elsewhere.
host_timer() {
    command -v powershell.exe >/dev/null 2>&1 || return 0
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$V/host-timer.ps1" 2>/dev/null || echo "$V/host-timer.ps1")" 2>/dev/null | tr -d '\r'
}
wait_up() {
    sleep 30
    for _ in $(seq 1 24); do timeout 15 "${SSH[@]}" true 2>/dev/null && return 0; sleep 5; done
    return 1
}
recover() {   # screenshot, power-cycle (the default kernel boots), wait
    "$VB" controlvm "$VM" screenshotpng "$(cygpath -w "$V/results/ab-hang-$1.png" 2>/dev/null || echo "$V/results/ab-hang-$1.png")" >/dev/null 2>&1
    "$VB" controlvm "$VM" poweroff >/dev/null 2>&1; sleep 5
    "$VB" startvm "$VM" --type headless >/dev/null 2>&1
    wait_up
}
# The newest boot entry of a kernel, from the boot loader's list of this start
entry_for() {
    timeout 30 "${SSH[@]}" "python3 -c 'import sys
d = open(sys.argv[1], \"rb\").read()[4:].decode(\"utf-16-le\", \"replace\")
print(next(e for e in d.split(\"\\0\") if \".$1-\" in e))' /sys/firmware/efi/efivars/LoaderEntries-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f" 2>/dev/null
}

[ "$START" -gt 1 ] || : > "$OUT"
for round in $(seq "$START" $(( START + ROUNDS - 1 ))); do
    for k in "$KA" "$KB"; do
        entry="$(entry_for "$k")"
        [ -n "$entry" ] || { echo "round $round $k: no boot entry found" | tee -a "$OUT"; continue; }
        bid="$(timeout 20 "${SSH[@]}" cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
        for _ in 1 2; do
            pw | timeout 30 "${SSH[@]}" "IFS= read -r PW; printf '%s\n' \"\$PW\" | sudo -S -p '' systemctl reboot --boot-loader-entry=$entry" >/dev/null 2>&1
            up=0; wait_up && up=1
            [ "$up" = 1 ] && [ "$(timeout 20 "${SSH[@]}" cat /proc/sys/kernel/random/boot_id 2>/dev/null)" = "$bid" ] || break
            echo "round $round $k: the reboot request didn't happen (the VM stalled); asking again" | tee -a "$OUT"
        done
        if [ "$up" != 1 ]; then
            echo "round $round $k: NO ANSWER after the reboot request ($entry), power-cycled; screenshot ab-hang-$round-$k.png" | tee -a "$OUT"
            recover "$round-$k" || { echo "round $round: the VM didn't come back after a power-cycle" | tee -a "$OUT"; exit 1; }
            continue
        fi
        sleep 60   # let the session settle
        timeout 60 "${SSH[@]}" 'curl -fsS http://10.0.2.2:8765/bench-extra.py -o /tmp/be.py && rm -f /tmp/be.out && (setsid nohup python3 /tmp/be.py > /tmp/be.out 2>&1 < /dev/null &)' >/dev/null 2>&1
        t0="$(host_timer)"; res=""
        for _ in $(seq 1 60); do
            sleep 8
            res="$(timeout 20 "${SSH[@]}" 'grep -m1 "^{" /tmp/be.out 2>/dev/null' 2>/dev/null)" && [ -n "$res" ] && break
        done
        kern="$(timeout 20 "${SSH[@]}" 'uname -r' 2>/dev/null)"
        echo "round=$round want=$k kernel=$kern host_timer_ms=$t0/$(host_timer) $res" | tee -a "$OUT"
    done
done
pw | timeout 30 "${SSH[@]}" 'IFS= read -r PW; printf "%s\n" "$PW" | sudo -S -p "" systemctl reboot' >/dev/null 2>&1   # back to the default
echo "done: python3 $V/ab-compare.py $OUT"
