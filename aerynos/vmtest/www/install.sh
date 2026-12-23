#!/bin/bash
# SaintOS unattended install test, run in the live session:  curl -s 10.0.2.2:8765/install.sh | bash
# Newest files over the live ISO, saint-install --auto onto the empty disk (with an SSH key for the tests that
# follow), the same newest files onto the installed system, then power off.
OUT=~/saint-install-test.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }
up() { curl -s -T "$1" "http://10.0.2.2:8765/results/$2" >/dev/null; }
finish() { up "$OUT" install.txt; sleep 2; [ "${1:-}" = off ] && sudo systemctl poweroff; exit 0; }

curl -fsS http://10.0.2.2:8765/overlay.sh | bash >/dev/null 2>&1
echo "overlay: $(tail -n 1 ~/saint-overlay.txt 2>/dev/null)"
grep -q SSH_KEY /usr/bin/saint-install && echo "saint-install knows SSH_KEY" || { echo "old saint-install"; finish; }

h "disks"
lsblk -dpno NAME,SIZE,TYPE,TRAN,RM
disk=""
for d in $(lsblk -dpno NAME,TYPE,RM | awk '$2 == "disk" && $3 == "0" && $1 !~ /zram/ { print $1 }'); do
    [ -z "$(lsblk -no PARTTYPE "$d" | tr -d ' \n')" ] && { disk="$d"; break; }
done
echo "empty disk: ${disk:-none}"
[ -n "$disk" ] || finish

h "answers (password not shown)"
A=/tmp/saint-answers
curl -fsS http://10.0.2.2:8765/answers.txt -o "$A" || { echo "no answers file"; finish; }
chmod 600 "$A"; echo "DISK=$disk" >> "$A"
grep -v '^PASSWORD=' "$A" | sed 's/^\(SSH_KEY=.\{24\}\).*/\1.../'

h "install"
start=$(date +%s)
sudo saint-install --auto "$A"; rc=$?
echo "saint-install exit: $rc after $(( $(date +%s) - start )) s"
pw="$(sed -n 's/^PASSWORD=//p' "$A")"
sudo cat /var/log/saint-install.log > /tmp/install-log.raw
# The log must never hold the password; check, then upload it with any copy blanked out.
if [ -n "$pw" ] && grep -qF -- "$pw" /tmp/install-log.raw; then echo "LEAK: the password is in the install log"
else echo "install log: no password in it"; fi
awk -v pw="$pw" 'pw != "" { while ((i = index($0, pw)) > 0) $0 = substr($0, 1, i - 1) "<password>" substr($0, i + length(pw)) } { print }' \
    /tmp/install-log.raw > /tmp/install-log.txt
rm -f "$A" /tmp/install-log.raw; unset pw
up /tmp/install-log.txt install-log.txt
tail -n 15 /tmp/install-log.txt
[ "$rc" = 0 ] || finish

h "what was written"
lsblk -pno NAME,SIZE,FSTYPE,PARTTYPENAME,PARTLABEL "$disk"
root="$(lsblk -lnpo NAME,FSTYPE "$disk" | awk '$2 ~ /^(xfs|ext4|btrfs)$/ { print $1 }' | head -n 1)"
echo "root: $root"
sudo mkdir -p /mnt/t && sudo mount "$root" /mnt/t || finish
sudo mount "${disk}1" /mnt/t/efi 2>/dev/null; sudo mount "${disk}2" /mnt/t/boot 2>/dev/null
sudo ls /mnt/t/efi/EFI /mnt/t/efi/loader /mnt/t/boot/loader/entries 2>&1
sudo cat /mnt/t/efi/loader/loader.conf 2>&1
sudo cat /mnt/t/etc/fstab
echo "hostname: $(cat /mnt/t/etc/hostname)"; ls -l /mnt/t/etc/localtime
sudo ls -la /mnt/t/home/*/.ssh/ 2>&1 | head
ls /mnt/t/etc/systemd/system/multi-user.target.wants/ | tr '\n' ' '; echo
ls /mnt/t/etc/saintos/firewall.d/
ls /mnt/t/usr/lib/systemd/system/sshd.service && echo "sshd installed"
echo "presets trigger: $(sudo ls /mnt/t/var/lib/moss/triggers/presets 2>/dev/null | wc -l) units noted as met; greetd: $(sudo test -e /mnt/t/var/lib/moss/triggers/presets/system-greetd.service && echo noted || echo NOT noted)"
sudo cat /mnt/t/etc/systemd/system-preset/20-saintos-install.preset 2>/dev/null || echo "no SSH preset"
sudo moss -D /mnt/t state list 2>&1 | tail -n 6
efibootmgr 2>/dev/null | head -n 8

h "newest files onto the installed system too"
T=/tmp/saintos-overlay.tar.gz
# Only with an overlay (vmtest/prepare.sh overlay). Without one the test is of the ISO exactly as built: nothing
# below makes up for what it lacks.
if [ -s "$T" ]; then
    # Not the files saint-install writes or removes for the installed system (the login, the live session's sudo rule):
    # the overlay holds the live ISO's versions.
    KEEP=(--exclude=etc/greetd/config.toml --exclude=etc/sudoers.d/live)
    sudo tar -xzf "$T" -C /mnt/t --no-same-owner --no-overwrite-dir "${KEEP[@]}" && echo "extracted $(tar -tzf "$T" | grep -vc '/$') files (less the installer's own)"
    # The user was made from this older ISO's /etc/skel: give the home the newest dotfiles, as the full ISO would.
    home="$(sudo find /mnt/t/home -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    if [ -n "$home" ]; then
        owner="$(sudo stat -c %u:%g "$home")"
        sudo cp -a /mnt/t/etc/skel/.config/. "$home/.config/" && sudo chown -R "$owner" "$home/.config" && echo "home dotfiles refreshed from the new skel"
    fi
    tar -tzf "$T" | grep -v '/$' | grep -E '^(usr/bin/|usr/libexec/saintos/|usr/lib/systemd/user-environment-generators/)' |
        sed 's|^|/mnt/t/|' | xargs -r sudo chmod 0755
    sudo ln -sf saintctl /mnt/t/usr/bin/saint
    # What the full ISO's systemctl preset-all switches on, for the units this older ISO didn't have yet.
    if [ -x /mnt/t/usr/bin/nft ] || [ -x /mnt/t/usr/sbin/nft ]; then sudo systemctl --root=/mnt/t enable saintos-firewall.service 2>&1 | tail -n 2
    else echo "no nft in this image: the firewall stays off (the full ISO has nftables)"; fi
    sudo systemctl --root=/mnt/t --global enable saintos-config.path 2>&1 | tail -n 2
else
    echo "no overlay: the installed system is the ISO as built"
fi
grep -q 'user = "live"' /mnt/t/etc/greetd/config.toml && echo "FAIL greetd still logs in the live user" || echo "greetd: the installer's login kept"
[ -e /mnt/t/etc/sudoers.d/live ] && echo "FAIL the live sudo rule is back" || echo "no live sudo rule"
echo "enabled at install: $(sudo systemctl --root=/mnt/t is-enabled saintos-firewall.service greetd.service sshd.service 2>&1 | tr '\n' ' ')"
sync; sudo umount -R /mnt/t && echo "unmounted"

h "done: powering off"
finish off
