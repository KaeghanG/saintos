# Shared by the SaintOS test suites (sourced). Each suite tests the files in ../rootfs from a scratch folder, with
# fake hardware and stand-in commands, so it runs on any Linux machine with bash and python3.
ROOTFS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../rootfs" && pwd)"
TESTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUITE="$(basename "$0" .sh)"
T="${SAINTOS_TEST_TMP:-/tmp/saintos-tests}/$SUITE"
rm -rf "${T:?}"; mkdir -p "$T"
pass=0; fail=0

# ok NAME 'shell test'   one check: PASS or FAIL (with what was tested)
ok() {
    if eval "$2"; then echo "PASS $1"; pass=$((pass + 1))
    else echo "FAIL $1   [$2]"; fail=$((fail + 1)); fi
}
# wait_for 'shell test' [tries]   poll every 50 ms (default: 30 s)
wait_for() {
    local i
    for ((i = 0; i < ${2:-600}; i++)); do eval "$1" && return 0; sleep 0.05; done
    echo "  (timed out waiting for: $1)"; return 1
}
# copy_tool SRC DEST [sed expressions...]   a copy of a SaintOS script with its fixed paths pointed into the test
copy_tool() {
    local src="$1" dest="$2"; shift 2
    mkdir -p "$(dirname "$dest")"
    if [ $# -gt 0 ]; then sed "$@" "$src" > "$dest"; else cp "$src" "$dest"; fi
    chmod +x "$dest"
}
# efivar NAME VALUE...   a stand-in systemd-boot variable in $SAINTOS_EFIVARS: 4 attribute bytes, then the values
# as NUL-terminated UTF-16 strings (what saint_loader_var reads)
efivar() {
    mkdir -p "$SAINTOS_EFIVARS"
    python3 -c 'import sys
open(sys.argv[1], "wb").write(b"\x06\x00\x00\x00" + "".join(i + "\0" for i in sys.argv[2:]).encode("utf-16-le"))' \
        "$SAINTOS_EFIVARS/$1-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f" "${@:2}"
}
skip() { echo "SKIP $SUITE: $*"; echo "$SUITE: skipped"; exit 0; }
finish() { echo "$SUITE: $pass passed, $fail failed"; [ "$fail" = 0 ]; }
