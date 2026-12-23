#!/bin/bash
# Lay the newest SaintOS files over the running live session (they're newer than this ISO), then reload what reads
# them. Run as the live user:  curl -s 10.0.2.2:8765/overlay.sh | bash
set -u
OUT=~/saint-overlay.txt
exec > >(tee "$OUT") 2>&1
T=/tmp/saintos-overlay.tar.gz
curl -fsS http://10.0.2.2:8765/overlay.tar.gz -o "$T" || { echo "overlay: download failed"; exit 1; }
echo "overlay: $(tar -tzf "$T" | grep -vc '/$') files"
sudo tar -xzf "$T" -C / --no-same-owner --no-overwrite-dir || { echo "overlay: extract failed"; exit 1; }
# Execute bits as the package build sets them (the bundle comes from a Windows checkout)
tar -tzf "$T" | grep -v '/$' | grep -E '^(usr/bin/|usr/libexec/saintos/|usr/lib/systemd/user-environment-generators/)' |
    sed 's|^|/|' | xargs -r sudo chmod 0755
sudo ln -sf saintctl /usr/bin/saint
sudo systemctl daemon-reload; systemctl --user daemon-reload
sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=block --action=change && sudo udevadm settle
sudo sysctl -q -p /etc/sysctl.d/90-saintos.conf && echo "sysctl reloaded"
# Waybar: the new dGPU module (the old config is kept beside it)
if [ -f ~/.config/waybar/config.jsonc ]; then
    cp ~/.config/waybar/config.jsonc ~/.config/waybar/config.jsonc.before-overlay
    cp /etc/skel/.config/waybar/config.jsonc /etc/skel/.config/waybar/style.css ~/.config/waybar/
    pkill -USR2 -x waybar && echo "waybar reloaded"
fi
echo "saintctl: $(command -v saintctl); new commands: $(ls /usr/libexec/saintos/cmd | grep -cE '^(gpu|bg|mouse|io|battery)$')/5"
curl -s -T "$OUT" "http://10.0.2.2:8765/results/overlay.txt" >/dev/null && echo "overlay: done (uploaded)"
