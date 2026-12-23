#!/bin/bash
# saintctl-helper's Divine actions as root: the transient systemd unit, saved offsets, the driver-version check,
# resuming a cut-short tuning, reset. Uses the stand-in NVIDIA library. Needs root (asks sudo).
set -u
if [ "$(id -u)" != 0 ]; then
    sudo -n true 2>/dev/null || { echo "SKIP divine-helper: needs root (sudo)"; echo "divine-helper: skipped"; exit 0; }
    exec sudo SAINTOS_TEST_TMP="${SAINTOS_TEST_TMP:-}" bash "$0" "$@"
fi
. "$(dirname "$0")/lib.sh"
command -v gcc >/dev/null || skip "no gcc"
command -v systemd-run >/dev/null || skip "no systemd"
R=$ROOTFS
# Outside /home: SELinux (Tumbleweed, Fedora) won't let a system service run programs from a home folder.
A=/var/tmp/saintos-test-divine; L=/usr/local/lib/saintos-test-divine
trap 'systemctl stop saintos-divine-test 2>/dev/null; rm -rf "$A" "$L"' EXIT
systemctl stop saintos-divine-test 2>/dev/null
rm -rf "$A" "$L"; mkdir -p "$A" "$L"
gcc -shared -fPIC -O1 -o "$L/libfake-new.so" "$TESTS/fakenvml.c" || exit 1
cp "$R/usr/libexec/saintos/divine-gpu" "$L/"
cd "$A" || exit 1
echo "== A: saintctl-helper divine-start / divine-stop / divine-reset (as root, fake GPU)"
H=$L/helper.sh
sed -e "s|/sys/module/nvidia/version|$A/sysver|g" -e "s|/usr/libexec/saintos/divine-gpu|$L/gpu-wrap|g" \
    -e "s|/etc/saintos/divine|$A/etc/divine|g" -e "s|/run/saintos/divine-result|$A/run/divine-result|g" \
    -e "s|DIVINE_UNIT=saintos-divine-gpu|DIVINE_UNIT=saintos-divine-test|" "$R/usr/libexec/saintos/saintctl-helper" > "$H"
cat > "$L/gpu-wrap" <<EOW
#!/bin/sh
export FAKE_NVML_STATE=$A/state FAKE_NVML_LOG=$A/log SAINTOS_NVML_LIB=$L/libfake-new.so SAINTOS_DIVINE_RESULT=$A/run/divine-result
export SAINTOS_POWER_SUPPLY=$A/ps SAINTOS_KMSG=$A/kmsg SAINTOS_DIVINE_TICK=0.1 SAINTOS_DIVINE_RAMP=0.5 SAINTOS_DIVINE_IDLE=600 SAINTOS_DIVINE_GRACE=0.2
exec python3 $L/divine-gpu "\$@"
EOW
chmod +x "$L/gpu-wrap"
hr() { bash "$H" "$@"; }
active() { systemctl -q is-active saintos-divine-test; }
st() { cat "$A/state" 2>/dev/null; }
res() { python3 -c "import json; d=json.load(open('$A/run/divine-result')); print($1)" 2>/dev/null; }
reset_all() { systemctl stop saintos-divine-test 2>/dev/null; rm -rf etc run state log kmsg ps sysver; mkdir -p etc run ps/AC; echo Mains > ps/AC/type; echo 1 > ps/AC/online; echo "0 0" > state; : > log; : > kmsg; }
reset_all
hr divine-start tune; ok no-driver-no-unit '! active'
echo 620.85.02 > sysver
hr divine-start; ok nothing-tuned-no-unit '! active'
hr divine-start tune; ok tune-starts-unit 'active'
wait_for '[ "$(res "d[\"phase\"]")" = done ]'
out="$(hr divine-stop)"; echo "  stop: $out"
ok tune-saved '[ "$out" = "saved: core +250 MHz, memory +800 MHz (clean)" ] && ! active && [ "$(st)" = "0 0" ] && grep -qx CORE=250 etc/divine.conf && grep -qx DRIVER=620.85.02 etc/divine.conf'
hr divine-start; ok saved-starts-unit 'active'
wait_for '[ "$(st)" = "250 800" ]'; ok saved-applied '[ "$(st)" = "250 800" ]'
hr divine-start; ok second-start-harmless '[ $? = 0 ] && active'
out="$(hr divine-stop)"; ok normal-stop-quiet-and-stock '[ -z "$out" ] && ! active && [ "$(st)" = "0 0" ]'
echo 625.10 > sysver; hr divine-start; ok new-driver-stays-stock '! active'; echo 620.85.02 > sysver
cp etc/divine.conf conf.bak
sed -i 's/^CORE=.*/CORE=abc/' etc/divine.conf; hr divine-start; ok bad-conf-ignored '! active'
sed -i 's/^CORE=.*/CORE=0/; s/^MEM=.*/MEM=0/' etc/divine.conf; hr divine-start; ok zero-conf-ignored '! active'
cp conf.bak etc/divine.conf
printf 'PHASE=core\nCORE=100\nMEM=0\nFAILED=\nDRIVER=620.85.02\n' | tee etc/divine-progress >/dev/null
truncate -s 0 log; hr divine-start tune
ok resume-passed 'systemctl show -p ExecStart saintos-divine-test | grep -q -- "--resume $A/etc/divine-progress"'
wait_for '[ -s log ]'; sleep 0.3; ok resume-starts-at-100 '[ "$(head -1 log)" = "new 100 0" ]'
hr divine-stop >/dev/null
sed -i 's/^DRIVER=.*/DRIVER=610.00/' etc/divine-progress; hr divine-start tune
ok other-driver-no-resume 'active && ! systemctl show -p ExecStart saintos-divine-test | grep -q -- --resume'
hr divine-stop >/dev/null
hr divine-reset; ok reset-forgets '[ ! -e etc/divine.conf ] && [ ! -e etc/divine-progress ] && ! active && [ "$(st)" = "0 0" ]'
hr divine-start bogus 2>/dev/null; ok bad-arg-refused '[ $? != 0 ]'
systemctl stop saintos-divine-test 2>/dev/null

systemctl stop saintos-divine-test 2>/dev/null
finish
