#!/bin/bash
# SaintOS's config files, checked the way the system will read them: JSON and JSONC (Waybar), TOML, XML, udev rules
# (udevadm verify), systemd units (systemd-analyze verify, system and user), sysctl keys that exist in this kernel,
# every script's #! line pointing at an interpreter the image has, and what saintctl theme writes (Niri's include with
# niri validate and the glass shaders with glslangValidator when they are here, and the lock screen).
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

echo "== argparse help strings (Python 3.14 refuses a stray % in them, for every command, not just --help)"
badpct="$(python3 - usr/bin/* usr/libexec/saintos/cmd/* usr/libexec/saintos/* 2>/dev/null <<'PY'
import ast, re, sys
bad = re.compile(r"%(?!%|\([a-z_]+\)[a-z])")
for f in sys.argv[1:]:
    try:
        src = open(f, encoding="utf-8").read()
    except (OSError, UnicodeDecodeError):
        continue
    if not src.startswith("#!") or "python" not in src.splitlines()[0]:
        continue
    consts = {}
    tree = ast.parse(src, f)
    for n in ast.walk(tree):   # module-level NAME = "string", to see into f-strings
        if isinstance(n, ast.Assign) and isinstance(n.value, ast.Constant) and isinstance(n.value.value, str):
            for t in n.targets:
                if isinstance(t, ast.Name):
                    consts[t.id] = n.value.value
    for n in ast.walk(tree):
        if not isinstance(n, ast.Call):
            continue
        for k in n.keywords:
            if k.arg != "help":
                continue
            v = k.value
            if isinstance(v, ast.Constant) and isinstance(v.value, str):
                text = v.value
            elif isinstance(v, ast.JoinedStr):
                text = "".join(p.value if isinstance(p, ast.Constant) else
                               consts.get(getattr(p.value, "id", ""), "") for p in v.values)
            else:
                continue
            if bad.search(text):
                print(f"{f}:{k.value.lineno}")
PY
)"
[ -n "$badpct" ] && echo "  raw % in help: $badpct"
ok argparse-help-has-no-raw-percent '[ -z "$badpct" ]'

echo "== presets match what post-install.sh switches on and off (moss presets new services from these files)"
presetbad="$(python3 - ../post-install.sh usr/lib/systemd/system-preset/40-saintos.preset usr/lib/systemd/user-preset/40-saintos.preset <<'PY'
import re, sys
post, sysp, userp = (open(f, encoding="utf-8").read() for f in sys.argv[1:4])
def preset(text):
    d = {}
    for line in text.splitlines():
        w = line.split()
        if len(w) >= 2 and w[0] in ("enable", "disable") and not line.startswith("#"):
            d.setdefault(w[1], w[0])
    return d
sp, up = preset(sysp), preset(userp)
post = post.replace("\\\n", " ")
want = []   # (kind, unit, enable|disable)
m = re.search(r"for unit in ([^;]+); do\s+enable_unit", post)
want += [("system", u, "enable") for u in m.group(1).split()] if m else [("system", "?", "enable-list-not-found")]
want += [("user", u, "enable") for u in re.findall(r"systemctl --global enable (\S+)", post)]
want += [("system", u, "enable") for u in re.findall(r"^systemctl enable (\S+)", post, re.M)]
m = re.search(r"for dm in ([^;]+); do\s+systemctl disable", post)
want += [("system", u, "disable") for u in (m.group(1).split() if m else [])]
want += [("system", u, "disable") for u in re.findall(r"^systemctl disable (\S+)", post, re.M)]
for kind, unit, how in want:
    if re.search(r"@[^.]+\.", unit):   # an instance (kmsconvt@tty1): a preset line can't name one
        continue
    got = (sp if kind == "system" else up).get(unit)
    if got != how:
        print(f"{kind} {unit}: post-install.sh says {how}, 40-saintos.preset says {got or 'nothing'}")
PY
)"
[ -n "$presetbad" ] && echo "$presetbad" | sed 's/^/  /'
ok presets-match-post-install '[ -z "$presetbad" ]'

