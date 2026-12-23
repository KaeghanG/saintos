#!/bin/bash
# SaintOS live-session test: Niri build, Omega mode, game profiles, the game hook, saintctl tune, kernel tool.
# Run as the live user:  curl -s 10.0.2.2:8765/live.sh | bash
OUT=~/saint-live-test.txt
exec > >(tee "$OUT") 2>&1
h() { echo; echo "=== $*"; }
run="${XDG_RUNTIME_DIR}/saintos"

h "versions"
uname -r; niri --version
sudo moss pkg info niri 2>/dev/null | grep -E '^(Version|Release number)'
echo "explicit-sync code in niri binary: $(grep -a -c 'exposing DRM syncobj protocol' /usr/bin/niri)"
command -v wayland-info >/dev/null && { wayland-info 2>/dev/null | grep -i syncobj || echo "no syncobj global (expected on VM graphics without syncobj eventfd)"; }
sudo moss pkg info linux-saintos 2>/dev/null | grep -E '^(Name|Version|Release number)'
sudo moss pkg info nvidia-open-gpu-kernel-modules-saintos 2>/dev/null | grep -E '^(Name|Version)'
grep -n 'niri-session' /etc/greetd/config.toml
ps -eo pid,args | grep -E 'saintos/niri-session|niri --session' | grep -v grep
echo "import-environment lines in this boot's journal: $(journalctl -b 2>/dev/null | grep -c 'import-environment without a list')"

h "overlay (newest SaintOS files over this ISO)"
curl -fsS http://10.0.2.2:8765/overlay.sh | bash

h "mode omega"
saintctl mode omega; sleep 4
saintctl status
cat "${XDG_RUNTIME_DIR}/saintctl-mode"
systemctl show system.slice -p CPUWeight -p IOWeight
echo "dnd: $(swaync-client -D 2>&1)"
echo "update timer: $(systemctl is-active saintos-update-check.timer)"
echo "waybar module: $(saintctl waybar 2>/dev/null | head -c 300)"

h "game profile"
saintctl game set vkcube SCHED=lavd FPS_CAP=30
saintctl game show vkcube
saintctl game list 2>&1 | tail -5

h "saint-game vkcube with the profile"
timeout 14 saint-game vkcube >/tmp/vkcube.log 2>&1 &
sleep 8
cat "$run/game-profile"
saintctl status 2>&1 | grep -i -E 'sched|mode|gamemode'
echo "LOWLATENCY in vkcube env: $(tr '\0' '\n' < /proc/$(pgrep -x vkcube | head -1)/environ 2>/dev/null | grep -E 'PROTON_.*LOWLATENCY|MANGOHUD_CONFIG' | tr '\n' ' ')"
wait
sleep 4
echo "after the game:"; saintctl status 2>&1 | grep -i -E 'sched|mode'

h "saintctl tune (short)"
saintctl tune --window 8 --rounds 1 --warmup 4 --scheds flash,eevdf --save -- vkcube > /tmp/tune.log 2>&1 &
tpid=$!
for _ in $(seq 1 150); do grep -q 'Done measuring' /tmp/tune.log && break; sleep 1; done
pkill -x vkcube
wait "$tpid"; echo "tune exit: $?"
cat /tmp/tune.log
saintctl game show vkcube
saintctl tune results vkcube 2>&1 | tail -15

h "kernel tool"
saintctl kernel
saintctl kernel install saintos; echo "exit: $?"

h "omega tool"
saintctl omega
saintctl omega vm-mitigations on; echo "exit: $?"

