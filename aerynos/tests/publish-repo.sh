#!/bin/bash
# tools/publish-repo.sh against a fake GitHub CLI (releases are folders, every call is logged): a first publish
# creates a prerelease, the order is packages > index > latest.txt > removals, unchanged packages aren't re-uploaded,
# channels only move forward (--allow-older overrides), promote copies byte for byte, a damaged folder is refused,
# and a channel that exists but can't be read stops the publish instead of letting an older build through.
set -u
. "$(dirname "$0")/lib.sh"
command -v sha256sum >/dev/null || skip "no sha256sum"

P="$(cd "$(dirname "$0")/.." && pwd)/tools/publish-repo.sh"
G="$T/github" LOG="$T/gh.log"
mkdir -p "$T/bin" "$G"
cat > "$T/bin/gh" <<'EOF'
#!/bin/bash
# Fake gh: release TAG lives in $FAKE_GH/TAG/ (files) with a "prerelease" marker; calls go to $FAKE_GH_LOG.
echo "$*" >> "$FAKE_GH_LOG"
[ "$1" = release ] || exit 2
sub="$2"; tag="$3"; shift 3
ARGS="$*"   # the rest, for upload (file paths have no spaces here) and delete-asset (its asset name comes first)
d="$FAKE_GH/$tag"
out="" dir="" json=0
while [ $# -gt 0 ]; do
    case "$1" in -O) out="$2"; shift ;; -D) dir="$2"; shift ;; --json) json=1 ;; esac
    shift
