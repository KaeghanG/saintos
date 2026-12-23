#!/bin/bash
# Build the saintos-desktop moss package from rootfs/usr and put it in a local moss repository.
#   sudo ./package/build-package.sh            (run from the aerynos/ folder; build-iso.sh calls it)
# Output: out/repo/ with the .stone and stone.index. The ISO carries that folder at /var/lib/saintos/repo.
#
# boulder (aerynOS's package builder) runs inside a small aerynOS root made with moss, so this works on any
# Linux host that has moss and systemd-nspawn.
set -euo pipefail

WORK="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=/dev/null
. "${WORK}/branding.conf"
# The release number only ever grows (moss and saintctl update compare it): the build time, YYMMDDHHMM.
RELEASE="${PKG_RELEASE:-$(date -u +%y%m%d%H%M)}"
BROOT="${BROOT:-/var/cache/saintos/broot}"
CACHE="${STONE_CACHE:-/var/cache/saintos/stone-cache}"
STAGE="${WORK}/out/package"
REPO="${WORK}/out/repo"
CHANNEL="${CHANNEL:-unstable}"

die() { echo "build-package: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
command -v moss >/dev/null || die "moss not found"
command -v systemd-nspawn >/dev/null || die "systemd-nspawn not found"

MOSS=(moss -D "${BROOT}" --cache-dir "${CACHE}")
mkdir -p "${CACHE}"   # moss refuses a cache dir that doesn't exist, refreshes included

# 1. The build root: aerynOS with boulder. Made once, refreshed on later runs.
if [ ! -x "${BROOT}/usr/bin/boulder" ]; then
    echo ">>> Creating the boulder build root in ${BROOT} ..."
    mkdir -p "${BROOT}"
    "${MOSS[@]}" repo add "${CHANNEL}" https://cdn.aerynos.dev \
        --root-index "channel=main,version=stream/${CHANNEL}" --comment "aerynOS ${CHANNEL}" 2>/dev/null || true
    "${MOSS[@]}" pkg add -y boulder bash coreutils findutils sed grep tar gzip ca-certificates systemd
else
    echo ">>> Refreshing the boulder build root ..."
    "${MOSS[@]}" -y sync -u || echo "Refresh failed, using the build root as it is."
fi

# 2. The source: a reproducible tarball of rootfs/usr.
rm -rf "${STAGE}"
mkdir -p "${STAGE}/out" "${REPO}"
SRC="saintos-desktop-${VERSION}.tar.gz"
# The boot splash as an extra initrd that moss adds to every kernel's boot entry (see make-splash-initrd.py).
# Keep "splash" (and other Plymouth words) out of its name: the name lands on the kernel command line, and
# Plymouth only looks at the first place a word appears there.
GEN="${STAGE}/generated"
python3 "${WORK}/package/make-splash-initrd.py" "${WORK}/rootfs" "${GEN}/usr/lib/kernel/initrd.d/60-saintos-theme.initrd"
# Which SaintOS build this is (saintctl update compares RELEASE with the channel's latest.txt).
mkdir -p "${GEN}/usr/share/saintos"
printf 'VERSION=%s\nRELEASE=%s\nBUILT=%s\n' "${VERSION}" "${RELEASE}" "$(date -u +%Y-%m-%dT%H:%MZ)" > "${GEN}/usr/share/saintos/build-info"
tar -C "${WORK}/rootfs" --sort=name --mtime='2026-01-01 00:00Z' --owner=0 --group=0 --numeric-owner \
    --exclude='__pycache__' --transform "s|^usr|saintos-desktop-${VERSION}/usr|" -cf "${STAGE}/src.tar" usr
tar -C "${GEN}" --sort=name --mtime='2026-01-01 00:00Z' --owner=0 --group=0 --numeric-owner \
    --transform "s|^usr|saintos-desktop-${VERSION}/usr|" -rf "${STAGE}/src.tar" usr
gzip -n -9 < "${STAGE}/src.tar" > "${STAGE}/${SRC}" && rm -f "${STAGE}/src.tar"
SHA="$(sha256sum "${STAGE}/${SRC}" | cut -d' ' -f1)"
sed -e "s|@VERSION@|${VERSION}|" -e "s|@RELEASE@|${RELEASE}|" \
    -e "s|@SOURCE@|file:///work/${SRC}|" -e "s|@SHA256@|${SHA}|" \
    "${WORK}/package/stone.yaml.in" > "${STAGE}/stone.yaml"

# 3. Build it.
echo ">>> Building saintos-desktop ${VERSION}-${RELEASE} with boulder ..."
cp -L /etc/resolv.conf "${BROOT}/etc/resolv.conf" 2>/dev/null || true
systemd-nspawn --quiet --as-pid2 -D "${BROOT}" --bind="${STAGE}:/work" \
    --capability=all \
    boulder build -o /work/out /work/stone.yaml

# 4. Index it as a moss repository.
shopt -s nullglob
stones=("${STAGE}"/out/saintos-desktop-*.stone)
[ ${#stones[@]} -gt 0 ] || die "boulder made no package (see the output above)"
rm -f "${REPO}"/*.stone "${REPO}"/stone.index
cp "${stones[@]}" "${REPO}/"
# SaintOS's own builds of aerynOS packages (package/build-recipe.sh), such as niri with explicit sync.
EXTRA="${SAINTOS_EXTRA_STONES:-/var/cache/saintos/extra-stones}"
extra=("${EXTRA}"/*.stone)
if [ ${#extra[@]} -gt 0 ]; then
    echo ">>> Adding ${#extra[@]} SaintOS package build(s) from ${EXTRA}: $(cd "${EXTRA}" && echo *.stone)"
    # The update channel is a GitHub release, and GitHub renames uploaded files with other characters (a ~ in a
    # version, as in gjallarhorn-0.1.0~git...), so the index would name a file that isn't there. The file name is
    # only where the index points: moss reads the package's name and version from inside it.
    for f in "${extra[@]}"; do
        cp "$f" "${REPO}/$(basename "$f" | tr -c 'A-Za-z0-9._\n-' '.')"
    done
fi
moss index -i "${REPO}"
ls -l "${REPO}"
echo ">>> Package ready in ${REPO}"
