#!/bin/bash
# SaintOS "install next to Windows" test, run in the live session:  curl -s 10.0.2.2:8765/dualboot.sh | bash
# Lays a Windows 11 laptop's disk out on the empty test disk (100 MiB EFI partition with Windows' boot files, MSR,
# C: shrunk to 30 GiB, free space, the recovery partition at the very end), fills Windows' partitions with known
# bytes, runs saint-install --auto MODE=free, then checks that not one Windows byte or partition-table entry moved.
OUT=~/saint-dualboot.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }
up() { curl -s -T "$1" "http://10.0.2.2:8765/results/$2" >/dev/null; }
P=0 F=0
ok() { local n="$1"; shift; if eval "$@" >/dev/null 2>&1; then echo "PASS $n"; P=$((P + 1)); else echo "FAIL $n   ($*)"; F=$((F + 1)); fi; }
finish() { echo; echo "dualboot: $P passed, $F failed"; up "$OUT" dualboot.txt; sleep 2; [ "${1:-}" = off ] && sudo systemctl poweroff; exit 0; }

curl -fsS http://10.0.2.2:8765/overlay.sh | bash >/dev/null 2>&1
echo "overlay: $(tail -n 1 ~/saint-overlay.txt)"

h "pick the empty disk"
lsblk -dpno NAME,SIZE,TYPE,RM
disk=""
for d in $(lsblk -dpno NAME,TYPE,RM | awk '$2 == "disk" && $3 == "0" && $1 !~ /zram/ { print $1 }'); do
    [ -z "$(lsblk -no PARTTYPE "$d" | tr -d ' \n')" ] && { disk="$d"; break; }
done
echo "disk: ${disk:-none}"; [ -n "$disk" ] || finish
p() { case "$disk" in *[0-9]) echo "${disk}p$1" ;; *) echo "${disk}$1" ;; esac; }

h "a Windows 11 laptop's layout, C: shrunk"
total=$(( $(sudo blockdev --getsz "$disk") ))
rec_size=$(( 650 * 2048 ))
rec_start=$(( (total - 34 - rec_size) / 2048 * 2048 ))
printf '%s\n' "label: gpt" \
    "start=2048, size=$(( 100 * 2048 )), type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=\"EFI system partition\"" \
    "size=$(( 16 * 2048 )), type=E3C9E316-0B5C-4DB8-817D-F92DF00215AE, name=\"Microsoft reserved partition\"" \
    "size=$(( 30 * 1024 * 2048 )), type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name=\"Basic data partition\"" \
    "start=$rec_start, size=$rec_size, type=DE94BBA4-06D1-4D40-A16A-BFD50179D6AC, name=\"Basic data partition\"" |
    sudo sfdisk -q "$disk" || finish
sudo partprobe "$disk"; sudo udevadm settle
sudo mkfs.vfat -F 32 -n SYSTEM "$(p 1)" >/dev/null || finish
if command -v mkfs.ntfs >/dev/null; then
    sudo mkfs.ntfs -Q -L Windows "$(p 3)" >/dev/null && echo "C: is NTFS"
    sudo mkfs.ntfs -Q -L Recovery "$(p 4)" >/dev/null
else
    echo "(no mkfs.ntfs in this image: Windows' partitions get known bytes only)"
fi
# Windows' boot files on the EFI partition (stand-ins: any EFI binary does for systemd-boot's detection).
sudo mkdir -p /mnt/w && sudo mount "$(p 1)" /mnt/w
sudo mkdir -p /mnt/w/EFI/Microsoft/Boot /mnt/w/EFI/Microsoft/Recovery /mnt/w/EFI/Boot
efi="$(ls /usr/lib/systemd/boot/efi/systemd-bootx64.efi 2>/dev/null | head -n 1)"
if [ -n "$efi" ]; then sudo cp "$efi" /mnt/w/EFI/Microsoft/Boot/bootmgfw.efi; sudo cp "$efi" /mnt/w/EFI/Boot/bootx64.efi
    # Mark the stand-in: its version text (UTF-16, same length) becomes W's, and it reports itself as
    # "systemd-boot WWWWW" (LoaderInfo) when it runs, so the installed tests can tell it started.
    sudo python3 -c 'import re, sys