echo "== --help ranges"
badhelp=""
for f in usr/bin/* usr/libexec/saintos/cmd/*; do
    n="$(sed -n "s/.*help) sed -n '[0-9]*,\([0-9]*\)p' \"\$0\".*/\1/p" "$f" | head -n 1)"
    [ -n "$n" ] || continue
    sed -n "${n}p" "$f" | grep -q '^#' || badhelp+=" $f(line $n)"
done
[ -n "$badhelp" ] && echo "  help text runs past the comment header:$badhelp"
ok help-ranges-stay-in-header '[ -z "$badhelp" ]'

echo "== saintctl theme: Niri's include (glass on and off, eased, valid), the glass shaders compile, a still lock screen"
TH="$T/theme"; mkdir -p "$TH/home/.config/saintos" "$TH/home/.config/niri" "$TH/home/.config/hypr"
copy_tool usr/libexec/saintos/cmd/theme "$TH/theme" -e "s|/usr/libexec/saintos|$ROOTFS/usr/libexec/saintos|g" \
    -e "s|/usr/share/saintos|$ROOTFS/usr/share/saintos|g"
printf 'LIGHT=off\nSEASONS=off\n' > "$TH/home/.config/saintos/light.conf"   # the same output at any hour and season
th() { HOME="$TH/home" XDG_DATA_HOME="$TH/home/.local/share" XDG_STATE_HOME="$TH/state" "$TH/theme" "$@" > /dev/null 2> "$TH/err"; }
K="$TH/home/.config/niri/saintos-theme.kdl" H="$TH/home/.config/hypr/saintos-theme.conf"
cp etc/skel/.config/niri/config.kdl "$TH/home/.config/niri/config.kdl"; : > "$TH/home/.config/niri/saintos-outputs.kdl"
cp etc/skel/.config/hypr/hyprlock.conf "$TH/home/.config/hypr/hyprlock.conf"
th set stained-glass --home "$TH/home" --no-reload; rc=$?
[ -s "$TH/err" ] && sed 's/^/  /' "$TH/err"
ok theme-renders '[ $rc = 0 ] && [ ! -s "$TH/err" ] && ! grep -qE "@[A-Z][A-Z0-9_]*@" "$K" "$H"'
ok glass-on-two-shaders '[ "$(grep -c custom-shader "$K")" = 2 ]'
# Eased and quick: no linear curve, open at most 300 ms, close at most 200 ms.
ok glass-eased-and-quick '! grep -q "curve \"linear\"" "$K" && awk "/window-open/ { w = \"o\" } /window-close/ { w = \"c\" }
    /duration-ms/ { if ((w == \"o\" && \$2 > 300) || (w == \"c\" && \$2 > 200)) bad = 1 } END { exit bad }" "$K"'
if command -v niri >/dev/null; then
    ok niri-validates-glass-on 'niri validate -c "$TH/home/.config/niri/config.kdl" >/dev/null 2>&1'
else echo "  (no niri here to validate the config)"; fi
if command -v glslangValidator >/dev/null; then   # each shader the way Niri builds it: its prelude, the shader, main()
    mapfile -t frags < <(python3 - "$K" "$TH" <<'PY'
import re, sys
kdl, out = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2]
pre = "#version 100\nprecision highp float;\nvarying vec2 niri_v_coords;\nuniform vec2 niri_size;\nuniform mat3 niri_input_to_geo;\n" \
      "uniform vec2 niri_geo_size;\nuniform sampler2D niri_tex;\nuniform mat3 niri_geo_to_tex;\nuniform float niri_progress;\n" \
      "uniform float niri_clamped_progress;\nuniform float niri_random_seed;\nuniform float niri_alpha;\nuniform float niri_scale;\n"
for name, src in re.findall(r'(window-open|window-close) \{[^{}]*?custom-shader r#"(.*?)"#', kdl, re.S):
    fn = "open_color" if name == "window-open" else "close_color"
    main = "\nvoid main() {\n    vec3 coords_geo = niri_input_to_geo * vec3(niri_v_coords, 1.0);\n" \
           "    gl_FragColor = %s(coords_geo, vec3(niri_geo_size, 1.0)) * niri_alpha;\n}\n" % fn
    open(f"{out}/{name}.frag", "w", encoding="utf-8").write(pre + src + main)
    print(f"{out}/{name}.frag")
PY
)
    badglsl=""
    for f in "${frags[@]}"; do glslangValidator "$f" > "$f.log" 2>&1 || { badglsl+=" $(basename "$f")"; sed 's/^/  /' "$f.log"; }; done
    ok glass-shaders-compile '[ ${#frags[@]} = 2 ] && [ -z "$badglsl" ]'
else echo "  (no glslangValidator here to compile the shaders)"; fi
th glass off
ok glass-off-niri-own '[ "$(grep -c custom-shader "$K")" = 0 ] && [ -e "$TH/home/.config/saintos/glass-off" ]'
if command -v niri >/dev/null; then
    ok niri-validates-glass-off 'niri validate -c "$TH/home/.config/niri/config.kdl" >/dev/null 2>&1'
fi
th glass on
ok glass-back-on '[ "$(grep -c custom-shader "$K")" = 2 ] && [ ! -e "$TH/home/.config/saintos/glass-off" ]'
# The lock screen: one still picture (the rose window fully lit), no image swapped on a timer; whole-number hyprlock
# animation speeds (it drops fractions) with curves that exist.
lit="$(find usr/share/saintos/themes/stained-glass/lock -name 'fill-*.png' | sort | tail -n 1)"
img="$(sed -n 's/^\$emblem = //p' "$H")"
echo "  lock picture: ${img#"$ROOTFS"/} (the last fill frame: ${lit:-none})"
ok lock-image-is-lit-window '[ -n "$lit" ] && [ "$img" = "$ROOTFS/$lit" ] && [ -f "$img" ]'
ok lock-frame-gives-the-same '[ "$(bash usr/libexec/saintos/lock-frame "$(sed -n "s/^\$lockframes = //p" "$H")" x)" = "$img" ] \
    && [ "$(bash usr/libexec/saintos/lock-frame none /e.png)" = /e.png ]'
ok lock-screen-still '! grep -qE "^[[:space:]]*reload_(time|cmd)" etc/skel/.config/hypr/hyprlock.conf \
    && grep -qE "^[[:space:]]*path = \\\$emblem" etc/skel/.config/hypr/hyprlock.conf'
badanim="$(awk -F'[=,]' '/^[[:space:]]*bezier =/ { gsub(/ /, "", $2); b[$2] = 1 }
    /^[[:space:]]*animation =/ { gsub(/ /, "", $4); gsub(/ /, "", $5)
        if ($4 !~ /^[0-9]+$/ || !($5 in b || $5 == "linear" || $5 == "default")) print $0 }' "$H")"
[ -n "$badanim" ] && echo "  $badanim"
ok lock-animations-sane '[ -z "$badanim" ] && grep -q "animation = fadeIn" "$H" \
    && ! grep -qE "^[[:space:]]*animation = " etc/skel/.config/hypr/hyprlock.conf'

echo "== saintctl theme: an update's new templates reach a home at the next login or light tick"
D="$TH/state/saintos/templates-drawn"
ok templates-drawn-recorded '[ -s "$D" ]'
th light tick   # the first tick notes the light it has seen (Stained Glass has lights): later ones only compare
: > "$K"; th light tick
ok tick-keeps-when-unchanged '[ ! -s "$K" ]'
echo old > "$D"; th light tick
ok tick-redraws-after-update '[ "$(grep -c custom-shader "$K")" = 2 ] && [ "$(cat "$D")" != old ]'
mkdir -p "$TH/bin"; printf '#!/bin/sh\nexit 0\n' > "$TH/bin/swaybg"; chmod +x "$TH/bin/swaybg"   # the wallpaper, stubbed
: > "$K"; : > "$H"; echo old > "$D"; PATH="$TH/bin:$PATH" th wallpaper
ok login-redraws-after-update '[ "$(grep -c custom-shader "$K")" = 2 ] && grep -q "animation = fadeIn" "$H"'

finish