done
case "$sub" in
view)
    [ -d "$d" ] || exit 1
    if [ "$json" = 1 ]; then
        for f in "$d"/*; do [ -f "$f" ] && printf '%s\t%s\n' "$(basename "$f")" "$(stat -c %s "$f")"; done
    fi
    exit 0 ;;
create)
    mkdir -p "$d"; [[ " $ARGS " == *" --prerelease "* ]] && touch "$d/.prerelease"; : ;;
upload)
    [ -d "$d" ] || exit 1
    for a in $ARGS; do [ -f "$a" ] && cp "$a" "$d/"; done; exit 0 ;;
delete-asset)
    rm -f "$d/${ARGS%% *}" ;;
download)
    [ -d "$d" ] || exit 1
    [ -e "$FAKE_GH_BROKEN" ] && exit 1
    if [ "$out" = - ]; then cat "$d/latest.txt"; else cp "$d"/* "$dir/"; fi ;;
*) exit 2 ;;
esac
EOF
chmod +x "$T/bin/gh"
export PATH="$T/bin:$PATH" FAKE_GH="$G" FAKE_GH_LOG="$LOG" FAKE_GH_BROKEN="$T/broken" SAINTOS_GH_REPO=me/saintos

build() {   # DIR RELEASE STONE...   a release-repo.sh style folder
    local d="$1" rel="$2"; shift 2
    rm -rf "${d:?}"; mkdir -p "$d"
    for s in "$@"; do echo "stone $s" > "$d/$s"; done
    echo "index for $rel: $*" > "$d/stone.index"
    printf 'VERSION=0.1.0\nRELEASE=%s\nDATE=x\nNOTE=build %s\n' "$rel" "$rel" > "$d/latest.txt"
    (cd "$d" && sha256sum -- *.stone stone.index latest.txt > SHA256SUMS)
}
line() { grep -n -- "$1" "$LOG" | head -n 1 | cut -d: -f1; }

echo "== first publish to testing"
build "$T/r1" 2612230100 saintos-desktop-0.1.0-1-1-x86_64.stone niri-26.04-1022-1-x86_64.stone
: > "$LOG"
out="$(bash "$P" "$T/r1" testing 2>&1)"; rc=$?; echo "$out"
ok first-publish-works '[ $rc = 0 ] && [ -f "$G/repo-testing/latest.txt" ] && [ -f "$G/repo-testing/niri-26.04-1022-1-x86_64.stone" ]'
ok testing-is-prerelease '[ -e "$G/repo-testing/.prerelease" ]'
ok order-packages-index-latest '[ "$(line "upload repo-testing .*\.stone")" -lt "$(line "stone.index")" ] && [ "$(line "stone.index")" -lt "$(line "latest.txt$")" ]'

echo "== the next build: one package changed, one gone, one new"
build "$T/r2" 2612230200 saintos-desktop-0.1.0-2-1-x86_64.stone niri-26.04-1022-1-x86_64.stone gjallarhorn-0.1.0-1-1-x86_64.stone
: > "$LOG"
out="$(bash "$P" "$T/r2" testing 2>&1)"; rc=$?; echo "$out"
ok second-publish-works '[ $rc = 0 ] && grep -qx RELEASE=2612230200 "$G/repo-testing/latest.txt"'
ok unchanged-not-reuploaded '! grep -q "niri-26.04" <<< "$(grep upload "$LOG")"'
ok old-package-removed '[ ! -e "$G/repo-testing/saintos-desktop-0.1.0-1-1-x86_64.stone" ]'
ok removal-after-latest '[ "$(line "delete-asset")" -gt "$(line "latest.txt$")" ]'
ok index-matches-files '(cd "$G/repo-testing" && sha256sum -c --quiet SHA256SUMS)'

echo "== an older or equal build is refused"
build "$T/old" 2612230150 saintos-desktop-0.1.0-x-1-x86_64.stone
: > "$LOG"
out="$(bash "$P" "$T/old" testing 2>&1)"; rc=$?; echo "$out"
ok older-refused '[ $rc != 0 ] && grep -q "only move forward" <<< "$out" && grep -qx RELEASE=2612230200 "$G/repo-testing/latest.txt"'
ok refused-before-any-upload '! grep -q upload "$LOG"'
out="$(bash "$P" "$T/r2" testing 2>&1)"; rc=$?
ok same-refused '[ $rc != 0 ] && grep -q "only move forward" <<< "$out"'

echo "== --allow-older, the last resort"
out="$(bash "$P" "$T/old" testing --allow-older 2>&1)"; rc=$?; echo "$out"
ok allow-older-publishes '[ $rc = 0 ] && grep -qx RELEASE=2612230150 "$G/repo-testing/latest.txt"'
bash "$P" "$T/r2" testing --allow-older >/dev/null 2>&1

echo "== a channel that exists but can't be read: stop"
touch "$T/broken"; : > "$LOG"
out="$(bash "$P" "$T/old" testing 2>&1)"; rc=$?; echo "$out"
ok unreadable-channel-stops '[ $rc != 0 ] && grep -q "can.t be read" <<< "$out" && ! grep -q upload "$LOG"'
rm -f "$T/broken"

echo "== a damaged folder"
build "$T/bad" 2612230300 saintos-desktop-0.1.0-3-1-x86_64.stone
echo tampered >> "$T/bad/saintos-desktop-0.1.0-3-1-x86_64.stone"
out="$(bash "$P" "$T/bad" testing 2>&1)"; rc=$?
ok damaged-refused '[ $rc != 0 ] && grep -q "SHA256SUMS" <<< "$out"'
rm "$T/bad/latest.txt"
out="$(bash "$P" "$T/bad" testing 2>&1)"; rc=$?
ok missing-latest-refused '[ $rc != 0 ] && grep -q "no latest.txt" <<< "$out"'
out="$(bash "$P" "$T/r2" "Stable!" 2>&1)"; rc=$?
ok bad-channel-name '[ $rc != 0 ] && grep -q "bad channel name" <<< "$out"'

echo "== a file name GitHub would change"
build "$T/tilde" 2612230400 "gjallarhorn-0.1.0~git.1-1-1-x86_64.stone"
: > "$LOG"
out="$(bash "$P" "$T/tilde" testing 2>&1)"; rc=$?
ok unsafe-name-refused '[ $rc != 0 ] && grep -q "GitHub would rename" <<< "$out" && ! grep -q upload "$LOG"'

echo "== promote testing to stable"
out="$(bash "$P" --promote testing stable 2>&1)"; rc=$?; echo "$out"
ok promote-works '[ $rc = 0 ] && [ -f "$G/repo-stable/latest.txt" ]'
ok stable-not-prerelease '[ ! -e "$G/repo-stable/.prerelease" ]'
ok promote-byte-for-byte '(cd "$G/repo-testing" && sha256sum -- *.stone stone.index latest.txt SHA256SUMS) > "$T/a"; (cd "$G/repo-stable" && sha256sum -- *.stone stone.index latest.txt SHA256SUMS) > "$T/b"; [ "$(cat "$T/a")" = "$(cat "$T/b")" ]'
out="$(bash "$P" --promote testing stable 2>&1)"; rc=$?
ok promote-again-refused '[ $rc != 0 ] && grep -q "only move forward" <<< "$out"'

echo "== --show"
out="$(bash "$P" --show stable 2>&1)"; echo "$out" | head -n 8
ok show-lists '[ "$(grep -c "\.stone" <<< "$out")" = 3 ] && grep -qx RELEASE=2612230200 <<< "$out"'

finish