h "performance guard"
saintctl guard --help | head -3
saintctl guard baseline; echo "baseline exit: $?"
cat ~/.local/share/saintos/guard/baseline/result.json
head -3 ~/.local/share/saintos/guard/baseline/packages.txt; wc -l < ~/.local/share/saintos/guard/baseline/packages.txt
ls ~/.local/share/saintos/guard/baseline/gpu1/
saintctl guard check; echo "check exit: $? (0 = no slowdown)"
echo "mode after: $(cat "${XDG_RUNTIME_DIR}/saintctl-mode")"
# A fake regression: a reference twice as fast on the GPU.
python3 - <<'EOF'
import json, os
f = os.path.expanduser("~/.local/share/saintos/guard/baseline/result.json")
r = json.load(open(f))
for k in ("gpu_avg", "gpu_low"):
    if k in r["probes"]:
        r["probes"][k] = [v * 2 for v in r["probes"][k]]
json.dump(r, open(f, "w"))
EOF
# ... found by the timer's job after an "update" (pending state = the active one, made before this boot).
act="$(moss state get-active | tr -dc 0-9)"; bt="$(awk '/^btime/ {print $2}' /proc/stat)"
mkdir -p ~/.local/state/saintos
printf 'BEFORE=%s\nAFTER=%s\nTIME=%s\n' "$((act - 1))" "$act" "$((bt - 60))" > ~/.local/state/saintos/guard-pending
timeout 150 saintctl guard auto; echo "auto exit: $? (124 = waiting on the notification's buttons)"
cat ~/.local/state/saintos/guard-auto.log
swaync-client --count 2>/dev/null
saintctl guard
saintctl guard history
saintctl guard accept
saintctl guard off; saintctl guard on

h "gjallarhorn"
command -v gjallarhorn; head -3 /usr/bin/gjallarhorn
ls /usr/lib/gjallarhorn | head -20; du -sh /usr/lib/gjallarhorn
grep -E '^(Name|Exec|Icon)=' /usr/share/applications/gjallarhorn.desktop
sudo moss pkg info gjallarhorn 2>/dev/null | grep -E '^(Name|Version|Release number)'
sysctl user.max_user_namespaces kernel.unprivileged_userns_clone 2>/dev/null
setsid -f gjallarhorn > /tmp/gjallarhorn.log 2>&1
sleep 25
pgrep -fa /usr/lib/gjallarhorn/gjallarhorn | head -3 | cut -c1-150
niri msg --json windows | python3 -c 'import json,sys; [print(w["id"], w.get("app_id"), w.get("pid"), repr(w.get("title"))) for w in json.load(sys.stdin)]'
grep -i -E 'sandbox|fatal|error' /tmp/gjallarhorn.log | head -10
grim /tmp/gjallarhorn.png 2>/dev/null && curl -s -T /tmp/gjallarhorn.png http://10.0.2.2:8765/results/gjallarhorn.png
# Gjallarhorn's window control, from its own bundle, against this Niri.
setsid -f vkcube >/dev/null 2>&1; sleep 4
ELECTRON_RUN_AS_NODE=1 /usr/lib/gjallarhorn/gjallarhorn -e '
const wm = require("/usr/lib/gjallarhorn/resources/app.asar/electron/lib/wm.cjs");
console.log("backend:", wm.name());
const mons = wm.monitors(); console.log("monitors:", JSON.stringify(mons));
const wins = wm.windows(); console.log("windows:", JSON.stringify(wins.map((w) => [w.id, w.appId, w.pid, w.monitor])));
const cube = wins.find((w) => /vkcube/i.test(w.appId + w.title));
const gj = wins.find((w) => /gjallarhorn/i.test(w.appId + w.title));
if (gj) console.log("focus gjallarhorn:", wm.focus(gj));
if (cube) { console.log("pids lookup:", JSON.stringify(wm.windowsForPids([cube.pid]).map((w) => w.id)));
  console.log("move to", mons[0] && mons[0].name, wm.moveToMonitor(cube, mons[0]));
  console.log("monitorFor:", JSON.stringify(wm.monitorFor({ x: 10, y: 10, w: 100, h: 100 })));
  console.log("close vkcube:", wm.close(cube)); }
'
sleep 2; echo "vkcube still running: $(pgrep -x vkcube || echo no)"
niri msg --json focused-window | python3 -c 'import json,sys; w=json.load(sys.stdin); print("focused:", w and w.get("app_id"))'
pkill -f /usr/lib/gjallarhorn/gjallarhorn

