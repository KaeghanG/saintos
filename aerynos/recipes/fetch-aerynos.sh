#!/bin/bash
# Copy one aerynOS recipe folder, as it was at the commit in recipes/AERYNOS_COMMIT, to DEST.
#   fetch-aerynos.sh l/linux-stable DEST
# SaintOS recipes that only change a few lines of aerynOS's own (the kernel, the NVIDIA modules) start from
# this copy, so moving to a newer aerynOS recipe is a one-line change to AERYNOS_COMMIT.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SUB="${1:?usage: fetch-aerynos.sh RECIPE_PATH DEST}"
DEST="${2:?usage: fetch-aerynos.sh RECIPE_PATH DEST}"
COMMIT="$(tr -d '[:space:]' < "${HERE}/AERYNOS_COMMIT")"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo "fetch-aerynos: AERYNOS_COMMIT must hold a full commit id" >&2; exit 1; }
CACHE="${AERYNOS_RECIPES_CACHE:-/var/cache/saintos/aerynos-recipes}"

if [ ! -d "${CACHE}/.git" ]; then
    mkdir -p "${CACHE}"
    git -C "${CACHE}" init -q
    git -C "${CACHE}" remote add origin https://github.com/AerynOS/recipes.git
    git -C "${CACHE}" sparse-checkout init --cone
fi
git -C "${CACHE}" sparse-checkout add "${SUB}"
git -C "${CACHE}" fetch -q --depth 1 --filter=blob:none origin "${COMMIT}"
git -C "${CACHE}" -c advice.detachedHead=false checkout -q --force "${COMMIT}"
[ -f "${CACHE}/${SUB}/stone.yaml" ] || { echo "fetch-aerynos: no recipe at ${SUB} in ${COMMIT}" >&2; exit 1; }
mkdir -p "${DEST}"
cp -a "${CACHE}/${SUB}/." "${DEST}/"
# boulder writes fresh manifests; aerynOS's would only confuse a diff.
rm -f "${DEST}"/manifest.*
echo "Copied aerynOS ${SUB} at ${COMMIT:0:12}"
