#!/bin/bash
# Make a SaintOS update: build saintos-desktop with a new release number, gather SaintOS's other package builds
# (kernel, NVIDIA modules, niri, Gjallarhorn... from /var/cache/saintos/extra-stones) and describe it.
#   sudo tools/release-repo.sh [NOTES_FILE]          (from the aerynos/ folder, on the build machine)
# Result: out/repo/ = stone.index, the .stone packages, latest.txt (what saintctl update reads) and SHA256SUMS.
# Then, on a machine with the GitHub CLI: tools/publish-repo.sh out/repo testing  (see docs/UPDATES.md)
set -euo pipefail

WORK="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
. "${WORK}/branding.conf"
die() { echo "release-repo: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
NOTES="${1:-}"
[ -z "$NOTES" ] || [ -r "$NOTES" ] || die "can't read the notes file $NOTES"

REL="$(date -u +%y%m%d%H%M)"
PKG_RELEASE="$REL" "${WORK}/package/build-package.sh"

REPO="${WORK}/out/repo"
[ -f "${REPO}/stone.index" ] || die "no stone.index in ${REPO}"
{
    echo "# SaintOS packages, read by saintctl update (update-channel)"
    echo "VERSION=${VERSION}"
    echo "RELEASE=${REL}"
    echo "DATE=$(date -u +%Y-%m-%dT%H:%MZ)"
    # One NOTE= line per line of the notes file (20 at most): what changed, in words.
    [ -n "$NOTES" ] && grep -v '^[[:space:]]*$' "$NOTES" | head -n 20 | sed 's/^/NOTE=/'
} > "${REPO}/latest.txt"
(cd "${REPO}" && sha256sum -- *.stone stone.index latest.txt > SHA256SUMS)
echo ">>> SaintOS ${VERSION} build ${REL} is ready in ${REPO}:"
ls -l "${REPO}"
