#!/bin/bash
# SaintOS installed-system test, part B: booted into the speed kernel.
OUT=~/saint-installed-b.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }

h "kernel"
uname -r; cat /proc/cmdline
grep -E '^CONFIG_(LTO_CLANG_THIN|X86_64_VERSION|SCHED_CLASS_EXT|DEBUG_INFO_BTF|RUST|DRM_PANIC_SCREEN)=' "/usr/lib/kernel/$(uname -r)/config"
ls -l /sys/kernel/btf/vmlinux
grep -o -w 'avx2\|bmi2\|fma' /proc/cpuinfo | sort -u | tr '\n' ' '; echo
cat /sys/devices/system/cpu/vulnerabilities/* 2>/dev/null | sort | uniq -c | sort -rn | head
systemctl --failed --no-legend | head
journalctl -b -p err --no-pager 2>/dev/null | tail -15

h "sched_ext on the speed kernel"
saintctl mode gaming; sleep 5
saintctl status
cat /sys/kernel/sched_ext/state /sys/kernel/sched_ext/root/ops 2>/dev/null
saintctl mode omega; sleep 4
saintctl omega
saintctl mode balanced; sleep 3
cat /sys/kernel/sched_ext/state 2>/dev/null

h "done"
curl -s -T "$OUT" "http://10.0.2.2:8765/results/installed-b.txt" && echo "uploaded"
