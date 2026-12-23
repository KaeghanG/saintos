#!/bin/bash
# Reboot the installed test VM over and over and count the boots that don't come up.
#   vmtest/boot-loop.sh CREDENTIALS [BOOTS] [KERNEL...]      (defaults: 20 boots, alternating stable and saintos)
# Each boot uses a one-shot boot entry (the default stays as it is) and must answer SSH within 4 minutes.
# A boot that doesn't: screenshot, the kernel's task lists through SysRq (blocked tasks, then all tasks) into the
# serial log, a copy of that log, a power-cycle, and the stuck boot's last journal lines once the VM is back.
# Results: results/boot-loop.txt (one line a boot) and results/boot-loop-hang-N.{png,serial.txt,journal.txt}.
#
# Test VMs only, kept: a kernel option file so the kernel also writes to the serial port (VirtualBox saves it to
# serial.log in the VM's folder; quiet still applies, so only errors, hung-task reports and SysRq output) and so
# SysRq works from the keyboard. Remove /etc/kernel/cmdline.d/90-vmtest-console.cmdline and run moss boot sync to undo.
set -uo pipefail
V="$(cd "$(dirname "$0")" && pwd)"
c="${1:?usage: boot-loop.sh CREDENTIALS [BOOTS] [KERNEL...]}"
BOOTS="${2:-20}"; shift $(( $# < 2 ? $# : 2 ))
if [ $# -gt 0 ]; then KERNELS=("$@"); else KERNELS=(stable saintos); fi
VM="${SAINTOS_VMTEST_VM:-dustdevil-test}"
VB="${VBOXMANAGE:-/c/Program Files/Oracle/VirtualBox/VBoxManage.exe}"
SERIAL="$("$VB" showvminfo "$VM" --machinereadable | sed -n 's/^uartmode1="file,\(.*\)"\r*$/\1/p')"
SERIAL="$(cygpath -u "$SERIAL" 2>/dev/null || echo "$SERIAL")"
OUT="$V/results/boot-loop.txt"
u="$(sed -n 's/^user:[[:space:]]*//p' "$c" | tr -d '\r' | sed 's/[[:space:]]*$//')"
pw() { sed -n 's/^password:[[:space:]]*//p' "$c" | tr -d '\r' | sed 's/[[:space:]]*$//'; }
SSH=(ssh -p "${SAINTOS_VMTEST_PORT:-2226}" -i "$V/keys/vmtest_ed25519" -o UserKnownHostsFile="$V/keys/known_hosts"
     -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=4 "$u@127.0.0.1")
win() { cygpath -w "$1" 2>/dev/null || echo "$1"; }
as_root() { pw | timeout "${2:-60}" "${SSH[@]}" "IFS= read -r PW; printf '%s\n' \"\$PW\" | sudo -S -p '' bash -c '$1'"; }
up_within() {   # seconds
    local end=$(( $(date +%s) + $1 ))
    sleep 20
    while [ "$(date +%s)" -lt "$end" ]; do timeout 20 "${SSH[@]}" true 2>/dev/null && return 0; sleep 5; done
    return 1
}
keys() { "$VB" controlvm "$VM" keyboardputscancode "$@" >/dev/null 2>&1; }
[ -n "$SERIAL" ] || { echo "the VM has no serial port writing to a file: VBoxManage modifyvm $VM --uart1 0x3F8 4 --uartmode1 file PATH (VM off)"; exit 1; }

# One-time setup
if ! timeout 30 "${SSH[@]}" 'grep -q "console=ttyS0" /proc/cmdline'; then
    n="$(as_root 'mkdir -p /etc/kernel/cmdline.d && printf "%s\n" "console=ttyS0,115200 console=tty0 sysrq_always_enabled=1" > /etc/kernel/cmdline.d/90-vmtest-console.cmdline && moss boot sync >/dev/null && grep -l "console=ttyS0" /boot/loader/entries/*.conf | wc -l' 180)"
    [ "${n:-0}" -gt 0 ] 2>/dev/null || { echo "couldn't add the serial console to the boot entries"; exit 1; }
    echo "serial console added to the boot entries; it applies from the next boot on"
fi

entry_for() {   # the boot loader's newest entry for a kernel flavor, as listed at this start
    timeout 30 "${SSH[@]}" "python3 -c 'import sys
d = open(sys.argv[1], \"rb\").read()[4:].decode(\"utf-16-le\", \"replace\")
print(next(e for e in d.split(\"\\0\") if \".$1-\" in e and not e.startswith(\"auto-\")))' /sys/firmware/efi/efivars/LoaderEntries-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f" 2>/dev/null
}

hangs=0
for n in $(seq 1 "$BOOTS"); do
    k="${KERNELS[$(( (n - 1) % ${#KERNELS[@]} ))]}"
    entry="$(entry_for "$k")"
    [ -n "$entry" ] || { echo "boot $n: no boot entry for $k" | tee -a "$OUT"; exit 1; }
    bid="$(timeout 20 "${SSH[@]}" cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
    t0=$(date +%s)
    as_root "systemctl reboot --boot-loader-entry=$entry" 30 >/dev/null 2>&1
    if up_within 240; then
        nb="$(timeout 20 "${SSH[@]}" cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
        if [ "$nb" = "$bid" ]; then echo "boot $n $k: the reboot request didn't happen; skipped" | tee -a "$OUT"; continue; fi
        sleep 25   # let it finish starting
        info="$(timeout 30 "${SSH[@]}" 'printf "%s %s " "$(uname -r)" "$(systemd-analyze 2>/dev/null | sed -n "1s/.*= //p")"; systemctl --failed --no-legend --plain | wc -l' 2>/dev/null)"
        echo "boot $n $k: up after $(( $(date +%s) - t0 )) s, kernel/startup/failed units: $info" | tee -a "$OUT"
        continue
    fi
    hangs=$((hangs + 1))
    echo "boot $n $k: NO ANSWER within 4 minutes ($entry); collecting" | tee -a "$OUT"
    "$VB" controlvm "$VM" screenshotpng "$(win "$V/results/boot-loop-hang-$n.png")" >/dev/null 2>&1
    keys 38 54 0a 8a d4 b8; sleep 2    # Alt+SysRq+9: print everything (SysRq lists go out at the quiet level otherwise)
    keys 38 54 11 91 d4 b8; sleep 5    # Alt+SysRq+W: tasks waiting uninterruptibly
    keys 38 54 14 94 d4 b8; sleep 15   # Alt+SysRq+T: every task and where it waits
    cp "$SERIAL" "$V/results/boot-loop-hang-$n.serial.txt" 2>/dev/null
    "$VB" controlvm "$VM" poweroff >/dev/null 2>&1; sleep 5
    "$VB" startvm "$VM" --type headless >/dev/null 2>&1
    up_within 300 || { echo "boot $n: the VM didn't come back after a power-cycle" | tee -a "$OUT"; exit 1; }
    timeout 60 "${SSH[@]}" 'journalctl -b -1 -o short-monotonic --no-pager -q | tail -40' > "$V/results/boot-loop-hang-$n.journal.txt" 2>&1
done
echo "done: $BOOTS boots, $hangs didn't come up ($OUT)" | tee -a "$OUT"
