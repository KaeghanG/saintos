#!/bin/bash
# update-channel (SaintOS's own update channel) and saintctl update status/channel/--check, against fake channels
# (file:// folders and a local web server) and a stand-in moss that keeps its repo files in the test folder.
set -u
. "$(dirname "$0")/lib.sh"
command -v curl >/dev/null || skip "no curl"
command -v python3 >/dev/null || skip "no python3"

E="$T/etc"; mkdir -p "$E/moss/repo.d" "$E/saintos" "$T/share" "$T/bin" "$T/chan/stable" "$T/chan/testing" "$T/web/repo-stable"
U="$T/update-channel"
copy_tool "$ROOTFS/usr/libexec/saintos/update-channel" "$U" \
    -e "s|^PATH=/usr/sbin:/usr/bin|PATH=$T/bin:/usr/sbin:/usr/bin|" \
    -e "s|/etc/moss/repo.d|$E/moss/repo.d|g" -e "s|/etc/saintos/update.conf|$E/saintos/update.conf|g" \
    -e "s|/usr/share/saintos/update.conf|$T/share/update.conf|g" -e 's|\[ "$(id -u)" = 0 \]|true|'
export SAINTOS_BUILD_INFO="$T/build-info"
printf 'VERSION=0.1.0\nRELEASE=50\nBUILT=2026-12-20T00:00Z\n' > "$T/build-info"
# The ISO's own repository holds build 50 too (this system was installed from it). Odd names are ignored.
LR="$T/localrepo"; mkdir -p "$LR"; export SAINTOS_LOCAL_REPO="$LR"
: > "$LR/saintos-desktop-0.1.0-50-1-x86_64.stone"; : > "$LR/saintos-desktop-0.1.0-7-1-x86_64.stone"
: > "$LR/saintos-desktop-junk.stone"; : > "$LR/niri-26.04-1022-1-x86_64.stone"
sed "s|^REPO_URL=.*|REPO_URL=file://$T/chan/%s|" "$ROOTFS/usr/share/saintos/update.conf" > "$T/share/update.conf"
ok shipped-defaults 'grep -qx CHANNEL=stable "$ROOTFS/usr/share/saintos/update.conf" && grep -qx "REPO_URL=https://github.com/KaeghanG/saintos/releases/download/repo-%s" "$ROOTFS/usr/share/saintos/update.conf"'

# Stand-in moss: logs its arguments and keeps repo files like moss does (name.kdl with uri and active).
cat > "$T/bin/moss" <<EOF
#!/bin/bash
echo "\$*" >> "$T/moss.log"
[ "\$1" = -y ] && shift
[ "\$1" = repo ] || exit 0
d="$E/moss/repo.d"
case "\$2" in
    add) printf '%s {\n    uri "%s"\n    priority 20\n    active #true\n}\n' "\$3" "\$4" > "\$d/\$3.kdl" ;;
    remove) rm -f "\$d/\$3.kdl" ;;
    enable) sed -i 's/active #false/active #true/' "\$d/\$3.kdl" ;;
    disable) sed -i 's/active #true/active #false/' "\$d/\$3.kdl" ;;
esac
EOF
chmod +x "$T/bin/moss"
K="$E/moss/repo.d/saintos-online.kdl"
st() { "$U" "$@" | sed -n 's/^STATE=//p'; }
rel() { printf 'VERSION=0.1.0\nRELEASE=%s\nDATE=2026-12-23T02:15Z\n' "$1" > "$T/chan/$2/latest.txt"; : > "$T/chan/$2/stone.index"; }
mlog() { cat "$T/moss.log" 2>/dev/null; }
clear_log() { : > "$T/moss.log"; }

echo "== check and apply"
ok unpublished '[ "$(st check)" = unpublished ]'
ok local-release '"$U" check | grep -qx LOCAL_RELEASE=50 && "$U" check | grep -qx REPO_ACTIVE=0'
clear_log; out="$("$U" apply)"
ok unpublished-no-repo '! [ -e "$K" ] && [ -z "$(mlog)" ] && echo "$out" | grep -qx REPO=off'
rel 70 stable; clear_log; out="$("$U" apply)"
ok newer-adds-repo 'echo "$out" | grep -qx STATE=newer && echo "$out" | grep -qx REMOTE_RELEASE=70 && grep -q "uri \"file://$T/chan/stable/stone.index\"" "$K" && mlog | grep -q "repo add saintos-online file://$T/chan/stable/stone.index --priority 20"'
clear_log; "$U" apply >/dev/null; ok apply-again-quiet '[ -z "$(mlog)" ]'
rel 50 stable; clear_log; ok same-stays-on '[ "$(st apply)" = same ] && [ -z "$(mlog)" ] && grep -q "active #true" "$K"'
rel 40 stable; clear_log; ok older-switches-off '[ "$(st apply)" = older ] && grep -q "active #false" "$K" && mlog | grep -q "repo disable saintos-online"'
clear_log; "$U" apply >/dev/null; ok older-again-quiet '[ -z "$(mlog)" ]'
rel 90 stable; clear_log; ok newer-switches-on '[ "$(st apply)" = newer ] && grep -q "active #true" "$K" && mlog | grep -q "repo enable" && ! mlog | grep -q "repo add"'