h "launcher plugins (walker + elephant)"
for p in elephant elephant-calc elephant-clipboard elephant-symbols elephant-desktopapplications walker; do
    printf '%-30s %s\n' "$p" "$(sudo moss pkg info "$p" 2>/dev/null | sed -n 's/^Version *//p; s/^Release number */-/p' | tr -d '\n')"
done
elephant listproviders 2>/dev/null | sort > /tmp/el-providers.txt
for want in desktopapplications calc clipboard symbols unicode files runner websearch menus providerlist; do
    grep -qx "$want" /tmp/el-providers.txt && echo "provider ok      $want" || echo "provider MISSING $want"
done
journalctl --user -b --no-pager 2>/dev/null | grep -m5 'different version of package' || echo "no plugin version errors in the journal"

h "Sanctuary"
echo "before: mode $(saintctl status | sed -n 's/^Mode: //p'), waybar $(pgrep -c -x waybar)"
saintctl sanctuary on; sleep 2
saintctl sanctuary
echo "in: mode $(saintctl status | sed -n 's/^Mode: //p'), waybar $(pgrep -c -x waybar) (expect omega, 0), dnd $(swaync-client -D 2>&1)"
saintctl sanctuary off; sleep 3
echo "after: mode $(saintctl status | sed -n 's/^Mode: //p'), waybar $(pgrep -c -x waybar) (expect the old mode, 1)"

h "RGB and fetch"
saintctl rgb
cat ~/.config/saintos/rgb-colors
fastfetch --pipe false > /tmp/fetch.ansi 2>&1; echo "fastfetch rc=$? lines=$(wc -l < /tmp/fetch.ansi)"
sed 's/\x1b\[[0-9;]*m//g' /tmp/fetch.ansi | head -24
grep -c "48;2;" /tmp/fetch.ansi | sed 's/^/truecolor half-block rows: /'
command -v neofetch || bash -ic 'type neofetch' 2>&1 | head -1

h "lock screen (a still picture, eased fades)"
grep -E '^\$(emblem|lockframes)' ~/.config/hypr/saintos-theme.conf
echo "image reloads in hyprlock.conf (expect 0): $(grep -c reload_time ~/.config/hypr/hyprlock.conf)"
/usr/libexec/saintos/lock-frame "$(sed -n 's/^\$lockframes = //p' ~/.config/hypr/saintos-theme.conf)" x; echo
echo "info: [$(/usr/libexec/saintos/lock-info)]"

h "stained-glass window animations"
grep -c custom-shader ~/.config/niri/saintos-theme.kdl
printf '\nanimations {\n    slowdown 30.0\n}\n' >> ~/.config/niri/config.kdl; sleep 2   # open 240 ms -> 7.2 s, close 170 ms -> 5.1 s
alacritty --class glass-test -e sleep 60 & sleep 1.6
grim /tmp/glass-open.png && curl -s -T /tmp/glass-open.png http://10.0.2.2:8765/results/glass-open.png
sleep 7; niri msg action close-window; sleep 1.2
grim /tmp/glass-close.png && curl -s -T /tmp/glass-close.png http://10.0.2.2:8765/results/glass-close.png
sleep 5; python3 - <<'PY'
import os
p = os.path.expanduser("~/.config/niri/config.kdl")
s = open(p).read().replace("\nanimations {\n    slowdown 30.0\n}\n", "")
open(p, "w").write(s)
PY
journalctl --user -b --no-pager 2>/dev/null | grep -iE "shader" | tail -5
journalctl -b --no-pager 2>/dev/null | grep -iE "niri.*shader" | tail -5

h "seasons"
saintctl theme season
readlink ~/.config/saintos/wallpaper

h "rice packs"
cd ~ && saintctl rice export vm-test && saintctl rice show ~/vm-test.saintrice | head -12

