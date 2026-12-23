#!/bin/bash
# SaintOS installed-system test, part A (on linux-stable): Btrfs layout, install the speed kernel, make it the
# default, turn on the VM-only mitigation switch. Then reboot and run installed-b.sh.
OUT=~/saint-installed-a.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }
sudo -v || exit 1

h "system"
uname -r; findmnt -n -o SOURCE,FSTYPE,OPTIONS /
sudo btrfs subvolume get-default / 2>&1
systemctl --failed --no-legend | head
saintctl kernel

h "guard timer"
systemctl --user is-enabled saintos-guard.timer; systemctl --user list-timers saintos-guard.timer --no-pager | head -3
command -v gjallarhorn

h "install the speed kernel"
yes | saintctl kernel install saintos; echo "exit: $?"
ls /usr/lib/modules/ /usr/lib/kernel/
saintctl kernel

h "make it the default"
id="$(bootctl list --json=short 2>/dev/null | jq -r '.[] | select(.id | test("saintos")) | .id' | head -n 1)"
echo "entry: $id"
[ -n "$id" ] && saintctl kernel default "$id"
bootctl list --json=short 2>/dev/null | jq -r '.[] | "\(.isDefault) \(.id)"'

h "vm mitigations switch"
sudo saintctl omega vm-mitigations on; echo "exit: $?"
cat /etc/kernel/cmdline.d/90-saintos-vm-mitigations.cmdline
sudo grep -l no_guest_host /boot/loader/entries/*.conf /efi/loader/entries/*.conf 2>/dev/null

h "done"
curl -s -T "$OUT" "http://10.0.2.2:8765/results/installed-a.txt" && echo "uploaded"