p = sys.argv[1]; d = open(p, "rb").read(); pre = "systemd-boot ".encode("utf-16-le")
v = re.search(re.escape(pre) + rb"((?:[\x20-\x7e]\x00)+)\x00\x00", d).group(1)
open(p, "wb").write(d.replace(pre + v, pre + ("W" * (len(v) // 2)).encode("utf-16-le")))' /mnt/w/EFI/Microsoft/Boot/bootmgfw.efi \
        && echo "stand-in Windows loader marked"
else printf 'MZ' | sudo tee /mnt/w/EFI/Microsoft/Boot/bootmgfw.efi /mnt/w/EFI/Boot/bootx64.efi >/dev/null; fi
head -c 24576 /dev/urandom | sudo tee /mnt/w/EFI/Microsoft/Boot/BCD >/dev/null
head -c 8192 /dev/urandom | sudo tee /mnt/w/EFI/Microsoft/Recovery/BCD >/dev/null
(cd /mnt/w && sudo find EFI -type f -exec sha256sum {} + | sort -k2) > /tmp/esp-before
sudo umount /mnt/w
# Known bytes where an installer that got it wrong would hit first: the start and end of C: and the recovery.
c_sectors=$(sudo blockdev --getsz "$(p 3)")
sudo dd if=/dev/urandom of="$(p 3)" bs=1M seek=64 count=64 status=none conv=fsync
sudo dd if=/dev/urandom of="$(p 3)" bs=512 seek=$(( c_sectors - 131072 )) count=131072 status=none conv=fsync
sudo dd if=/dev/urandom of="$(p 4)" bs=1M seek=32 count=32 status=none conv=fsync
sums() {
    sudo dd if="$(p 3)" bs=1M count=128 status=none | sha256sum | cut -c1-16
    sudo dd if="$(p 3)" bs=512 skip=$(( c_sectors - 131072 )) status=none | sha256sum | cut -c1-16
    sudo dd if="$(p 4)" bs=1M status=none | sha256sum | cut -c1-16
    sudo dd if="$(p 2)" bs=1M status=none | sha256sum | cut -c1-16
}
sums > /tmp/win-before
sudo sfdisk -d "$disk" | grep -E '^/dev' > /tmp/table-before
cat /tmp/table-before
sudo sfdisk -F "$disk" | tail -n 3
lsblk -pno NAME,SIZE,FSTYPE,PARTTYPENAME "$disk"

h "what hwcheck says about it"
saintctl hwcheck 2>&1 | sed -n '/Disks/,/^$/p' | head -n 20

h "saint-install --auto MODE=free"
A=/tmp/saint-answers
curl -fsS http://10.0.2.2:8765/answers.txt -o "$A" || { echo "no answers file"; finish; }
chmod 600 "$A"
sed -i -e '/^MODE=/d' -e '/^CONFIRM=/d' -e '/^HOSTNAME=/d' "$A"
printf '%s\n' "DISK=$disk" "MODE=free" "HOSTNAME=saint-dual" >> "$A"
start=$(date +%s)
sudo saint-install --auto "$A"; rc=$?
echo "saint-install exit: $rc after $(( $(date +%s) - start )) s"
pw="$(sed -n 's/^PASSWORD=//p' "$A")"
sudo cat /var/log/saint-install.log > /tmp/dual-log.raw
[ -n "$pw" ] && grep -qF -- "$pw" /tmp/dual-log.raw && echo "LEAK: the password is in the install log"
awk -v pw="$pw" 'pw != "" { while ((i = index($0, pw)) > 0) $0 = substr($0, 1, i - 1) "<password>" substr($0, i + length(pw)) } { print }' \
    /tmp/dual-log.raw > /tmp/dual-log.txt
rm -f "$A" /tmp/dual-log.raw; unset pw
up /tmp/dual-log.txt dualboot-log.txt
ok install-succeeds '[ $rc = 0 ]'
[ $rc = 0 ] || { tail -n 20 /tmp/dual-log.txt; finish; }

h "Windows untouched?"
sudo sfdisk -d "$disk" | grep -E '^/dev' > /tmp/table-after
cat /tmp/table-after
lsblk -pno NAME,SIZE,FSTYPE,PARTTYPENAME,PARTLABEL "$disk"
for i in 1 2 3 4; do
    dev="$(p $i)"
    ok "partition-$i-entry-unchanged" '[ -n "$(grep "^$dev " /tmp/table-before)" ] && [ "$(grep "^$dev " /tmp/table-before)" = "$(grep "^$dev " /tmp/table-after)" ]'
done
sums > /tmp/win-after
paste /tmp/win-before /tmp/win-after
ok windows-bytes-unchanged 'cmp -s /tmp/win-before /tmp/win-after'
ok two-new-partitions '[ "$(grep -c "^/dev" /tmp/table-after)" = 6 ]'
ok new-ones-in-the-gap 'grep -q "type=BC13C2FF-59E6-4262-A352-B275FD6F7172" /tmp/table-after && grep -q "type=4F68BCE3-E8CD-4DB1-96E7-FBCAF984B709" /tmp/table-after'
sudo mount "$(p 1)" /mnt/w
(cd /mnt/w && sudo find EFI -type f -exec sha256sum {} + | sort -k2) > /tmp/esp-after
ok windows-boot-files-unchanged '[ -z "$(comm -23 /tmp/esp-before /tmp/esp-after)" ]'
echo "EFI partition now:"; (cd /mnt/w && sudo find . -maxdepth 3 | sort); df -h /mnt/w | tail -n 1
ok systemd-boot-on-esp '[ -f /mnt/w/EFI/systemd/systemd-bootx64.efi ]'
sudo cat /mnt/w/loader/loader.conf 2>&1
xb="$(lsblk -lnpo NAME,PARTTYPE "$disk" | awk 'toupper($2) == "BC13C2FF-59E6-4262-A352-B275FD6F7172" { print $1 }')"
sudo mkdir -p /mnt/x && sudo mount "$xb" /mnt/x
echo "boot partition:"; sudo find /mnt/x -maxdepth 4 | sort | head -n 20
list="$(sudo bootctl --esp-path=/mnt/w --boot-path=/mnt/x list --no-pager 2>&1)"
echo "$list" | grep -E 'title|id:|source' | head -n 12
# systemd-boot adds Windows (auto-windows) itself at each start, when Windows' loader is on the EFI partition it
# starts from; bootctl shows that entry only once this loader has run (installed-test.sh dualboot checks it there).
ok windows-loader-beside-systemd-boot 'sudo test -f /mnt/w/EFI/Microsoft/Boot/bootmgfw.efi && sudo test -f /mnt/w/EFI/systemd/systemd-bootx64.efi'
ok auto-windows-not-switched-off '! sudo grep -qE "^(auto-entries|auto-windows)[[:space:]]+(no|0|false|off)" /mnt/w/loader/loader.conf'
ok saintos-in-boot-menu 'grep -qiE "aerynos|saintos" <<< "$list"'
sudo umount /mnt/x /mnt/w
efibootmgr 2>/dev/null | head -n 8

finish off
