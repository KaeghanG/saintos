#!/bin/bash
# SaintOS boot and idle-RAM measurement (no root needed). Run as the desktop user after the desktop has settled.
OUT=~/saint-diet.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }
h "system"; uname -r; nproc; grep MemTotal /proc/meminfo
h "boot time"; systemd-analyze; systemd-analyze --user 2>/dev/null
h "slowest units"; systemd-analyze blame --no-pager | head -30
h "critical chain"; systemd-analyze critical-chain --no-pager 2>/dev/null | head -30
h "user units"; systemd-analyze --user blame --no-pager 2>/dev/null | head -15
sleep 60
h "RAM after 60 s idle"; free -m; grep -E '^(MemAvailable|Shmem|Cached|Buffers|SUnreclaim|Zswap|Zram)' /proc/meminfo; zramctl 2>/dev/null
h "biggest processes (RSS MB, summed by name)"
ps -eo rss=,comm= | awk '{ a[$2] += $1; t += $1 } END { for (n in a) printf "%7.1f %s\n", a[n]/1024, n; printf "%7.1f TOTAL\n", t/1024 }' | sort -rn | head -30
h "running system services"; systemctl list-units --type=service --state=running --no-legend --no-pager | awk '{ print $1 }'
h "running user services"; systemctl --user list-units --type=service --state=running --no-legend --no-pager | awk '{ print $1 }'
h "timers"; systemctl list-timers --all --no-pager | head -20; systemctl --user list-timers --all --no-pager | head -12
h "enabled but failed"; systemctl --failed --no-legend --no-pager; systemctl --user --failed --no-legend --no-pager
h "cgroup memory"; for c in /sys/fs/cgroup/system.slice /sys/fs/cgroup/user.slice /sys/fs/cgroup/init.scope; do echo "$(( $(cat $c/memory.current) / 1048576 )) MB $c"; done
for c in /sys/fs/cgroup/system.slice/*.service; do echo "$(( $(cat $c/memory.current 2>/dev/null || echo 0) / 1048576 )) $(basename $c)"; done | sort -rn | head -15
curl -s -T "$OUT" "http://10.0.2.2:8765/results/diet.txt" && echo uploaded
