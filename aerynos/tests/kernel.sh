#!/bin/bash
# saintctl kernel with stand-ins for moss, sudo and bootctl, and a stand-in boot loader record: the boot menu without
# root (bootctl can't read the boot partitions then), install --yes, and default by kernel name (a pattern that
# lasts through updates) or by exact entry.
set -u
. "$(dirname "$0")/lib.sh"
command -v python3 >/dev/null || skip "no python3"
K="$T/cmd-kernel"
copy_tool "$ROOTFS/usr/libexec/saintos/cmd/kernel" "$K" -e "s|/usr/libexec/saintos/lib.sh|$ROOTFS/usr/libexec/saintos/lib.sh|"
mkdir -p "$T/bin"
export PATH="$T/bin:$PATH" SAINTOS_EFIVARS="$T/efivars" CALLS="$T/calls" INSTALLED="$T/installed" BOOTCTL_JSON="$T/bootctl.json"
# moss: the installed packages from $INSTALLED; anything else is only recorded
cat > "$T/bin/moss" <<'EOF'
#!/bin/sh
if [ "$*" = "pkg list --installed" ]; then sed 's/$/ 1.0-1 - a package/' "$INSTALLED"; exit 0; fi
echo "moss $*" >> "$CALLS"
EOF
# bootctl: list works only "as root" (AS_ROOT=1); set-default is recorded
cat > "$T/bin/bootctl" <<'EOF'
#!/bin/sh
if [ "$1" = list ]; then
    [ -n "${AS_ROOT:-}" ] && { cat "$BOOTCTL_JSON"; exit 0; }
    echo "Failed to open boot partition: Permission denied" >&2; exit 1
fi
echo "bootctl $*" >> "$CALLS"
EOF
printf '#!/bin/sh\nexec "$@"\n' > "$T/bin/sudo"   # the stand-ins need no root
chmod +x "$T/bin/"*
: > "$CALLS"
printf '%s\n' linux-stable linux-saintos > "$INSTALLED"

echo "== the boot menu without root, from the boot loader's record of this start"
efivar LoaderEntries aerynos-7.3.10-83.saintos-3.conf aerynos-7.3.10-83.stable-3.conf aerynos-7.3.10-83.stable-1.conf \
    auto-windows auto-reboot-to-firmware-setup
efivar LoaderEntrySelected aerynos-7.3.10-83.stable-3.conf
out="$("$K" 2>&1)"; echo "$out"
ok lists-installed-kernels 'grep -q "^Installed: stable saintos" <<< "$out"'
ok menu-without-root 'grep -q "aerynos-7.3.10-83.stable-1.conf" <<< "$out" && ! grep -q "couldn.t read" <<< "$out"'
ok first-entry-is-default-when-none-set 'grep -q "^  \* aerynos-7.3.10-83.saintos-3.conf" <<< "$out" && [ "$(grep -c "^  \*" <<< "$out")" = 1 ]'
ok marks-the-running-entry 'grep -q "stable-3.conf    (running now)" <<< "$out"'
ok leaves-out-auto-entries '! grep -q "  auto-" <<< "$out"'
efivar LoaderEntryDefault '*.stable-*'
out="$("$K" 2>&1)"; echo "$out"
ok pattern-default-marks-newest-match 'grep -q "^  \* aerynos-7.3.10-83.stable-3.conf" <<< "$out" && [ "$(grep -c "^  \*" <<< "$out")" = 1 ]'
rm -f "$SAINTOS_EFIVARS"/LoaderEntries-*
ok no-record-no-crash '"$K" 2>&1 | grep -q "try sudo bootctl list"'
if command -v jq >/dev/null; then
    printf '%s' '[{"id":"aerynos-7.3.10-83.stable-3.conf","title":"SaintOS (stable)","isDefault":true,"type":"type1"},
{"id":"auto-reboot-to-firmware-setup","title":"Reboot Into Firmware Interface","isDefault":false,"type":"auto"}]' > "$BOOTCTL_JSON"
    out="$(AS_ROOT=1 "$K" 2>&1)"; echo "$out"
    ok root-uses-bootctl-titles 'grep -q "^  \* aerynos-7.3.10-83.stable-3.conf    SaintOS (stable)" <<< "$out" && ! grep -q "as the boot loader listed" <<< "$out"'
fi

echo "== default"
out="$("$K" default saintos 2>&1)"; echo "$out"
ok default-by-kernel-is-a-pattern 'grep -qx "bootctl set-default \*.saintos-\*" "$CALLS"'
ok default-by-kernel-says-so 'grep -q "the saintos kernel" <<< "$out"'
ok default-refuses-missing-kernel '! "$K" default lts >/dev/null 2>&1 && ! grep -q "set-default \*.lts" "$CALLS"'
"$K" default aerynos-7.3.10-83.stable-3.conf >/dev/null 2>&1
ok default-exact-entry 'grep -qx "bootctl set-default aerynos-7.3.10-83.stable-3.conf" "$CALLS"'
ok default-needs-an-argument '! "$K" default >/dev/null 2>&1'

echo "== install"
out="$("$K" install lts --yes 2>&1)"; echo "$out"
ok install-yes-answers-moss 'grep -q "^moss -y pkg add linux-lts" "$CALLS"'
ok install-tells-how-to-default 'grep -q "saintctl kernel default lts" <<< "$out"'
"$K" install lts >/dev/null 2>&1
ok install-asks-without-yes 'grep -q "^moss pkg add linux-lts" "$CALLS"'
ok install-bad-option '! "$K" install lts --now >/dev/null 2>&1'
ok install-bad-flavor '! "$K" install zen >/dev/null 2>&1'

echo "== remove"
printf '%s\n' linux-stable linux-saintos linux-lts > "$INSTALLED"
efivar LoaderEntryDefault '*.lts-*'
: > "$CALLS"
out="$("$K" remove lts --yes 2>&1)"; echo "$out"
ok remove-yes-answers-moss 'grep -qx "moss -y pkg remove linux-lts" "$CALLS"'
ok remove-clears-its-default 'grep -qx "bootctl set-default " "$CALLS" && grep -q "boots by default again" <<< "$out"'
: > "$CALLS"
"$K" remove saintos >/dev/null 2>&1
ok remove-keeps-other-default 'grep -qx "moss pkg remove linux-saintos" "$CALLS" && ! grep -q "set-default" "$CALLS"'
printf '%s\n' linux-stable > "$INSTALLED"
ok remove-refuses-last-kernel '! "$K" remove stable >/dev/null 2>&1'
ok help-names-default-flavor '"$K" --help | grep -q "default FLAVOR"'

finish
