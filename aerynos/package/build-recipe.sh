#!/bin/bash
# Build SaintOS's own version of an aerynOS package with boulder, and keep the packages in the extra-packages
# folder. build-package.sh adds everything there to the image's local moss repository, which outranks
# aerynOS's own (priority 10), so the image and its updates use these versions.
#   sudo ./package/build-recipe.sh niri                                    (explicit sync)
#   sudo ./package/build-recipe.sh linux-saintos                           (speed kernel, hours)
#   sudo ./package/build-recipe.sh nvidia-open-gpu-kernel-modules-saintos  (after linux-saintos)
# Run from the aerynos/ folder, after package/build-package.sh has made the build root once.
# A recipe is recipes/NAME/stone.yaml, or recipes/NAME/prepare.sh, which writes one from aerynOS's recipe.
# These builds take long, so build-iso.sh doesn't redo them: it uses the packages already in the folder.
set -euo pipefail

WORK="$(cd "$(dirname "$0")/.." && pwd)"
NAME="${1:?usage: build-recipe.sh NAME (a folder in recipes/)}"
[[ "$NAME" =~ ^[a-z0-9][a-z0-9.+-]*$ ]] || { echo "build-recipe: bad recipe name $NAME" >&2; exit 2; }
RECIPE="${WORK}/recipes/${NAME}"
BROOT="${BROOT:-/var/cache/saintos/broot}"
EXTRA="${SAINTOS_EXTRA_STONES:-/var/cache/saintos/extra-stones}"
CHANNEL="${CHANNEL:-unstable}"
STAGE="${WORK}/out/recipe-${NAME}"

die() { echo "build-recipe: $*" >&2; exit 1; }
[ "$(id -u)" = 0 ] || die "run as root (sudo)"
[ -d "${RECIPE}" ] || die "no recipe folder ${RECIPE}"
[ -x "${BROOT}/usr/bin/boulder" ] || die "no boulder build root at ${BROOT}: run package/build-package.sh once first"

rm -rf "${STAGE}"
mkdir -p "${STAGE}/out" "${EXTRA}/dbginfo"
if [ -f "${RECIPE}/prepare.sh" ]; then
    bash "${RECIPE}/prepare.sh" "${STAGE}/recipe"
else
    cp -a "${RECIPE}" "${STAGE}/recipe"
fi
[ -f "${STAGE}/recipe/stone.yaml" ] || die "no stone.yaml for ${NAME}"

# Build against the channel the image uses (boulder's own default is aerynOS's volatile stream), plus the
# packages built here before, so the NVIDIA modules can build against linux-saintos.
moss index -i "${EXTRA}" >/dev/null
mkdir -p "${BROOT}/etc/boulder/profile.d"
cat > "${BROOT}/etc/boulder/profile.d/saintos.kdl" <<KDL
saintos {
  repositories {
    ${CHANNEL} {
      description "aerynOS ${CHANNEL} stream (CDN)"
      base-uri "https://cdn.aerynos.dev/"
      channel "main"
      version "stream/${CHANNEL}"
      arch "x86_64"
      priority 0
    }
    saintos {
      description "SaintOS package builds"
      uri "file:///extra/stone.index"
      priority 100
    }
  }
}
KDL
cp -L /etc/resolv.conf "${BROOT}/etc/resolv.conf" 2>/dev/null || true
# boulder's moss keeps its own copy of each repository's index and never notices that /extra's changed (a package
# built since, such as linux-saintos for the NVIDIA modules: "no package found"). Drop its copy of the local
# repository so it reads it again; the CDN's copy (it has an index-uri) stays.
for d in "${BROOT}"/var/cache/boulder/moss/.moss/repo/*/; do
    [ -d "$d" ] || continue
    if [ -f "${d}index-uri" ] && ! grep -q 'file:///extra/' "${d}index-uri"; then continue; fi
    rm -rf "${d:?}"
done

echo ">>> Building ${NAME} with boulder (log: ${STAGE}/build.log) ..."
set +e
systemd-nspawn --quiet --as-pid2 -D "${BROOT}" --bind="${STAGE}:/work" --bind-ro="${EXTRA}:/extra" \
    --capability=all \
    boulder build -p saintos -o /work/out /work/recipe/stone.yaml 2>&1 | tee "${STAGE}/build.log"
rc=${PIPESTATUS[0]}
set -e
[ "$rc" = 0 ] || die "boulder failed (see ${STAGE}/build.log)"

shopt -s nullglob
stones=("${STAGE}"/out/*.stone)
[ ${#stones[@]} -gt 0 ] || die "boulder made no package"
# Replace this recipe's packages from an earlier build (listed in NAME.list), keep the others. Debug info
# goes to dbginfo/, out of the image's repository.
if [ -f "${EXTRA}/${NAME}.list" ]; then
    while read -r old; do rm -f "${EXTRA}/${old}"; done < "${EXTRA}/${NAME}.list"
fi
: > "${EXTRA}/${NAME}.list"
for s in "${stones[@]}"; do
    b="$(basename "$s")"
    case "$b" in
        *-dbginfo-*) cp "$s" "${EXTRA}/dbginfo/"; echo "dbginfo/${b}" >> "${EXTRA}/${NAME}.list" ;;
        *) cp "$s" "${EXTRA}/"; echo "${b}" >> "${EXTRA}/${NAME}.list" ;;
    esac
done
moss index -i "${EXTRA}" >/dev/null
# boulder leaves this build's tree and build root behind (the kernel's are over 40 GB); the packages are saved above.
rm -rf "${BROOT:?}/var/cache/boulder/build/${NAME:?}-"* "${BROOT:?}/var/cache/boulder/root/${NAME:?}-"*
ls -l "${EXTRA}"
echo ">>> ${NAME} ready; the next build-iso.sh (or build-package.sh) puts it in the image's repository."
