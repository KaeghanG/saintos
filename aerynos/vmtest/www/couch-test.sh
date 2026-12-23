#!/bin/bash
# SaintOS couch-mode test. Runs as a transient user unit (outside Niri), so it survives the session switches.
# Started by live.sh at its end:  systemd-run --user --collect bash -c 'curl -s 10.0.2.2:8765/couch-test.sh | bash'
H=http://10.0.2.2:8765
OUT=/tmp/couch-test.txt
exec > "$OUT" 2>&1
h() { echo; echo "=== $(date +%T) $*"; }
# The session's variables live in the user manager (niri-session imports them): load the current ones.
sess() { eval "$(systemctl --user show-environment | grep -E '^(SAINTOS_SESSION|NIRI_SOCKET|WAYLAND_DISPLAY|NIRI_CONFIG|XDG_CURRENT_DESKTOP)=' | sed 's/^/export /')"; }
wins() { niri msg --json windows 2>/dev/null | python3 -c 'import json,sys
for w in json.load(sys.stdin): print(("* " if w.get("is_focused") else "  ") + str(w.get("app_id")) + " | " + str(w.get("title"))[:60])' 2>&1; }
wait_for() {   # wait_for <mode> <seconds>
    for _ in $(seq 1 "$2"); do
        sleep 1; unset SAINTOS_SESSION NIRI_SOCKET; sess
        [ "${SAINTOS_SESSION:-}" = "$1" ] && [ -S "${NIRI_SOCKET:-/nonexistent}" ] && niri msg version >/dev/null 2>&1 && return 0
    done; return 1
}

h "desktop, before"
sess; saintctl session; echo "SAINTOS_SESSION=${SAINTOS_SESSION:-unset}"; wins

h "switch to couch"
saintctl session switch couch; echo "rc=$?"
wait_for couch 60 && echo "couch session up" || echo "FAIL: no couch session after 60 s"
sleep 20   # Gjallarhorn's start and its couch intro
echo "NIRI_CONFIG=${NIRI_CONFIG:-unset}"
ls -la "${XDG_RUNTIME_DIR}/saintos/couch.kdl" && grep -E '^(include|// Your input)' "${XDG_RUNTIME_DIR}/saintos/couch.kdl"
niri validate -c "${XDG_RUNTIME_DIR}/saintos/couch.kdl" 2>&1 | tail -2
journalctl --user -b --no-pager -t niri-session 2>/dev/null | grep -i couch | tail -3
pgrep -af couch-shell | head -2
pgrep -af -- '--couch-session' | grep -v pgrep | head -1 | cut -c1-120
wins; niri msg focused-window 2>&1 | head -4
pgrep -a waybar || echo "no waybar (right: couch mode has no bar)"
grim /tmp/couch.png 2>&1 && curl -s -T /tmp/couch.png "$H/results/couch.png" && echo "screenshot uploaded"

h "couch-shell restarts Gjallarhorn after a crash"
pkill -f -- '--couch-session' ; sleep 12
pgrep -af -- '--couch-session' | grep -v pgrep | head -1 | cut -c1-80 || echo "FAIL: not restarted"
wins

h "Switch to desktop (what Gjallarhorn's exit runs)"
saintctl session switch desktop; echo "rc=$?"
wait_for desktop 60 && echo "desktop session up" || echo "FAIL: no desktop after 60 s"
sleep 10
echo "NIRI_CONFIG=${NIRI_CONFIG:-unset (right: the desktop uses ~/.config/niri)}"
wins; pgrep -a waybar | head -1 || echo "FAIL: no waybar on the desktop"
grim /tmp/desktop-after.png 2>&1 && curl -s -T /tmp/desktop-after.png "$H/results/desktop-after.png"

h "default at login"
saintctl session default couch; cat ~/.config/saintos/session; saintctl session
saintctl session default desktop; saintctl session
saintctl session switch nonsense; echo "rc=$? (expect 1)"

h "done"
curl -s -T "$OUT" "$H/results/couch-test.txt" && echo uploaded
