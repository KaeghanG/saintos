#!/bin/bash
# Look inside an installed SaintOS from the live ISO, read-only: its login config, what's enabled, its moss states and
# boot entries, and the journal of its last boot (what failed). Report: results/diag.txt.
#   run-iso.ps1 -Iso ... -Script diag.sh -Result diag.txt -PowerOff
OUT=~/saint-diag.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }
root="$(lsblk -rpno NAME,PARTTYPE | awk '$2 == "4f68bce3-e8cd-4db1-96e7-fbcaf984b709" { print $1; exit }')"
[ -n "$root" ] || { echo "no installed SaintOS root partition found"; lsblk; }
D=/mnt/diag; sudo mkdir -p "$D" "$D-boot" "$D-efi"
sudo mount -o ro,norecovery "$root" "$D" 2>/dev/null || sudo mount -o ro "$root" "$D"
disk="/dev/$(lsblk -no PKNAME "$root")"
xb="$(lsblk -rpno NAME,PARTTYPE "$disk" | awk '$2 == "bc13c2ff-59e6-4262-a352-b275fd6f7172" { print $1; exit }')"
esp="$(lsblk -rpno NAME,PARTTYPE "$disk" | awk '$2 == "c12a7328-f81f-11d2-ba4b-00a0c93ec93b" { print $1; exit }')"
[ -n "$xb" ] && sudo mount -o ro "$xb" "$D-boot"
[ -n "$esp" ] && sudo mount -o ro "$esp" "$D-efi"

h "login config"
sudo cat "$D/etc/greetd/config.toml"
h "enabled at boot"
sudo ls "$D/etc/systemd/system/multi-user.target.wants/" "$D/etc/systemd/system/graphical.target.wants/" 2>&1
sudo ls -la "$D/usr" "$D/.moss/root" 2>&1 | head -n 20
h "sshd"
sudo ls -la "$D/usr/lib/systemd/system/sshd.service" "$D/usr/bin/sshd" "$D/usr/sbin/sshd" 2>&1
sudo ls -la "$D/etc/ssh/" 2>&1 | head -n 20
h "boot entries"
sudo ls -la "$D-boot/loader/entries/" 2>&1
for e in "$D-boot"/loader/entries/*.conf; do echo "--- $e"; sudo cat "$e"; done 2>/dev/null
sudo cat "$D-efi/loader/loader.conf" 2>&1
h "the last boot's journal: failures"
J=(sudo journalctl -D "$D/var/log/journal" -b 0 --no-pager -q)
"${J[@]}" --list-boots 2>/dev/null | tail -n 4
"${J[@]}" -p err | cut -c1-220 | tail -n 60
h "greetd, sshd, the session"
"${J[@]}" -u greetd.service -u sshd.service -u sshd-keygen.service | cut -c1-220 | tail -n 40
"${J[@]}" | grep -E "niri|greetd|pam_|session-setup|saintos" | cut -c1-220 | tail -n 60
h "units that failed"
"${J[@]}" | grep -E "Failed to start|failed with result|Dependency failed" | cut -c1-220 | tail -n 30
sudo umount "$D-boot" "$D-efi" "$D" 2>/dev/null
echo; echo "diag done"
sleep 1; curl -s -T "$OUT" http://10.0.2.2:8765/results/diag.txt >/dev/null
