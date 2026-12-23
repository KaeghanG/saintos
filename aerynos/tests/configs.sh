#!/bin/bash
# SaintOS's config files, checked the way the system will read them: JSON and JSONC (Waybar), TOML, XML, udev rules
# (udevadm verify), systemd units (systemd-analyze verify, system and user), sysctl keys that exist in this kernel,
# and every script's #! line pointing at an interpreter the image has.
set -u
. "$(dirname "$0")/lib.sh"
command -v python3 >/dev/null || skip "no python3"
cd "$ROOTFS" || exit 1

echo "== JSON, JSONC, TOML, XML"
cat > "$T/parse.py" <<'EOF'
import json, sys, tomllib, xml.etree.ElementTree as ET
def strip_jsonc(t):   # drop // and /* */ comments outside strings, then trailing commas
    out, i, n, s = [], 0, len(t), False
    while i < n:
        c = t[i]
        if s:
            out.append(c)
            if c == "\\": out.append(t[i + 1]); i += 1
            elif c == '"': s = False
        elif c == '"': s = True; out.append(c)
        elif t.startswith("//", i):
            while i < n and t[i] != "\n": i += 1
            continue
        elif t.startswith("/*", i):
            i = t.index("*/", i) + 2; continue
        else: out.append(c)
        i += 1
    import re
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))
bad = 0
for f in sys.argv[1:]:
    try:
        t = open(f, encoding="utf-8").read()
        if f.endswith(".jsonc") or "/waybar/config" in f: json.loads(strip_jsonc(t))
        elif f.endswith(".json"): json.loads(t)
        elif f.endswith(".toml"): tomllib.loads(t)
        elif f.endswith((".xml", ".ui")): ET.fromstring(t)
        print("ok  ", f)
    except Exception as e:
        print("BAD ", f, "-", e); bad += 1
sys.exit(1 if bad else 0)
EOF
mapfile -t files < <(find usr etc -type f \( -name '*.json' -o -name '*.jsonc' -o -name '*.toml' -o -name '*.xml' -o -name '*.ui' -o -path '*/waybar/config' \) | sort)
out="$(python3 "$T/parse.py" "${files[@]}" 2>&1)"; rc=$?
grep -v '^ok ' <<< "$out"
echo "  ${#files[@]} files"
ok structured-files-parse '[ $rc = 0 ] && [ ${#files[@]} -gt 5 ]'

echo "== udev rules"
mapfile -t rules < <(find usr/lib/udev/rules.d etc/udev/rules.d -name '*.rules' 2>/dev/null | sort)
if command -v udevadm >/dev/null && udevadm verify --help >/dev/null 2>&1; then
    out="$(udevadm verify --resolve-names=never "${rules[@]}" 2>&1)"; rc=$?
    [ $rc = 0 ] || echo "$out"
    echo "  ${#rules[@]} rule files"
    ok udev-rules-verify '[ $rc = 0 ] && [ ${#rules[@]} -gt 0 ]'
else echo "  (no udevadm verify here)"; fi

echo "== systemd units"
if command -v systemd-analyze >/dev/null; then
    # SaintOS's own programs are in the image, not on this machine: those complaints are fine when the file is in rootfs.
    filter() {
        local l p
        while IFS= read -r l; do
            [ -z "$l" ] && continue
            p="$(sed -n 's/.*Command \(\/[^ ]*\) is not executable: No such file or directory$/\1/p' <<< "$l")"
            if [ -n "$p" ] && [ -f "$ROOTFS$p" ]; then continue; fi
            echo "$l"
        done
    }
    probs="" nu=0
    for u in usr/lib/systemd/system/*.service usr/lib/systemd/system/*.timer usr/lib/systemd/system/*.path; do
        [ -e "$u" ] || continue
        probs+="$(systemd-analyze verify --man=no "$u" 2>&1 | filter)"; nu=$((nu + 1))
    done
    for u in usr/lib/systemd/user/*.service usr/lib/systemd/user/*.timer usr/lib/systemd/user/*.path; do
        [ -e "$u" ] || continue
        probs+="$(systemd-analyze --user verify --man=no "$u" 2>&1 | grep -v 'Failed to .*user manager\|bus' | filter)"; nu=$((nu + 1))
    done
    [ -n "$probs" ] && echo "$probs"
    echo "  $nu units"
    ok systemd-units-verify '[ -z "$probs" ]'
else echo "  (no systemd-analyze here)"; fi

echo "== sysctl keys"
missing="" nk=0
for f in etc/sysctl.d/*.conf usr/lib/sysctl.d/*.conf; do
    [ -e "$f" ] || continue
    while IFS= read -r k; do
        nk=$((nk + 1)); [ -e "/proc/sys/${k//.//}" ] || missing+=" $k ($f)"
    done < <(sed -n 's/^[[:space:]]*-\{0,1\}\([a-z0-9_.]*\)[[:space:]]*=.*/\1/p' "$f")
done
[ -n "$missing" ] && echo "  not in this kernel:$missing"
echo "  $nk keys"
ok sysctl-keys-exist '[ -z "$missing" ]'

echo "== #! lines"
badsb=""
while IFS= read -r f; do
    sb="$(head -n 1 "$f" | sed -n 's/^#!\([^ ]*\).*/\1/p')"
    case "$sb" in /bin/bash|/usr/bin/bash|/bin/sh|/usr/bin/sh|/usr/bin/python3|/usr/bin/env) ;; *) badsb+=" $f($sb)" ;; esac
done < <(grep -rlI '^#!' usr/bin usr/libexec usr/lib/systemd 2>/dev/null)
[ -n "$badsb" ] && echo "  unusual:$badsb"
ok shebangs-known '[ -z "$badsb" ]'

echo "== SaintOS paths that files mention exist"
GENERATED=" /usr/share/saintos/build-info /usr/bin/saint "   # made by package/build-package.sh and stone.yaml.in
nomiss=""
while IFS= read -r p; do
    [ -e ".$p" ] || [[ "$GENERATED" == *" $p "* ]] || nomiss+=" $p"
done < <(grep -rIhoE '/usr/(libexec/saintos|share/saintos|bin/saint)[A-Za-z0-9._/-]*' usr etc ../package ../build-iso.sh ../post-install.sh 2>/dev/null | sed 's/[.,:)]*$//' | sort -u)
[ -n "$nomiss" ] && echo "  missing:$nomiss"
ok referenced-paths-exist '[ -z "$nomiss" ]'

echo "== --help ranges"
badhelp=""
for f in usr/bin/* usr/libexec/saintos/cmd/*; do
    n="$(sed -n "s/.*help) sed -n '[0-9]*,\([0-9]*\)p' \"\$0\".*/\1/p" "$f" | head -n 1)"
    [ -n "$n" ] || continue
    sed -n "${n}p" "$f" | grep -q '^#' || badhelp+=" $f(line $n)"
done
[ -n "$badhelp" ] && echo "  help text runs past the comment header:$badhelp"
ok help-ranges-stay-in-header '[ -z "$badhelp" ]'

finish