echo "== channels"
echo "CHANNEL=testing" > "$E/saintos/update.conf"; rel 95 testing; clear_log
ok testing-replaces-repo '[ "$(st apply)" = newer ] && grep -q "chan/testing/stone.index" "$K" && mlog | grep -q "repo remove saintos-online" && mlog | grep -q "repo add saintos-online file://$T/chan/testing/"'
echo "CHANNEL=off" > "$E/saintos/update.conf"; clear_log
ok off-switches-off '[ "$(st apply)" = off ] && grep -q "active #false" "$K"'
echo "CHANNEL=../../evil" > "$E/saintos/update.conf"; ok bad-channel-is-stable '"$U" check | grep -qx CHANNEL=stable'
printf 'CHANNEL=stable\nREPO_URL=https://x.example/a b"c\n' > "$E/saintos/update.conf"; ok bad-url-refused '[ "$(st check)" = bad-url ]'
printf 'CHANNEL=stable\nREPO_URL=http://127.0.0.1:9/%%s\n' > "$E/saintos/update.conf"; clear_log
ok offline-switches-off '[ "$(st apply)" = offline ] && grep -q "active #false" "$K"'
: > "$E/saintos/update.conf"

echo "== after this system took a build from the channel: never back to the ISO's older copy"
rel 90 stable; "$U" apply >/dev/null
printf 'VERSION=0.1.0\nRELEASE=90\n' > "$T/build-info"          # build 90 from the channel; the ISO has 50
printf 'CHANNEL=stable\nREPO_URL=http://127.0.0.1:9/%%s\n' > "$E/saintos/update.conf"; clear_log
out="$("$U" apply)"; ok offline-keeps 'echo "$out" | grep -qx STATE=offline && echo "$out" | grep -qx REPO=kept && grep -q "active #true" "$K" && grep -q "chan/stable/stone.index" "$K" && [ -z "$(mlog)" ]'
: > "$E/saintos/update.conf"; mv "$T/chan/stable/latest.txt" "$T/chan/stable/latest.away"; clear_log
out="$("$U" apply)"; ok unpublished-keeps 'echo "$out" | grep -qx STATE=unpublished && echo "$out" | grep -qx REPO=kept && grep -q "active #true" "$K" && [ -z "$(mlog)" ]'
mv "$T/chan/stable/latest.away" "$T/chan/stable/latest.txt"
echo CHANNEL=off > "$E/saintos/update.conf"; clear_log
out="$("$U" apply)"; ok off-keeps 'echo "$out" | grep -qx REPO=kept && grep -q "active #true" "$K" && [ -z "$(mlog)" ]'
echo CHANNEL=testing > "$E/saintos/update.conf"; rel 60 testing; clear_log
out="$("$U" apply)"; ok switch-to-older-channel-waits 'echo "$out" | grep -qx STATE=older && echo "$out" | grep -qx REPO=kept && echo "$out" | grep -qx "KEPT_URI=file://$T/chan/stable/stone.index" && grep -q "chan/stable/stone.index" "$K" && [ -z "$(mlog)" ]'
rel 95 testing; clear_log
out="$("$U" apply)"; ok switches-when-caught-up 'echo "$out" | grep -qx REPO=on && grep -q "chan/testing/stone.index" "$K" && grep -q "active #true" "$K"'
printf 'VERSION=0.1.0\nRELEASE=95\n' > "$T/build-info"; rel 80 testing; clear_log
out="$("$U" apply)"; ok channel-went-back 'echo "$out" | grep -qx STATE=older && echo "$out" | grep -qx REPO=on && echo "$out" | grep -qx WHY=channel-went-back && grep -q "active #true" "$K" && [ -z "$(mlog)" ]'
printf 'VERSION=0.1.0\nRELEASE=50\n' > "$T/build-info"; echo CHANNEL=off > "$E/saintos/update.conf"; clear_log
out="$("$U" apply)"; ok off-when-iso-has-the-build 'echo "$out" | grep -qx REPO=off && grep -q "active #false" "$K"'
: > "$E/saintos/update.conf"

echo "== what the channel says"
printf 'RELEASE=12ab\n' > "$T/chan/stable/latest.txt"; ok bad-release '[ "$(st check)" = bad ]'
printf 'VERSION=0.2.0;rm -rf /\nRELEASE=99\nDATE=2026-12-23\nNOTE=Divine mode\nNOTE=\033[31mred\033[0m text\n' > "$T/chan/stable/latest.txt"
out="$("$U" check)"
ok version-cleaned 'echo "$out" | grep -qx "REMOTE_VERSION=0.2.0rm-rf"'
ok notes-kept-and-cleaned 'echo "$out" | grep -qx "NOTE=Divine mode" && ! echo "$out" | grep -q $'"'"'\033'"'"' && echo "$out" | grep -q "^NOTE=\[31mred"'
rm -f "$T/build-info"; ok no-build-info-means-0 '"$U" check | grep -qx INSTALLED_RELEASE=0 && [ "$(st check)" = newer ]'
printf 'VERSION=0.1.0\nRELEASE=50\n' > "$T/build-info"

