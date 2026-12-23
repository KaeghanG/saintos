#!/bin/bash
# saintctl windows against a fake Windows drive: Steam libraries in C:\Program Files (x86)\Steam and D:\SteamLibrary,
# the games list, copying (one, several, all, already there, Steam running, not enough room, a bad manifest), and the
# partition list from a stand-in lsblk (BitLocker locked and unlocked, USB disks left out).
set -u
. "$(dirname "$0")/lib.sh"
for c in rsync python3; do command -v "$c" >/dev/null || skip "no $c"; done

W="$T/cmd-windows"
copy_tool "$ROOTFS/usr/libexec/saintos/cmd/windows" "$W" -e "s|/usr/libexec/saintos/lib.sh|$ROOTFS/usr/libexec/saintos/lib.sh|"
C="$T/mnt/C" D="$T/mnt/D" L="$T/home/.local/share/Steam/steamapps"
mkdir -p "$T/bin" "$L/common"
export SAINTOS_WINDOWS_ROOTS="$C:$D" SAINTOS_STEAM_LIB="$L" PATH="$T/bin:$PATH"
printf '#!/bin/sh\n[ -e "%s/steam-running" ] && [ "$2" = steam ] && exit 0\nexit 1\n' "$T" > "$T/bin/pgrep"; chmod +x "$T/bin/pgrep"

same() { [ "$(sha256sum < "$1")" = "$(sha256sum < "$2")" ]; }
game() {   # LIBRARY ID NAME DIR KB
    local lib="$1/steamapps"
    mkdir -p "$lib/common/$4"
    head -c $(( $5 * 1024 )) /dev/urandom > "$lib/common/$4/game.exe"
    mkdir -p "$lib/common/$4/data"; echo "$3" > "$lib/common/$4/data/info.txt"
    printf '"AppState"\n{\n\t"appid"\t\t"%s"\n\t"Universe"\t\t"1"\n\t"name"\t\t"%s"\n\t"StateFlags"\t\t"4"\n\t"installdir"\t\t"%s"\n\t"SizeOnDisk"\t\t"%s"\n}\n' \
        "$2" "$3" "$4" $(( $5 * 1024 )) > "$lib/appmanifest_$2.acf"
}
game "$C/Program Files (x86)/Steam" 1091500 "Cyberpunk 2077" "Cyberpunk 2077" 300
game "$C/Program Files (x86)/Steam" 228980 "Steamworks Common Redistributables" "Steamworks Shared" 10
game "$D/SteamLibrary" 1245620 "ELDEN RING" "ELDEN RING" 200
game "$D/SteamLibrary" 413150 "Stardew Valley" "Stardew Valley" 50
game "$D/SteamLibrary" 666 "Broken | Name" "../escape" 1
mkdir -p "$C/Windows/System32" "$C/Users/Public"

echo "== the games on the Windows drive"
out="$("$W" games)"; echo "$out"
ok lists-both-libraries 'grep -q "^1091500 .*Cyberpunk 2077" <<< "$out" && grep -q "^1245620 .*ELDEN RING" <<< "$out"'
ok sorted-by-name '[ "$(grep -E "^[0-9]" <<< "$out" | awk "{ print \$1 }" | tr "\n" " ")" = "666 1091500 1245620 413150 " ]'
ok hides-redistributables '! grep -q 228980 <<< "$out"'
ok none-in-saintos-yet '[ "$(grep -c " no$" <<< "$out")" = 4 ]'
out="$("$W" status 2>&1)"
ok status-shows-libraries 'grep -q "Program Files (x86)/Steam/steamapps" <<< "$out" && grep -q "SteamLibrary/steamapps" <<< "$out"'

echo "== copy one"
out="$("$W" copy 413150 2>&1)"; echo "$out" | tail -n 3
ok copied-files 'same "$D/SteamLibrary/steamapps/common/Stardew Valley/game.exe" "$L/common/Stardew Valley/game.exe" && [ -f "$L/common/Stardew Valley/data/info.txt" ]'
ok copied-manifest 'same "$D/SteamLibrary/steamapps/appmanifest_413150.acf" "$L/appmanifest_413150.acf"'
ok no-leftover-temp '[ ! -e "$L/common/Stardew Valley.saintos-copy" ]'
ok windows-side-untouched '[ -f "$D/SteamLibrary/steamapps/common/Stardew Valley/game.exe" ]'
out="$("$W" games)"
ok now-shows-yes 'grep -q "^413150 .* yes$" <<< "$out"'