h "Cathedral light"
saintctl theme light
systemctl --user is-active saintos-light.timer
for l in night dawn morning golden dusk day; do
    saintctl theme light preview $l >/dev/null
    echo "$l: wallpaper $(basename "$(readlink ~/.config/saintos/wallpaper)"), border $(grep -m1 -oE '#[0-9a-fA-F]{6}' ~/.config/niri/saintos-theme.kdl), shown $(cat ~/.local/state/saintos/light-shown)"
    [ $l = night ] && { sleep 3; grim /tmp/light-night.png && curl -s -T /tmp/light-night.png http://10.0.2.2:8765/results/light-night.png; }
done
saintctl theme light set --lat 41.88 --lon -87.63; saintctl theme light | sed -n 2,4p
saintctl theme light set --auto >/dev/null
echo "wallpaper daemon: awww $(pgrep -c -x awww-daemon) swaybg $(pgrep -c -x swaybg) (expect one of them)"
command -v awww >/dev/null && { awww --version 2>&1 | head -1; awww img --help 2>&1 | grep -oE -- '--(transition-(type|duration|fps|step)|resize)' | sort -u | tr '\n' ' '; echo; awww query 2>&1 | head -2; }
saintctl theme light fade off; saintctl theme light | grep fades; saintctl theme light fade on >/dev/null
ls ~/.cache/saintos/light 2>/dev/null | head -3

h "saintctl why"
timeout 60 saintctl why --all

h "Niri config safety net"
saintctl config; saintctl config history | head -5
cp ~/.config/niri/config.kdl /tmp/niri-good.kdl
printf '\nlayout { gaps 12 }\n' >> ~/.config/niri/config.kdl; sleep 4; saintctl config | head -3
saintctl config history | head -3; saintctl config diff 2>&1 | head -8
printf '\nbroken {{{\n' >> ~/.config/niri/config.kdl; sleep 4; saintctl config | head -3
saintctl config undo; saintctl config | head -2
cmp -s ~/.config/niri/config.kdl /tmp/niri-good.kdl && echo "back to the version before the test (expect: one valid edit kept)" || echo "differs from before the test (expected: the gaps edit is the last working version)"
cp /tmp/niri-good.kdl ~/.config/niri/config.kdl; sleep 3
systemctl --user is-active saintos-config.path

h "firewall"
systemctl is-active saintos-firewall.service
sudo nft list table inet saintos 2>&1 | head -40
saintctl firewall
saintctl firewall allow localsend 2>&1 | tail -1; sudo nft list chain inet saintos allow | grep -c 53317
saintctl firewall deny localsend 2>&1 | tail -1
saintctl firewall listening 2>&1 | head -8
echo "ping out: $(ping -c1 -W3 1.1.1.1 >/dev/null 2>&1 && echo ok || echo FAIL)  dns: $(getent hosts aerynos.com >/dev/null && echo ok || echo FAIL)"

h "anti-stall"
sysctl vm.dirty_bytes vm.dirty_background_bytes
for b in /sys/block/*; do [ -e "$b/bdi/max_bytes" ] && echo "${b##*/}: max_bytes=$(cat $b/bdi/max_bytes) strict=$(cat $b/bdi/strict_limit)"; done
saintctl bg sh -c 'echo "bg job: nice $(cut -d" " -f19 /proc/$$/stat), $(cat /sys/fs/cgroup$(cut -d: -f3 /proc/$$/cgroup)/cpu.idle 2>/dev/null | sed "s/^/cpu.idle=/")"'
cat /sys/fs/cgroup/user.slice/user-$(id -u).slice/user@$(id -u).service/cgroup.controllers

h "battery autopilot"
saintctl battery status; niri msg outputs | grep -iE "^Output|Current mode|^ *[0-9]+x[0-9]+@" | head -12

