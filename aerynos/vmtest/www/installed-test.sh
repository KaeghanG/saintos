#!/bin/bash
# SaintOS installed-system test, over SSH from the host:
#   scp installed-test.sh vm:  then  ssh vm 'bash installed-test.sh PART'  with the user's password on stdin (sudo)
# PART: health (boot, services, every saintctl command), update (a real update from a test channel the host serves,
# that it never goes backwards, then rollback), after-reboot (the updated system boots and is healthy), dualboot
# (installed next to Windows: Windows in the boot menu, then restarts into it once), after-windows (that restart went
# through Windows' loader, and SaintOS came back by default).
# Results: ~/saint-installed-PART.txt, uploaded to the host's results folder.
PART="${1:-health}"
IFS= read -r PW
# Over SSH there is no terminal, so sudo (sudo-rs on aerynOS) keys "recently authenticated" to the parent process:
# subshells and saintctl's own sudo calls would be asked again, and fail. For the test only: no password for this
# user (a sudoers drop-in, checked before it counts and removed when the test ends).
DROPIN=/etc/sudoers.d/zz-saintos-vmtest
printf '%s\n' "$PW" | sudo -S -p "" sh -c "echo '$(id -un) ALL=(ALL:ALL) NOPASSWD: ALL' > $DROPIN.new && chmod 0440 $DROPIN.new && visudo -cqf $DROPIN.new && mv -f $DROPIN.new $DROPIN || { rm -f $DROPIN.new; exit 1; }" \
    || { echo "sudo with the given password failed"; exit 1; }
unset PW
trap 'sudo -n rm -f $DROPIN' EXIT
# Test VMs only, and kept: the journal goes to disk every 2 s instead of every 5 minutes, so a boot or shutdown that
# hangs (and gets power-cycled) leaves its last lines behind.
JSYNC=/etc/systemd/journald.conf.d/zz-vmtest-sync.conf
if [ ! -s "$JSYNC" ]; then
    sudo -n sh -c "mkdir -p ${JSYNC%/*} && printf '[Journal]\nSyncIntervalSec=2s\n' > $JSYNC" && sudo -n systemctl restart systemd-journald
fi
export XDG_RUNTIME_DIR="/run/user/$(id -u)" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
OUT=~/saint-installed-$PART.txt
exec > >(tee "$OUT") 2>&1 < /dev/null
P=0 F=0
h() { echo; echo "=== $*"; }
ok() { local n="$1"; shift; if eval "$@" >/dev/null 2>&1; then echo "PASS $n"; P=$((P + 1)); else echo "FAIL $n   ($*)"; F=$((F + 1)); fi; }
kv() { sed -n "s/^$2=//p" <<< "$1" | head -n 1; }
HOST=http://10.0.2.2:8765
# The channel the update tests follow: the host's test repository, or another URL pattern (%s = channel), such as
# the real one on GitHub: https://github.com/KaeghanG/saintos/releases/download/repo-%s
REPO="${2:-$HOST/repo-%s}"
repo_url() { printf '%s\n' "$REPO" | sed "s/%s/$1/"; }
# Services that must stay as the installer left them through updates (moss's presets trigger once undid them all).
enabled() { [ "$(systemctl ${2:+$2} is-enabled "$1" 2>/dev/null)" = enabled ]; }
units_as_installed() {
    ok greetd-enabled "enabled greetd.service"
    ok sshd-enabled "enabled sshd.service"
    ok kmscon-not-on-tty1 "! enabled kmsconvt@tty1.service"
    ok update-check-timer-enabled "enabled saintos-update-check.timer"
    ok light-timer-enabled "enabled saintos-light.timer --global"
    ok config-path-enabled "enabled saintos-config.path --global"
    ok polkit-agent-enabled "enabled hyprpolkitagent.service --global"
    if command -v nft >/dev/null; then
        ok firewall-enabled "enabled saintos-firewall.service"
        ok firewall-running "systemctl is-active -q saintos-firewall.service"
    fi
}
done_() { echo; echo "installed-$PART: $P passed, $F failed"; sleep 1; curl -s -T "$OUT" "$HOST/results/installed-$PART.txt" >/dev/null; }

