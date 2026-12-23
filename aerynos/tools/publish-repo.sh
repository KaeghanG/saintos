#!/bin/bash
# Publish a SaintOS package repository to a channel: a GitHub release named repo-<channel> whose files are a moss
# repository (stone.index, the .stone packages, latest.txt, SHA256SUMS). saintctl update reads it.
#
#   tools/publish-repo.sh DIR testing|stable        DIR from tools/release-repo.sh (its out/repo)
#   tools/publish-repo.sh --promote testing stable  copy what testing holds to stable, unchanged
#   tools/publish-repo.sh --show CHANNEL            what a channel holds now
#
# A channel only moves forward: a build whose RELEASE isn't higher than the channel's is refused. To pull a bad
# build, publish a fixed one; or, as a last resort, add --allow-older (after DIR or the promote channels): every
# machine following the channel then goes back to that build at its next update.
#
# Needs the GitHub CLI, logged in with write access to the repository (SAINTOS_GH_REPO, default KaeghanG/saintos).
# Order matters for machines updating while this runs: new packages first, then the index and latest.txt, and only
# then the old packages go, so no index ever names a file that isn't there.
set -euo pipefail

GH_REPO="${SAINTOS_GH_REPO:-KaeghanG/saintos}"
die() { echo "publish-repo: $*" >&2; exit 1; }
command -v gh >/dev/null || die "the GitHub CLI (gh) is missing"
valid_channel() { [[ "$1" =~ ^[a-z0-9-]{1,32}$ ]] || die "bad channel name '$1'"; }
ALLOW_OLDER=0
args=()
for a in "$@"; do [ "$a" = --allow-older ] && ALLOW_OLDER=1 || args+=("$a"); done
set -- "${args[@]}"
exists() { gh release view "repo-$1" -R "$GH_REPO" >/dev/null 2>&1; }
channel_release() {   # the RELEASE the channel holds now; nothing for a new channel; stops if it can't tell
    local txt
    exists "$1" || return 0
    txt="$(gh release download "repo-$1" -R "$GH_REPO" -p latest.txt -O - 2>/dev/null)" \
        || die "the $1 channel exists but its latest.txt can't be read: not publishing blind (try again, or check it with --show)"
    sed -n 's/^RELEASE=\([0-9]\{1,18\}\)$/\1/p' <<< "$txt" | head -n 1
}

assets() {   # NAME<TAB>SIZE for every file on the channel's release
    gh release view "repo-$1" -R "$GH_REPO" --json assets -q '.assets[] | "\(.name)\t\(.size)"' 2>/dev/null
}

publish() {
    local dir="$1" ch="$2" tag f name size old have
    valid_channel "$ch"; tag="repo-$ch"
    for f in stone.index latest.txt SHA256SUMS; do [ -f "$dir/$f" ] || die "$dir has no $f (make it with tools/release-repo.sh)"; done
    (cd "$dir" && sha256sum -c --quiet SHA256SUMS) || die "$dir doesn't match its SHA256SUMS"
    grep -q '^RELEASE=[0-9]' "$dir/latest.txt" || die "$dir/latest.txt has no RELEASE"
    # GitHub renames uploads with other characters (a ~, a space...): the index would then name a missing file.
    for f in "$dir"/*.stone; do
        [[ "$(basename "$f")" =~ ^[A-Za-z0-9._-]+$ ]] \
            || die "$(basename "$f"): GitHub would rename this file (only letters, digits, . _ - stay), so the index would point at nothing. Build the folder again with package/build-package.sh, which gives packages safe names"
    done
    local new_rel have_rel
    new_rel="$(sed -n 's/^RELEASE=\([0-9]\{1,18\}\)$/\1/p' "$dir/latest.txt" | head -n 1)"
    have_rel="$(channel_release "$ch")" || exit 1
    if [ -n "$have_rel" ] && [ "$new_rel" -le "$have_rel" ] && [ "$ALLOW_OLDER" = 0 ]; then
        die "the $ch channel already has build $have_rel; this is build $new_rel. Channels only move forward (see --allow-older in --help)"
    fi
    if ! exists "$ch"; then
        local pre=()
        [ "$ch" = stable ] || pre=(--prerelease)
        gh release create "$tag" -R "$GH_REPO" --title "SaintOS packages: $ch" --latest=false "${pre[@]}" \
            --notes "The SaintOS $ch channel: a moss repository that \`saintctl update\` installs from. Not for downloading by hand." \
            || die "couldn't create the release $tag"
    fi
    old="$(assets "$ch")" || die "couldn't list the files on the $ch channel"
    # 1. Packages this channel doesn't have yet (same name and size: already there).
    for f in "$dir"/*.stone; do
        name="$(basename "$f")"; size="$(stat -c %s "$f")"
        have="$(printf '%s\n' "$old" | awk -F'\t' -v n="$name" '$1 == n { print $2 }')"
        [ "$have" = "$size" ] && continue
        echo "upload $name"
        gh release upload "$tag" -R "$GH_REPO" --clobber "$f" || die "uploading $name failed"
    done
    # 2. The index, the checksums and latest.txt: machines see the new build from here on.
    gh release upload "$tag" -R "$GH_REPO" --clobber "$dir/stone.index" "$dir/SHA256SUMS" || die "uploading the index failed"
    gh release upload "$tag" -R "$GH_REPO" --clobber "$dir/latest.txt" || die "uploading latest.txt failed"
    # 3. Packages the new index doesn't list any more.
    printf '%s\n' "$old" | cut -f1 | while read -r name; do
        case "$name" in *.stone) [ -e "$dir/$name" ] || { echo "remove $name"; gh release delete-asset "$tag" "$name" -R "$GH_REPO" -y; } ;; esac
    done
    echo "Published to $ch: $(grep -E '^(VERSION|RELEASE)=' "$dir/latest.txt" | tr '\n' ' ')"
}

case "${1:-}" in
    --promote)
        from="${2:-}"; to="${3:-}"; valid_channel "$from"; valid_channel "$to"
        tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
        gh release download "repo-$from" -R "$GH_REPO" -D "$tmp" || die "couldn't download the $from channel"
        publish "$tmp" "$to" ;;
    --show)
        valid_channel "${2:-}"
        assets "$2" | sort
        gh release download "repo-$2" -R "$GH_REPO" -p latest.txt -O - 2>/dev/null || echo "(no latest.txt)" ;;
    ""|-h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//' ;;
    *) [ -d "$1" ] || die "no folder $1"; publish "$1" "${2:-}" ;;
esac
