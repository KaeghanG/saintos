#!/bin/bash
# SaintOS kernel comparison: the same measurements on whichever kernel is running; the results go to the host.
# In the VM: curl -s 10.0.2.2:8765/bench.sh | bash -s TAG
set -u
TAG="${1:-run}"; H=http://10.0.2.2:8765; O=/tmp/bench-$TAG.txt
# One run at a time: two at once measure each other.
exec 9> /tmp/saintos-bench.lock
flock -n 9 || { echo "bench: another run is still going"; exit 1; }
curl -fsS "$H/bench-extra.py" -o /tmp/bench-extra.py || { echo "bench: download failed"; exit 1; }
# Let the session settle (first-boot Flatpak and appstream jobs, shader warm-up) so they don't add noise; 3 min at most.
for i in $(seq 1 36); do awk -v l="$(cut -d' ' -f1 /proc/loadavg)" 'BEGIN { exit !(l < 0.6) }' && break; sleep 5; done
cfg() { zcat /proc/config.gz 2>/dev/null | grep -E "^$1=" | head -1 | cut -d= -f2; }
{
echo "tag=$TAG"
echo "kernel=$(uname -r)"
echo "settle_load=$(cut -d' ' -f1-3 /proc/loadavg) after $((i * 5))s"
echo "cmdline=$(cat /proc/cmdline)"
echo "hz=$(cfg CONFIG_HZ) preempt=$(sudo cat /sys/kernel/debug/sched/preempt 2>/dev/null) thp=$(cat /sys/kernel/mm/transparent_hugepage/enabled)"
echo "boot=$(systemd-analyze 2>/dev/null | head -1)"
echo "ram_used_mb=$(free -m | awk '/^Mem:/ { print $3 }')"
for m in balanced gaming; do
    saintctl mode "$m" --quiet >/dev/null 2>&1; sleep 5
    echo "mode_$m=$(saintctl status 2>/dev/null | grep -E '^(Mode|Power profile|Scheduler|sched_ext)' | tr '\n' ' ')"
    echo "guard_$m=$(python3 /usr/libexec/saintos/guard-bench.py cpu --runs 3)"
    echo "extra_$m=$(python3 /tmp/bench-extra.py)"
done
saintctl mode balanced --quiet >/dev/null 2>&1
} > "$O" 2>&1
curl -s -T "$O" "$H/results/bench-$TAG.txt" && echo "bench: sent bench-$TAG.txt"