h "dGPU guardian"
saintctl gpu; /usr/libexec/saintos/cmd/gpu waybar
for f in /usr/bin/nvidia-powerd /usr/lib/systemd/system/nvidia-powerd.service /usr/share/dbus-1/system.d/nvidia-dbus.conf /etc/dbus-1/system.d/nvidia-dbus.conf /usr/lib/systemd/system/nvidia-suspend.service; do [ -e "$f" ] && echo "has $f" || echo "no  $f"; done

h "disk scheduler"
saintctl io; cat /sys/block/*/queue/scheduler 2>/dev/null | head -4

h "battery, clean, replay"
saintctl battery
ls /etc/udev/rules.d/72-saintos-power.rules /usr/lib/systemd/user/saintos-power.service
echo n | timeout 120 saintctl clean 2>&1 | tail -12
saintctl replay; command -v gpu-screen-recorder && gpu-screen-recorder --help 2>&1 | grep -oE -- '-(restore-portal-session|portal-session-token-filepath|cursor|replay-storage|sc) ' | sort -u | tr '\n' ' '; echo
saintctl doctor 2>&1 | grep -E "NVIDIA|GPU"
saintctl tweaks list 2>&1 | tail -22

h "shader warm-up"
systemctl --user is-active saintos-shaders.service
saintctl shaders | head -8
# A stand-in for Steam's worker: the watcher should drop it to idle priority within ~10 s.
mkdir -p /tmp/fz && printf '#!/bin/bash\nwhile :; do sleep 1; done\n' > /tmp/fz/fossilize_replay && chmod +x /tmp/fz/fossilize_replay
/tmp/fz/fossilize_replay &
sleep 14; chrt -p $! | head -1; ionice -p $!; kill $! 2>/dev/null
saintctl shaders night on; systemctl --user list-timers saintos-shaders-night.timer --no-pager | head -2; saintctl shaders night off

h "saint-game switches (real launch, env printed by the game)"
show='env | grep -E "^(PROTON_(DXVK|VKD3D)_LOWLATENCY|NVPRESENT|DXVK_CONFIG|VKD3D_FRAME_RATE|PIPEWIRE_LATENCY|MANGOHUD_CONFIG|DXVK_NVAPI_DRS_NGX_DLSS_FG_OVERRIDE)=" | sort | tr "\n" " "; echo'
echo "lowlatency:            $(SAINT_NO_HUD=1 SAINT_LOWLATENCY=1 saint-game sh -c "$show" 2>/dev/null | tail -1)"
echo "lowlatency + DLSS FG:  $(SAINT_NO_HUD=1 SAINT_LOWLATENCY=1 SAINT_DLSS_FG=1 saint-game sh -c "$show" 2>/dev/null | tail -1)"
echo "native cap, HUD off:   $(SAINT_NO_HUD=1 SAINT_FPS_CAP=50 saint-game sh -c "$show" 2>/dev/null | tail -1)"
saintctl game set vkcube DLSS_FG=1 SMOOTH_MOTION=0 && saintctl game show vkcube | grep -E "DLSS_FG|SMOOTH"; saintctl game set vkcube DLSS_FG=0 >/dev/null
sleep 3; echo "mode after the launches: $(awk '{print $1}' "${XDG_RUNTIME_DIR}/saintctl-mode")"

h "raw mouse (real Niri config, put back after)"
cp ~/.config/niri/config.kdl /tmp/niri-before-mouse.kdl
saintctl mouse; saintctl mouse raw on; saintctl mouse
niri validate && echo "niri config valid"
sed -n '/^    mouse {/,/^    }/p' ~/.config/niri/config.kdl | grep accel-profile
saintctl mouse raw off; cmp -s /tmp/niri-before-mouse.kdl ~/.config/niri/config.kdl && echo "config identical after raw off"

h "Bluetooth headset switch"
saintctl audio headset-hq on; cat ~/.config/wireplumber/wireplumber.conf.d/51-saintos-bt-hq.conf; sleep 2
echo "wireplumber: $(systemctl --user is-active wireplumber.service)"
saintctl audio headset-hq off; ls ~/.config/wireplumber/wireplumber.conf.d/ 2>/dev/null; sleep 2; echo "wireplumber: $(systemctl --user is-active wireplumber.service)"

h "Tweak Center list"
saintctl tweaks list 2>&1 | head -60

h "hooks that should do nothing here (no Wi-Fi card, no NVIDIA)"
sudo /usr/libexec/saintos/saintctl-helper wifi-game on; echo "wifi-game on: exit $?"; ls /run/saintos/ 2>/dev/null
sudo /usr/libexec/saintos/saintctl-helper wifi-game off; echo "wifi-game off: exit $?"
saintctl powerd-sync; echo "powerd-sync: exit $?"
saintctl doctor 2>&1 | grep -iE "Steam folder|deep sleep|NVIDIA|I/O" | head -6

h "Divine mode (no NVIDIA here: it acts as Omega) and the bar's mode dropdown"
saintctl mode divine; sleep 3
saintctl status | head -3
saintctl waybar
saintctl divine
sudo /usr/libexec/saintos/saintctl-helper divine-start tune; echo "divine-start without NVIDIA: exit $? (unit: $(systemctl is-active saintos-divine-gpu 2>/dev/null))"
saintctl mode omega --quiet; echo "after a quiet switch: $(saintctl status | sed -n 's/^Mode: //p')"
saintctl mode gaming >/dev/null; echo "after picking Gaming: $(saintctl status | sed -n 's/^Mode: //p') (flag: $(ls ~/.config/saintos/divine-on 2>&1 | tail -c 40))"
ls -la /usr/share/saintos/waybar/modes.xml
grep -c '"menu-actions"' ~/.config/waybar/config.jsonc
pkill -USR2 -x waybar; sleep 3; echo "waybar running: $(pgrep -x waybar >/dev/null && echo yes || echo NO)"
journalctl --user -b --no-pager -o cat 2>/dev/null | grep -iE "waybar.*(menu|error|builder)|GtkBuilder|menu-file" | tail -8
python3 -c 'import gi; gi.require_version("Gtk", "3.0"); from gi.repository import Gtk; b = Gtk.Builder(); b.add_from_file("/usr/share/saintos/waybar/modes.xml"); m = b.get_object("menu"); print("GtkBuilder:", type(m).__name__, [c.get_label() for c in m.get_children() if hasattr(c, "get_label") and c.get_label()])' 2>&1 | tail -2

h "replacing Windows: hardware check, update channel, apps, local AI"
saintctl hwcheck --save ~/hwcheck.txt; echo "hwcheck exit: $?"
curl -s -T ~/hwcheck.txt "http://10.0.2.2:8765/results/hwcheck.txt" >/dev/null && echo "hwcheck report uploaded"
echo "-- the real GitHub channel (nothing published yet):"
/usr/libexec/saintos/update-channel check
saintctl update status
saintctl update channel testing; echo "channel switch in the live session: exit $? (should refuse)"
saintctl apps | grep -E "^(dolphin|pcsx2|rpcs3|ryujinx|srm|boxes|alpaca) " | cut -c1-60
saintctl ai; echo "ai exit: $?"
saintctl ai install 2>&1 | tail -1; echo "ai install in the live session: exit $? (should refuse)"
echo "menu has the hardware check: $(grep -c 'Hardware check' /usr/bin/saintctl)"

h "back to balanced"
saintctl mode balanced; sleep 4
saintctl status
systemctl show system.slice -p CPUWeight -p IOWeight
echo "dnd: $(swaync-client -D 2>&1)"
echo "update timer: $(systemctl is-active saintos-update-check.timer)"

h "done"
curl -s -T "$OUT" "http://10.0.2.2:8765/results/live.txt" && echo "uploaded"

# Couch mode last: switching sessions closes this terminal, so its test runs as a user unit outside Niri.
systemd-run --user --collect --unit=saintos-couchtest bash -c "curl -s http://10.0.2.2:8765/couch-test.sh | bash" && echo "couch test started (results: couch-test.txt)"
