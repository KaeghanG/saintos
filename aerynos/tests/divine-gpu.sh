#!/bin/bash
# divine-gpu (Divine mode's GPU overclock) against a stand-in NVIDIA management library: tuning, back-off on GPU
# errors, battery, resume, locked GPUs, the old driver API. No NVIDIA GPU needed.
set -u
. "$(dirname "$0")/lib.sh"
command -v gcc >/dev/null || skip "no gcc (it builds the stand-in NVIDIA library)"
cd "$T" || exit 1
gcc -shared -fPIC -O1 -o libfake-new.so "$TESTS/fakenvml.c" && gcc -shared -fPIC -O1 -DOLD_ONLY -o libfake-old.so "$TESTS/fakenvml.c" || exit 1
G="python3 $ROOTFS/usr/libexec/saintos/divine-gpu"
export FAKE_NVML_STATE=$T/state FAKE_NVML_LOG=$T/log SAINTOS_NVML_LIB=$T/libfake-new.so
export SAINTOS_DIVINE_RESULT=$T/run/divine-result SAINTOS_POWER_SUPPLY=$T/ps SAINTOS_KMSG=$T/kmsg
export SAINTOS_DIVINE_TICK=0.05 SAINTOS_DIVINE_IDLE=600 SAINTOS_DIVINE_GRACE=0.3 SAINTOS_DIVINE_RAMP=1
ok() { if eval "$2"; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1   (state=$(cat state); result=$(cat run/divine-result 2>/dev/null | cut -c1-300))"; fail=$((fail+1)); fi; }
reset_all() { echo "0 0" > state; : > log; : > kmsg; rm -rf run etc ps; mkdir -p run etc ps/BAT0 ps/AC; echo Battery > ps/BAT0/type; echo Mains > ps/AC/type; echo 1 > ps/AC/online; }
res() { python3 -c "import json; d=json.load(open('$T/run/divine-result')); print($1)" 2>/dev/null; }
wait_for() { local i; for i in $(seq 1 ${2:-900}); do eval "$1" && return 0; sleep 0.05; done; echo "  (timed out waiting for: $1)"; return 1; }
xid() { echo "4,9$RANDOM,123,-;NVRM: Xid (PCI:0000:01:00): ${1:-79}, pid=4242, name=game.exe, GPU has fallen off the bus." >> kmsg; }
stop_hold() { kill -TERM "$1" 2>/dev/null; wait "$1" 2>/dev/null; }
maxcol() { awk -v c="$1" '{ print $c }' log | sort -n | tail -1; }

echo "== info, set, reset, clamp"
reset_all
$G info > info.json; cat info.json
ok info-json 'python3 -c "import json; d=json.load(open(\"info.json\")); assert d[\"core_range\"]==[-200,1000] and d[\"mem_range\"]==[-1000,3000] and d[\"api\"]==\"ClockOffsets\" and d[\"name\"].endswith(\"Laptop GPU\")"'
$G set 100 400 >/dev/null; ok set '[ "$(cat state)" = "100 400" ]'
$G reset >/dev/null; ok reset '[ "$(cat state)" = "0 0" ]'
$G set 5000 -9000 >/dev/null; ok clamp-to-driver-range '[ "$(cat state)" = "1000 -1000" ]'

echo "== clean tuning run"
reset_all
$G hold 0 0 --tune & p=$!
wait_for '[ "$(res "d[\"phase\"]")" = done ]'
stop_hold $p
ok tune-complete '[ "$(res "d[\"complete\"]")" = True ]'
ok tune-never-past-caps '[ "$(maxcol 2)" = 300 ] && [ "$(maxcol 3)" = 1000 ]'
ok tune-stock-after '[ "$(cat state)" = "0 0" ]'
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"
ok tune-saved-one-step-below '[ "$out" = "saved: core +250 MHz, memory +800 MHz (clean)" ] && grep -qx CORE=250 etc/divine.conf && grep -qx MEM=800 etc/divine.conf && grep -qx DRIVER=620.85.02 etc/divine.conf && [ ! -e etc/divine-progress ]'

echo "== GPU error while raising the core clock"
reset_all
$G hold 0 0 --tune & p=$!
wait_for 'grep -qx "new 150 0" log'; xid 79
wait_for '[ "$(res "d[\"phase\"]")" = done ]'
stop_hold $p
ok core-xid-backs-off '[ "$(res "d[\"core\"]")" = 50 ] && [ "$(res "d[\"failed\"]==[\"core\"]")" = True ]'
ok core-xid-core-frozen-during-mem 'head -n -2 log | awk "\$3>0 { print \$2 }" | sort -u | tr "\n" " " | grep -qx "50 "'
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"
ok core-xid-saved '[ "$out" = "saved: core +50 MHz, memory +800 MHz (GPU errors at core +150)" ]'

echo "== GPU error while raising memory"
reset_all
$G hold 0 0 --tune & p=$!
wait_for '[ "$(cut -d" " -f2 state)" = 600 ]'; xid 13
wait_for '[ "$(res "d[\"phase\"]")" = done ]' 20
stop_hold $p
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"
ok mem-xid-saved '[ "$out" = "saved: core +250 MHz, memory +200 MHz (GPU errors at memory +600)" ]'

echo "== holding saved offsets: battery, dropped offsets, errors"
reset_all
$G hold 100 400 & p=$!
wait_for '[ "$(cat state)" = "100 400" ]'; ok hold-applies '[ "$(cat state)" = "100 400" ]'
echo 0 > ps/AC/online; wait_for '[ "$(cat state)" = "0 0" ]'; ok battery-stock '[ "$(cat state)" = "0 0" ]'
echo 1 > ps/AC/online; wait_for '[ "$(cat state)" = "100 400" ]'; ok plugged-back '[ "$(cat state)" = "100 400" ]'
echo "0 0" > state; wait_for '[ "$(cat state)" = "100 400" ]'; ok reapplied-after-driver-drop '[ "$(cat state)" = "100 400" ]'
printf 'CORE=100\nMEM=400\nDRIVER=620.85.02\n' > etc/divine.conf
xid 31; wait_for '[ "$(cat state)" = "0 0" ]'; ok saved-xid-goes-stock '[ "$(cat state)" = "0 0" ] && [ "$(res "d[\"phase\"]")" = stock ]'
sleep 0.3; ok stays-stock '[ "$(cat state)" = "0 0" ]'
stop_hold $p
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"
ok saved-xid-lowers '[ "$out" = "lowered: GPU errors at the saved overclock; now core +50 MHz, memory +200 MHz" ] && grep -qx CORE=50 etc/divine.conf'
reset_all; $G hold 100 400 & p=$!; wait_for '[ "$(cat state)" = "100 400" ]'; stop_hold $p
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; ok normal-game-end-keeps-nothing '[ -z "$out" ] && [ ! -e etc/divine.conf ] && [ "$(cat state)" = "0 0" ]'

echo "== game ends part way, next game carries on"
reset_all
export SAINTOS_DIVINE_RAMP=1.5 SAINTOS_DIVINE_GRACE=0.1
$G hold 0 0 --tune & p=$!
wait_for 'grep -qx "new 150 0" log'; sleep 0.3; stop_hold $p
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"; cat etc/divine-progress
ok partial-saved '[ "$out" = "partial: core +50 MHz, memory +0 MHz for now; the next game carries on tuning" ] && grep -qx PHASE=core etc/divine-progress && grep -qx CORE=100 etc/divine-progress'
: > log; export SAINTOS_DIVINE_RAMP=1
$G hold 0 0 --tune --resume "$T/etc/divine-progress" & p=$!
wait_for '[ "$(res "d[\"phase\"]")" = done ]'; stop_hold $p
ok resume-starts-at-last-clean '[ "$(head -1 log)" = "new 100 0" ]'
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"
ok resume-finishes '[ "$out" = "saved: core +250 MHz, memory +800 MHz (clean)" ] && [ ! -e etc/divine-progress ]'

echo "== game crashes right after a step"
reset_all
export SAINTOS_DIVINE_RAMP=4 SAINTOS_DIVINE_GRACE=3
$G hold 0 0 --tune & p=$!
wait_for 'grep -qx "new 100 0" log'; stop_hold $p
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"; cat etc/divine-progress
ok crash-after-step-backs-off '[ "$out" = "partial: core +0 MHz, memory +0 MHz for now; the next game carries on tuning" ] && grep -qx PHASE=mem etc/divine-progress && grep -qx FAILED=core etc/divine-progress && grep -qx CORE=50 etc/divine-progress'
export SAINTOS_DIVINE_RAMP=1 SAINTOS_DIVINE_GRACE=0.3

echo "== short game, battery during tuning, locked GPU, old driver API, idle exit"
reset_all; export SAINTOS_DIVINE_RAMP=5
$G hold 0 0 --tune & p=$!; wait_for "[ -s run/divine-result ]"; stop_hold $p
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; ok short-session '[ "${out%%:*}" = short ] && [ ! -e etc/divine.conf ]'
export SAINTOS_DIVINE_RAMP=0.2
reset_all; echo 0 > ps/AC/online
$G hold 0 0 --tune & p=$!; sleep 1.2
ok no-steps-on-battery '[ "$(res "d[\"core\"]")" = 0 ] && [ "$(cat state)" = "0 0" ]'
echo 1 > ps/AC/online; wait_for '[ "$(cut -d" " -f1 state)" -ge 100 ]'; ok steps-resume-on-mains '[ "$(cut -d" " -f1 state)" -ge 100 ]'
stop_hold $p
reset_all
FAKE_NVML_LOCKED=1 timeout 5 $G hold 0 0 --tune; rc=$?
out="$($G keep "$T/etc/divine.conf" 620.85.02)"; echo "  keep: $out"
ok locked-gpu-exits-and-says-so '[ $rc = 0 ] && [ "${out%%:*}" = unsupported ] && [ ! -e etc/divine.conf ] && [ "$(cat state)" = "0 0" ]'
FAKE_NVML_LOCKED=1 $G info > info.json; ok locked-info-no-range 'python3 -c "import json; d=json.load(open(\"info.json\")); assert d[\"core_range\"]==[0,0]"'
reset_all
SAINTOS_NVML_LIB=$T/libfake-old.so $G info > info.json
ok old-api-info 'python3 -c "import json; d=json.load(open(\"info.json\")); assert d[\"api\"]==\"VfOffset\" and d[\"core_range\"]==[-200,1000]"'
SAINTOS_NVML_LIB=$T/libfake-old.so $G set 75 300 >/dev/null
ok old-api-set '[ "$(cat state)" = "75 300" ] && grep -q "^old 75 300" log'
reset_all
SAINTOS_DIVINE_IDLE=0.5 timeout 10 $G hold 100 400; rc=$?
ok idle-exit-goes-stock '[ $rc = 0 ] && [ "$(cat state)" = "0 0" ] && [ "$(res "d[\"phase\"]")" = ended ]'
rm -f run/divine-result; out="$($G keep "$T/etc/divine.conf" 620.85.02)"; ok keep-without-result '[ -z "$out" ]'

finish