health() {
    h "boot"
    uname -r; cat /etc/os-release | grep -E '^(NAME|VERSION_ID|BUILD_ID)='
    cat /usr/share/saintos/build-info 2>/dev/null || echo "(no build-info: an image from before it existed)"
    systemd-analyze 2>&1 | head -n 1
    systemd-analyze blame 2>/dev/null | head -n 8
    echo "system: $(systemctl is-system-running 2>&1)"
    systemctl --failed --no-legend --plain
    ok no-failed-system-units '[ -z "$(systemctl --failed --no-legend --plain)" ]'
    # Installs from before saint-install set fsck pass 2 for them skip this (their fstab says pass 0).
    if awk '$2 == "/efi" && $6 == 2 { f = 1 } END { exit !f }' /etc/fstab; then
        ok boot-partitions-checked-by-fsck "awk '(\$2 == \"/efi\" || \$2 == \"/boot\") && \$6 != 2 { bad = 1 } END { exit bad }' /etc/fstab"
        ok boot-partitions-clean "[ -z \"\$(sudo -n journalctl -b -k -q --no-pager -g 'FAT-fs .*not properly unmounted' 2>/dev/null)\" ]"
    fi
    echo "user: $(systemctl --user is-system-running 2>&1)"
    systemctl --user --failed --no-legend --plain
    ok no-failed-user-units '[ -z "$(systemctl --user --failed --no-legend --plain)" ]'
    echo "kernel errors this boot: $(sudo journalctl -b -k -p err --no-pager -q | wc -l)"
    sudo journalctl -b -p err --no-pager -q | cut -c1-200 | sort | uniq -c | sort -rn | head -n 15
    findmnt -no SOURCE,FSTYPE,OPTIONS / /efi /boot
    ok root-is-xfs '[ "$(findmnt -no FSTYPE /)" = xfs ]'
    ok esp-mounted 'findmnt /efi'
    ok xbootldr-mounted 'findmnt /boot'
    swapon --show; zramctl 2>/dev/null
    sudo bootctl status --no-pager 2>/dev/null | grep -E 'Firmware:|Secure Boot|Product:|Current Boot Loader|Default Boot Loader' -A0
    sudo bootctl list --no-pager 2>/dev/null | grep -E 'title|id:|version|default' | head -n 12
    echo "hostname: $(cat /proc/sys/kernel/hostname)  tz: $(timedatectl show -p Timezone --value)  user: $(id -nG)"
    ok hostname-set '[ "$(cat /proc/sys/kernel/hostname)" = saint-vm ]'
    ok timezone-set '[ "$(timedatectl show -p Timezone --value)" = America/Chicago ]'
    ok user-in-wheel 'id -nG | grep -qw wheel'
    ok sshd-running 'systemctl is-active sshd'
    ok presets-trigger-records "[ -e /var/lib/moss/triggers/presets/system-greetd.service ] && [ -e /var/lib/moss/triggers/presets/user-saintos-light.timer ]"
    units_as_installed

    h "desktop session (LOGIN=lock: the desktop starts, locked)"
    ps -u "$(id -u)" -o comm= | sort | uniq -c | sort -rn | head -n 25
    ok niri-running 'pgrep -u "$(id -u)" -x niri'
    ok waybar-running 'pgrep -u "$(id -u)" -x waybar'
    ok locked-at-login 'pgrep -u "$(id -u)" -f "hyprlock|swaylock|saint-lock|gtklock"'
    loginctl list-sessions --no-legend
    niri validate 2>&1 | tail -n 2
    ok niri-config-valid 'niri validate'
    for f in /etc/skel/.config/niri/config.kdl; do [ -f "$f" ] && ok skel-niri-config-valid "niri validate -c $f"; done

    h "every saintctl command answers --help"
    for c in /usr/libexec/saintos/cmd/*; do
        n="$(basename "$c")"
        out="$(timeout 20 saintctl "$n" --help 2>&1)"; rc=$?
        if [ $rc = 0 ] && [ -n "$out" ]; then P=$((P + 1)); else echo "FAIL help-$n (exit $rc): $(head -n 2 <<< "$out")"; F=$((F + 1)); fi
    done
    echo "checked $(ls /usr/libexec/saintos/cmd | wc -l) commands"

    h "read-only commands on the real system"
    for c in "update status" "updates" "firewall" "kernel" "guard" "gpu" "battery" "io" "divine" "why" "config" "apps" "ai" "audio" "omega" "shaders" "replay" "controller"; do
        out="$(timeout 60 saintctl $c 2>&1)"; rc=$?
        echo "--- saintctl $c (exit $rc)"; head -n 8 <<< "$out" | cut -c1-160
    done

    h "firewall"
    if command -v nft >/dev/null; then
        ok firewall-active 'systemctl is-active -q saintos-firewall.service'
        ok firewall-table-loaded 'sudo nft list table inet saintos'
        ok firewall-lets-ssh-in '[ -e /etc/saintos/firewall.d/ssh.nft ]'   # the install was asked for SSH (SSH_KEY)
        ok firewall-allow-preset 'sudo saintctl firewall allow localsend && sudo nft list chain inet saintos allow | grep -q 53317'
        ok firewall-deny-preset 'sudo saintctl firewall deny localsend && ! sudo nft list chain inet saintos allow | grep -q 53317'
        sudo nft list chain inet saintos allow 2>&1 | head -n 20
    else
        echo "no nft in this image: no firewall"
    fi

    h "hardware check"
    saintctl hwcheck --save ~/hwcheck-installed.txt; echo "hwcheck exit: $?"
    curl -s -T ~/hwcheck-installed.txt "$HOST/results/hwcheck-installed.txt" >/dev/null

    h "moss"
    moss state list 2>&1 | tail -n 5
    moss repo list 2>&1
    moss pkg list --installed 2>/dev/null | grep -E '^ *(saintos|linux|nvidia|niri|gjallarhorn|openssh)' | cut -c1-100
}

update() {
    h "before"
    before_state="$(moss state get-active 2>/dev/null | tr -dc 0-9)"
    before_pkg="$(moss pkg list --installed 2>/dev/null | grep -E '^ *saintos-desktop ' | tr -s ' ')"
    echo "state #$before_state, $before_pkg"
    cat /usr/share/saintos/build-info 2>/dev/null || echo "(no build-info yet)"

    h "point the channel at the host's test repository"
    printf '%s\n' "CHANNEL=testing" "REPO_URL=$REPO" | sudo tee /etc/saintos/update.conf
    chk="$(/usr/libexec/saintos/update-channel check)"; echo "$chk"
    want="$(curl -fsSL "$(repo_url testing)/latest.txt" | sed -n 's/^RELEASE=//p')"
    # ACTION=add the first time; none when an earlier run already added the online repository (REPO=on)
    ok channel-sees-newer '[ "$(kv "$chk" STATE)" = newer ] && { [ "$(kv "$chk" ACTION)" = add ] || { [ "$(kv "$chk" ACTION)" = none ] && [ "$(kv "$chk" REPO)" = on ]; }; }'
    saintctl update status
    saintctl update --check 2>&1 | head -n 20

    h "saintctl update"
    start=$(date +%s)
    saintctl update --yes --no-flatpak --no-firmware 2>&1 | grep -vE '^\s*$|Fetching|Downloading|Blitting|Unpacking|Verifying' | tail -n 40
    echo "update took $(( $(date +%s) - start )) s"
    after_state="$(moss state get-active 2>/dev/null | tr -dc 0-9)"
    echo "state #$before_state -> #$after_state"
    cat /usr/share/saintos/build-info 2>/dev/null
    ok new-state '[ "$after_state" != "$before_state" ]'
    ok build-is-the-channels '[ "$(sed -n "s/^RELEASE=//p" /usr/share/saintos/build-info)" = "$want" ]'
    ok online-repo-added 'moss repo list | grep -q saintos-online'
    chk="$(/usr/libexec/saintos/update-channel check)"
    ok now-up-to-date '[ "$(kv "$chk" STATE)" = same ]'
    ok update-channel-tool-installed '[ -x /usr/libexec/saintos/update-channel ]'
    h "services after the update: as the installer left them"
    units_as_installed
    sudo bootctl list --no-pager 2>/dev/null | grep -E 'title|version' | head -n 6

    h "the channel disappears: SaintOS must not go back to the ISO's older build"
    printf '%s\n' "CHANNEL=testing" "REPO_URL=$HOST/gone-%s" | sudo tee /etc/saintos/update.conf >/dev/null
    chk="$(/usr/libexec/saintos/update-channel check)"; echo "$chk" | grep -E '^(STATE|ACTION|REPO|KEPT_URI)='
    ok kept-when-unpublished '[ "$(kv "$chk" REPO)" = kept ]'
    sudo /usr/libexec/saintos/update-channel apply | grep -E '^(REPO|ACTION)='
    sudo moss -y sync -u 2>&1 | tail -n 3
    ok no-downgrade-after-sync '[ "$(sed -n "s/^RELEASE=//p" /usr/share/saintos/build-info)" = "$want" ]'
    saintctl update channel off; rc=$?
    ok channel-off-refused '[ $rc != 0 ]'
    ok still-testing 'grep -qx CHANNEL=testing /etc/saintos/update.conf'
    printf '%s\n' "CHANNEL=testing" "REPO_URL=$REPO" | sudo tee /etc/saintos/update.conf >/dev/null
    chk="$(/usr/libexec/saintos/update-channel check)"
    ok back-to-same '[ "$(kv "$chk" STATE)" = same ]'

    h "rollback and forward again"
    upd_state="$(moss state get-active 2>/dev/null | tr -dc 0-9)"
    saintctl rollback list | tail -n 5
    echo y | saintctl rollback to "$before_state"
    ok rolled-back '[ "$(moss state get-active | tr -dc 0-9)" = "$before_state" ]'
    ok build-info-back '[ "$(sed -n "s/^RELEASE=//p" /usr/share/saintos/build-info 2>/dev/null)" != "$want" ]'
    chk="$(/usr/libexec/saintos/update-channel check)"; echo "$chk" | grep -E '^(STATE|ACTION|REPO)='
    ok rolled-back-sees-newer '[ "$(kv "$chk" STATE)" = newer ]'
    echo y | saintctl rollback to "$upd_state"
    ok forward-again '[ "$(moss state get-active | tr -dc 0-9)" = "$upd_state" ] && [ "$(sed -n "s/^RELEASE=//p" /usr/share/saintos/build-info)" = "$want" ]'
    echo "reboot next, then: after-reboot"
}

# The boot loader's own records (UTF-16 EFI variables, readable without root).
efivar() {
    local f=/sys/firmware/efi/efivars/$1-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f
    [ -r "$f" ] || return 1
    python3 -c 'import sys
print("\n".join(e for e in open(sys.argv[1], "rb").read()[4:].decode("utf-16-le", "replace").split("\0") if e))' "$f"
}
dualboot() {
    h "the disk"
    lsblk -o NAME,SIZE,FSTYPE,PARTTYPENAME
    # Microsoft reserved, basic data (C:) and the recovery partition, by type
    ok windows-partitions-there '[ "$(lsblk -nlo PARTTYPE | grep -ciE "^(e3c9e316-0b5c-4db8-817d-f92df00215ae|ebd0a0a2-b9e5-4433-87c0-68b6b72699c7|de94bba4-06d1-4d40-a16a-bfd50179d6ac)$")" = 3 ]'
    h "the boot menu (as systemd-boot reported it at this start)"
    efivar LoaderEntries
    ok windows-in-boot-menu 'efivar LoaderEntries | grep -qx auto-windows'
    ok saintos-is-default 'efivar LoaderEntryDefault | grep -q "^aerynos-" || efivar LoaderEntrySelected | grep -q "^aerynos-"'
    # dualboot.sh marks the stand-in Windows loader (a systemd-boot copy): it reports "systemd-boot WWWWW"
    efivar LoaderInfo
    ok started-by-saintos-loader '! efivar LoaderInfo | grep -q "systemd-boot W"'
    h "saintctl windows, newest version (from the overlay)"
    curl -fsS "$HOST/overlay.tar.gz" -o /tmp/ov.tar.gz && sudo tar -xzf /tmp/ov.tar.gz -C / --no-same-owner --no-overwrite-dir \
        usr/libexec/saintos/cmd/windows usr/bin/saintctl && echo "updated"
    saintctl windows 2>&1
    ok restart-check 'saintctl windows restart --check'
    ok status-mentions-restart 'saintctl windows 2>&1 | grep -q "saintctl windows restart"'
    ok menu-offers-restart 'grep -q "Restart into Windows" /usr/bin/saintctl'
}
after_windows() {
    h "which loader started this boot"
    # systemd-boot started Windows' loader, the stand-in (a marked systemd-boot copy), which started SaintOS.
    # LoaderInfo is set by the last loader to run; LoaderImageIdentifier keeps the first one's.
    efivar LoaderInfo; efivar LoaderImageIdentifier; efivar LoaderEntrySelected
    ok windows-loader-ran 'efivar LoaderInfo | grep -q "systemd-boot W"'
    ok one-shot-used-up '[ ! -e /sys/firmware/efi/efivars/LoaderEntryOneShot-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f ]'
    ok back-in-saintos 'efivar LoaderEntrySelected | grep -q "^aerynos-"'
    ok desktop-again 'systemctl is-active -q greetd.service'
}
after_reboot() {
    h "the updated system after a reboot"
    uname -r; cat /usr/share/saintos/build-info
    want="$(curl -fsSL "$(repo_url testing)/latest.txt" | sed -n 's/^RELEASE=//p')"
    ok boots-updated '[ "$(sed -n "s/^RELEASE=//p" /usr/share/saintos/build-info)" = "$want" ]'
    systemctl --failed --no-legend --plain
    ok no-failed-system-units '[ -z "$(systemctl --failed --no-legend --plain)" ]'
    ok no-failed-user-units '[ -z "$(systemctl --user --failed --no-legend --plain)" ]'
    units_as_installed
    ok niri-running 'pgrep -u "$(id -u)" -x niri'
    ok waybar-running 'pgrep -u "$(id -u)" -x waybar'
    saintctl update status
    saintctl guard 2>&1 | head -n 10
    echo "kernel errors this boot: $(sudo journalctl -b -k -p err --no-pager -q | wc -l)"
}

case "$PART" in
    health) health ;; update) update ;; after-reboot) after_reboot ;;
    dualboot) dualboot ;; after-windows) after_windows ;;
    # The kernel benchmark (bench.sh), as root: saintctl mode switches through polkit only for someone at the machine.
    # Detached, as the loaded tests can starve SSH long enough to drop it; bench.sh sends its result to the host.
    bench-*) h "kernel benchmark ${PART#bench-}"
        sudo setsid nohup bash -c "curl -fsS $HOST/bench.sh | bash -s ${PART#bench-}" > /dev/null 2>&1 < /dev/null &
        sleep 2; echo "started; the result goes to the host as bench-${PART#bench-}.txt" ;;
    *) echo "PART: health | update | after-reboot | dualboot | after-windows | bench-TAG"; exit 2 ;;
esac
done_
