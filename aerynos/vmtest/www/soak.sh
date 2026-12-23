#!/bin/bash
# SaintOS soak test on the installed system: hours of ordinary use, watching for leaks, crashes and errors.
#   scp soak.sh vm:  then  ssh vm 'nohup bash soak.sh MINUTES > /dev/null 2>&1 &'
# Every minute: memory of the desktop's processes, free memory, load, new errors, crashes. Every few minutes,
# like a person would: switch performance modes through the desktop (the Waybar menu's path, polkit included),
# change the theme, toggle the night light, open and close terminals, check for updates. A report goes to the
# host's results folder every 10 minutes and at the end (soak.txt).
MIN="${1:-120}"
D=~/soak; mkdir -p "$D"; OUT="$D/soak.txt"; CSV="$D/mem.csv"
HOST=http://10.0.2.2:8765
uid=$(id -u)
export XDG_RUNTIME_DIR="/run/user/$uid" DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/$uid/bus"
NIRI_SOCKET="$(ls "$XDG_RUNTIME_DIR"/niri.*.sock 2>/dev/null | head -n 1)"; export NIRI_SOCKET
WAYLAND_DISPLAY="$(basename "$(ls "$XDG_RUNTIME_DIR"/wayland-* 2>/dev/null | grep -v lock | head -n 1)")"; export WAYLAND_DISPLAY
WATCH="niri waybar Xwayland pipewire wireplumber pipewire-pulse mako swaybg hyprlock xdg-desktop-portal elephant walker saintos-light"
start=$(date +%s) since="$(date '+%F %T')"
log() { echo "[$(date +%H:%M:%S)] $*" >> "$OUT"; }
rss() { ps -C "$1" -o rss= 2>/dev/null | awk '{ s += $1 } END { print s + 0 }'; }
spawn() { niri msg action spawn -- sh -c "$1" >/dev/null 2>&1; }   # runs inside the desktop session, like a click
report() {
    {
        echo "SaintOS soak: $(( ($(date +%s) - start) / 60 )) of $MIN minutes, since $since"
        echo "kernel $(uname -r), build $(sed -n 's/^RELEASE=//p' /usr/share/saintos/build-info 2>/dev/null)"
        echo
        echo "memory (KiB) first -> now, growth:"
        head -n 1 "$CSV" | tr ',' '\n' > "$D/h"; sed -n 2p "$CSV" | tr ',' '\n' > "$D/a"; tail -n 1 "$CSV" | tr ',' '\n' > "$D/b"
        paste "$D/h" "$D/a" "$D/b" | awk 'NR > 1 && $2 > 0 { printf "  %-22s %9d -> %9d  %+7.1f%%\n", $1, $2, $3, ($3 - $2) * 100 / $2 }'
        echo
        echo "errors since start: $(journalctl --since "$since" -p err -q --no-pager 2>/dev/null | wc -l) (system journal, readable ones)"
        journalctl --since "$since" -p err -q --no-pager 2>/dev/null | cut -c17-200 | sed 's/\[[0-9]*\]//' | sort | uniq -c | sort -rn | head -n 12
        echo "crashes since start: $(coredumpctl list --since "$since" --no-legend 2>/dev/null | wc -l)"
        coredumpctl list --since "$since" --no-legend 2>/dev/null | tail -n 5
        echo "failed units: system [$(systemctl --failed --no-legend --plain | awk '{ print $1 }' | tr '\n' ' ')] user [$(systemctl --user --failed --no-legend --plain | awk '{ print $1 }' | tr '\n' ' ')]"
        echo "OOM kills: $(journalctl -k --since "$since" -q --no-pager 2>/dev/null | grep -ci 'out of memory')"
        echo
        echo "actions:"; grep -c . "$D/actions" 2>/dev/null | sed 's/^/  total /'; grep -i "fail\|error" "$D/actions" 2>/dev/null | tail -n 10
        echo
        tail -n 30 "$OUT"
    } > "$D/report.txt"
    curl -s -T "$D/report.txt" "$HOST/results/soak.txt" >/dev/null
}

echo "time,free_mb,load1,$(echo $WATCH | tr ' ' ','),errors" > "$CSV"
: > "$D/actions"; : > "$OUT"
log "soak for $MIN minutes; niri socket: ${NIRI_SOCKET:-none}; wayland: ${WAYLAND_DISPLAY:-none}"
themes=($(saintctl theme list 2>/dev/null | sed 's/^[* ] *//' | awk '{ print $1 }' | grep -E '^[a-z0-9-]+$'))
first_theme="$(saintctl theme current 2>/dev/null)"
log "themes: ${themes[*]}; current: $first_theme"
modes=(gaming omega balanced battery balanced)
i=0
while [ $(( $(date +%s) - start )) -lt $(( MIN * 60 )) ]; do
    row="$(date +%H:%M),$(free -m | awk '/^Mem:/ { print $7 }'),$(cut -d' ' -f1 /proc/loadavg)"
    for p in $WATCH; do row="$row,$(rss "$p")"; done
    echo "$row,$(journalctl --since "$since" -p err -q --no-pager 2>/dev/null | wc -l)" >> "$CSV"
    case $(( i % 5 )) in
        0) m="${modes[$(( i / 5 % ${#modes[@]} ))]}"
           spawn "saintctl mode $m > $D/last-mode.txt 2>&1; echo \$? >> $D/last-mode.txt"; sleep 5
           echo "$(date +%H:%M) mode $m: $(tail -n 1 "$D/last-mode.txt" 2>/dev/null) (now: $(cut -d" " -f1 "$XDG_RUNTIME_DIR/saintctl-mode" 2>/dev/null), profile $(powerprofilesctl get 2>/dev/null))" >> "$D/actions" ;;
        1) if [ ${#themes[@]} -gt 0 ]; then
               t="${themes[$(( i / 5 % ${#themes[@]} ))]}"
               saintctl theme set "$t" > "$D/last-theme.txt" 2>&1; echo "$(date +%H:%M) theme $t: exit $?" >> "$D/actions"
           fi ;;
        2) saintctl nightlight toggle > /dev/null 2>&1; echo "$(date +%H:%M) nightlight: exit $?" >> "$D/actions" ;;
        3) for n in 1 2 3; do spawn alacritty; done; sleep 4
           niri msg windows 2>/dev/null | grep -c '^Window' | sed "s/^/$(date +%H:%M) windows open: /" >> "$D/actions"
           for n in 1 2 3; do niri msg action close-window >/dev/null 2>&1; sleep 1; done ;;
        4) timeout 120 saintctl updates check > /dev/null 2>&1; echo "$(date +%H:%M) updates check: exit $?" >> "$D/actions" ;;
    esac
    i=$((i + 1))
    [ $(( i % 10 )) = 0 ] && report
    sleep 60
done
[ -n "$first_theme" ] && saintctl theme set "$first_theme" > /dev/null 2>&1
spawn "saintctl mode balanced"
log "soak finished"
report