echo "== copy again: skipped"
out="$("$W" copy 413150 2>&1)"; echo "$out"
ok second-copy-skips 'grep -q "skip: Stardew Valley" <<< "$out" && grep -q "Nothing to copy" <<< "$out"'

echo "== Steam running: refused"
touch "$T/steam-running"
out="$("$W" copy 1245620 2>&1)"; rc=$?; echo "$out"
ok refuses-while-steam-runs '[ $rc != 0 ] && grep -q "quit Steam" <<< "$out" && [ ! -e "$L/appmanifest_1245620.acf" ]'
rm -f "$T/steam-running"

echo "== a bad ID, a game not on the drive, a manifest pointing outside"
out="$("$W" copy abc 2>&1)"; rc=$?
ok rejects-non-number '[ $rc != 0 ] && grep -q "isn.t a game ID" <<< "$out"'
out="$("$W" copy 999999 2>&1)"; rc=$?
ok rejects-unknown-game '[ $rc != 0 ] && grep -q "isn.t in the Windows Steam libraries" <<< "$out"'
out="$("$W" copy 666 2>&1)"; echo "$out"
ok refuses-path-escape 'grep -q "skip: Broken / Name" <<< "$out" && [ ! -e "$L/escape" ] && [ ! -e "$L/../escape" ]'

echo "== not enough room"
printf '#!/bin/sh\necho Avail; echo 1000\n' > "$T/bin/df"; chmod +x "$T/bin/df"
out="$("$W" copy 1091500 2>&1)"; rc=$?; echo "$out"
ok refuses-when-full '[ $rc != 0 ] && grep -q "free" <<< "$out" && [ ! -e "$L/appmanifest_1091500.acf" ]'
rm -f "$T/bin/df"

echo "== copy all"
out="$("$W" copy all 2>&1)"; echo "$out" | grep -E "Copying|copied|skip"
ok all-copies-the-rest '[ -f "$L/appmanifest_1091500.acf" ] && [ -f "$L/appmanifest_1245620.acf" ] && [ -f "$L/common/ELDEN RING/game.exe" ]'
ok all-skips-redistributables '[ ! -e "$L/appmanifest_228980.acf" ]'
ok all-reports-copied '[ "$(grep -c " copied$" <<< "$out")" = 2 ]'

echo "== no Steam library in SaintOS yet"
out="$(SAINTOS_STEAM_LIB="$T/nowhere" "$W" copy 1091500 2>&1)"; rc=$?
ok asks-to-start-steam-once '[ $rc != 0 ] && grep -q "start Steam once" <<< "$out"'

echo "== no Windows drive open"
out="$(SAINTOS_WINDOWS_ROOTS="$T/empty" "$W" games 2>&1)"; rc=$?
ok says-open-first '[ $rc != 0 ] && grep -q "saintctl windows open" <<< "$out"'

echo "== partitions (stand-in lsblk)"
unset SAINTOS_WINDOWS_ROOTS
cat > "$T/bin/lsblk" <<'EOF'
#!/bin/sh
case "$*" in
*-Pbno*) cat <<'L'
NAME="nvme0n1" TYPE="disk" FSTYPE="" SIZE="2000398934016" LABEL="" MOUNTPOINTS="" RM="0" TRAN="nvme" PARTTYPE=""
NAME="nvme0n1p1" TYPE="part" FSTYPE="vfat" SIZE="104857600" LABEL="SYSTEM" MOUNTPOINTS="" RM="0" TRAN="nvme" PARTTYPE="c12a7328-f81f-11d2-ba4b-00a0c93ec93b"
NAME="nvme0n1p3" TYPE="part" FSTYPE="BitLocker" SIZE="1500000000000" LABEL="" MOUNTPOINTS="" RM="0" TRAN="nvme" PARTTYPE="ebd0a0a2-b9e5-4433-87c0-68b6b72699c7"
NAME="nvme0n1p4" TYPE="part" FSTYPE="ntfs" SIZE="681574400" LABEL="Recovery" MOUNTPOINTS="" RM="0" TRAN="nvme" PARTTYPE="de94bba4-06d1-4d40-a16a-bfd50179d6ac"
NAME="sdb1" TYPE="part" FSTYPE="ntfs" SIZE="64000000000" LABEL="USBSTICK" MOUNTPOINTS="" RM="1" TRAN="usb" PARTTYPE="ebd0a0a2-b9e5-4433-87c0-68b6b72699c7"
L
    [ -e "$LSBLK_UNLOCKED" ] && echo 'NAME="dm-0" TYPE="crypt" FSTYPE="ntfs" SIZE="1499999000000" LABEL="Windows" MOUNTPOINTS="/run/media/me/Windows\x0a/mnt/other" RM="0" TRAN="" PARTTYPE=""' ;;
