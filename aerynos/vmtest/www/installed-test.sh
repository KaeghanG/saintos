#!/bin/bash
# SaintOS installed-system test, over SSH from the host:
#   scp installed-test.sh vm:  then  ssh vm 'bash installed-test.sh PART'  with the user's password on stdin (sudo)
# PART: health (boot, services, every saintctl command), update (a real update from a test channel the host serves,
# that it never goes backwards, then rollback), after-reboot (the updated system boots and is healthy).
# Results: ~/saint-installed-PART.txt, uploaded to the host's results folder.
PART="${1:-health}"
IFS= read -r PW
printf '%s\n' "$PW" | sudo -S -p "" -v 2>/dev/null || { echo "sudo with the given password failed"; exit 1; }
unset PW
( while sleep 45; do sudo -n -v 2>/dev/null || exit; done ) & KEEP=$!
trap 'kill $KEEP 2>/dev/null' EXIT
export XDG_RUNTIME_DIR="/run/user/$(id -u)" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$(id -u)/bus"
OUT=~/saint-installed-$PART.txt
exec > >(tee "$OUT") 2>&1 < /dev/null
P=0 F=0
h() { echo; echo "=== $*"; }
ok() { local n="$1"; shift; if eval "$@" >/dev/null 2>&1; then echo "PASS $n"; P=$((P + 1)); else echo "FAIL $n   ($*)"; F=$((F + 1)); fi; }
kv() { sed -n "s/^$2=//p" <<< "$1" | head -n 1; }
HOST=http://10.0.2.2:8765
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
    echo "hostname: $(hostname)  tz: $(timedatectl show -p Timezone --value)  user: $(id -nG)"
    ok hostname-set '[ "$(hostname)" = saint-vm ]'
    ok timezone-set '[ "$(timedatectl show -p Timezone --value)" = America/Chicago ]'
    ok user-in-wheel 'id -nG | grep -qw wheel'
    ok sshd-running 'systemctl is-active sshd'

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
    printf '%s\n' "CHANNEL=testing" "REPO_URL=$HOST/repo-%s" | sudo tee /etc/saintos/update.conf
    chk="$(/usr/libexec/saintos/update-channel check)"; echo "$chk"
    want="$(curl -fsS "$HOST/repo-testing/latest.txt" | sed -n 's/^RELEASE=//p')"
    ok channel-sees-newer '[ "$(kv "$chk" STATE)" = newer ] && [ "$(kv "$chk" ACTION)" = add ]'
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
    printf '%s\n' "CHANNEL=testing" "REPO_URL=$HOST/repo-%s" | sudo tee /etc/saintos/update.conf >/dev/null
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

after_reboot() {
    h "the updated system after a reboot"
    uname -r; cat /usr/share/saintos/build-info
    want="$(curl -fsS "$HOST/repo-testing/latest.txt" | sed -n 's/^RELEASE=//p')"
    ok boots-updated '[ "$(sed -n "s/^RELEASE=//p" /usr/share/saintos/build-info)" = "$want" ]'
    systemctl --failed --no-legend --plain
    ok no-failed-system-units '[ -z "$(systemctl --failed --no-legend --plain)" ]'
    ok no-failed-user-units '[ -z "$(systemctl --user --failed --no-legend --plain)" ]'
    ok niri-running 'pgrep -u "$(id -u)" -x niri'
    ok waybar-running 'pgrep -u "$(id -u)" -x waybar'
    saintctl update status
    saintctl guard 2>&1 | head -n 10
    echo "kernel errors this boot: $(sudo journalctl -b -k -p err --no-pager -q | wc -l)"
}

case "$PART" in
    health) health ;; update) update ;; after-reboot) after_reboot ;;
    *) echo "PART: health | update | after-reboot"; exit 2 ;;
esac
done_