echo "== over HTTP (like GitHub)"
port=$((20000 + RANDOM % 20000))
(cd "$T/web" && exec python3 -m http.server "$port" --bind 127.0.0.1 >/dev/null 2>&1) & web=$!
wait_for "curl -s -o /dev/null http://127.0.0.1:$port/" 100
printf 'CHANNEL=stable\nREPO_URL=http://127.0.0.1:%s/repo-%%s\n' "$port" > "$E/saintos/update.conf"
ok http-404-unpublished '[ "$(st check)" = unpublished ]'
printf 'VERSION=0.1.0\nRELEASE=120\nDATE=2026-12-23\n' > "$T/web/repo-stable/latest.txt"; : > "$T/web/repo-stable/stone.index"
clear_log; ok http-newer '[ "$(st apply)" = newer ] && grep -q "uri \"http://127.0.0.1:$port/repo-stable/stone.index\"" "$K"'
kill "$web" 2>/dev/null; wait "$web" 2>/dev/null

echo "== saintctl update status / channel / --check"
S="$T/sys"; mkdir -p "$S/bin"
copy_tool "$ROOTFS/usr/libexec/saintos/cmd/update" "$S/cmd-update" \
    -e "s|/usr/libexec/saintos/update-channel|$U|g" -e "s|/usr/libexec/saintos/lib.sh|$ROOTFS/usr/libexec/saintos/lib.sh|" \
    -e "s|/etc/saintos/update.conf|$E/saintos/update.conf|g" -e "s|mkdir -p /etc/saintos|mkdir -p $E/saintos|"
printf '#!/bin/sh\nexec "$@"\n' > "$S/bin/sudo"
printf '#!/bin/sh\necho "Checking for updates..."; echo "System packages: 3"\n' > "$S/bin/saintctl"
cat > "$S/bin/moss" <<EOF
#!/bin/sh
[ "\$1 \$2" = "state get-active" ] && { echo 7; exit 0; }
exec "$T/bin/moss" "\$@"
EOF
chmod +x "$S"/bin/*
: > "$E/saintos/update.conf"; printf 'VERSION=0.1.0\nRELEASE=130\nDATE=2026-12-24T01:00Z\nNOTE=New theme\n' > "$T/chan/stable/latest.txt"
sed -i "s|^REPO_URL=.*|REPO_URL=file://$T/chan/%s|" "$T/share/update.conf"
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" status)"; echo "$out" | sed 's/^/  | /'
ok status-words 'echo "$out" | grep -q "^SaintOS build: 0.1.0 build 50" && echo "$out" | grep -q "build 130 (2026-12-24T01:00Z) is on the stable channel" && echo "$out" | grep -q "  - New theme" && echo "$out" | grep -q "System state:  #7"'
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" channel testing)"
ok channel-writes-conf 'grep -qx CHANNEL=testing "$E/saintos/update.conf" && echo "$out" | grep -q "^SaintOS channel: testing"'
PATH="$S/bin:$PATH" "$S/cmd-update" channel stable >/dev/null
ok channel-replaces-line '[ "$(grep -c ^CHANNEL= "$E/saintos/update.conf")" = 1 ] && grep -qx CHANNEL=stable "$E/saintos/update.conf"'
PATH="$S/bin:$PATH" "$S/cmd-update" channel nonsense >/dev/null 2>&1; ok channel-refuses-unknown '[ $? != 0 ]'
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" --check)"
ok check-lists-both 'echo "$out" | grep -q "is on the stable channel" && echo "$out" | grep -q "System packages: 3"'
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" --help)"; ok help-lists-channel 'echo "$out" | grep -q "saintctl update channel stable|testing|off"'

echo "== words for the cases that keep or go back"
printf 'VERSION=0.1.0\nRELEASE=200\n' > "$T/build-info"         # newer than the ISO's 50 and than stable's 130
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" channel off 2>&1)"; rc=$?
ok channel-off-refused '[ $rc != 0 ] && echo "$out" | grep -q "turning the channel off would put that older build back" && grep -qx CHANNEL=stable "$E/saintos/update.conf"'
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" status)"
ok status-went-back 'echo "$out" | grep -q "The stable channel went back to build 130 (this system has 200)"'
rel 140 testing
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" channel testing)"
ok status-waits 'echo "$out" | grep -q "The testing channel (build 140) is behind this system (build 200): SaintOS keeps following stable until testing catches up"'
printf 'CHANNEL=testing\nREPO_URL=http://127.0.0.1:9/repo-%%s\n' > "$E/saintos/update.conf"
out="$(PATH="$S/bin:$PATH" "$S/cmd-update" status)"
ok status-offline-kept 'echo "$out" | grep -q "Couldn.t reach the SaintOS testing channel" && echo "$out" | grep -q "^Following:     stable (moss installs from it)"'
out="$("$U" apply)"; ok apply-offline-kept 'echo "$out" | grep -qx REPO=kept && grep -q "chan/stable/stone.index" "$K"'

finish