*NAME,TYPE*) [ -e "$LSBLK_UNLOCKED" ] && printf '%s\n' "/dev/nvme0n1p3 part" "/dev/dm-0 crypt" || echo "/dev/nvme0n1p3 part" ;;
esac
EOF
chmod +x "$T/bin/lsblk"
export LSBLK_UNLOCKED="$T/unlocked"
out="$("$W" status 2>&1)"; echo "$out"
ok lists-bitlocker-locked 'grep -q "nvme0n1p3 .*BitLocker-encrypted" <<< "$out" && grep -q "locked: saintctl windows open" <<< "$out"'
ok leaves-out-recovery '! grep -q nvme0n1p4 <<< "$out"'
ok leaves-out-usb '! grep -q sdb1 <<< "$out"'
ok leaves-out-efi '! grep -q nvme0n1p1 <<< "$out"'
touch "$T/unlocked"
out="$("$W" status 2>&1)"; echo "$out"
ok bitlocker-unlocked 'grep -q "unlocked as /dev/dm-0" <<< "$out"'
ok unlocked-open-first-mountpoint 'grep -q "open at /run/media/me/Windows, /mnt/other" <<< "$out"'

echo "== restart into Windows (the boot menu from a stand-in LoaderEntries variable, a stand-in systemctl)"
export SAINTOS_EFIVARS="$T/efivars"
printf '#!/bin/sh\necho "systemctl $*" > "%s/systemctl-called"\n' "$T" > "$T/bin/systemctl"; chmod +x "$T/bin/systemctl"
out="$("$W" restart 2>&1)"; rc=$?; echo "$out"
ok restart-without-loader-info '[ $rc != 0 ] && grep -q "start through systemd-boot" <<< "$out" && [ ! -e "$T/systemctl-called" ]'
efivar LoaderEntries aerynos-7.3.10-83.stable-3.conf auto-reboot-to-firmware-setup
out="$("$W" restart 2>&1)"; rc=$?; echo "$out"
ok restart-refused-without-windows '[ $rc != 0 ] && grep -q "Windows isn.t in the boot menu" <<< "$out" && [ ! -e "$T/systemctl-called" ]'
ok status-quiet-without-windows '! "$W" status 2>&1 | grep -q "boot menu"'
efivar LoaderEntries aerynos-7.3.10-83.stable-3.conf auto-windows auto-reboot-to-firmware-setup
out="$("$W" restart --check 2>&1)"; rc=$?; echo "$out"
ok restart-check-only-checks '[ $rc = 0 ] && grep -q "Windows is in the boot menu" <<< "$out" && [ ! -e "$T/systemctl-called" ]'
ok restart-bad-option '! "$W" restart --now >/dev/null 2>&1 && [ ! -e "$T/systemctl-called" ]'
ok status-tells-about-restart '"$W" status 2>&1 | grep -q "saintctl windows restart starts it once"'
out="$("$W" restart 2>&1)"; rc=$?; echo "$out (exit $rc)"
ok restart-boots-windows-once '[ $rc = 0 ] && [ "$(cat "$T/systemctl-called")" = "systemctl reboot --boot-loader-entry=auto-windows" ]'
ok restart-bitlocker-key-hint 'grep -q "aka.ms/myrecoverykey" <<< "$out"'

finish
