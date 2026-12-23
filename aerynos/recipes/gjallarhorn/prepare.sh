#!/bin/bash
# Writes the gjallarhorn recipe and its source for package/build-recipe.sh:   prepare.sh OUT_DIR
# The source, first match wins:
#   GJALLARHORN_SRC=/path/src.tar.gz   a source tarball (one top folder holding package.json)
#   GJALLARHORN_SRC=/path/checkout     a Gjallarhorn checkout, as it is (uncommitted changes included)
#   GJALLARHORN_COMMIT=<sha>           that commit from GitHub
#   (nothing set)                      the commit pinned in COMMIT, from GitHub
# GJALLARHORN_VERSION overrides the version (default: package.json's, plus ~git.<commit> when known);
# GJALLARHORN_RELEASE is moss's release number (default 1; raise it for each new build of the same version).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT="$1"
WORKDIR="$(dirname "$OUT")"
TARBALL="${WORKDIR}/gjallarhorn-src.tar.gz"
mkdir -p "$OUT"

rev=""
GJALLARHORN_COMMIT="${GJALLARHORN_COMMIT:-$(tr -dc 0-9a-f < "${HERE}/COMMIT" 2>/dev/null || true)}"
if [ -n "${GJALLARHORN_SRC:-}" ] && [ -d "${GJALLARHORN_SRC}" ]; then
    rev="$(git -C "${GJALLARHORN_SRC}" rev-parse --short HEAD 2>/dev/null || true)"
    (cd "${GJALLARHORN_SRC}" && git ls-files -co --exclude-standard -z | grep -zv -E '^(docs/|release/|dist/)' |
        tar --null -T - --transform 's|^|gjallarhorn/|' --sort=name --owner=0 --group=0 --numeric-owner \
            --mtime='2026-01-01 00:00Z' -cf - ) | gzip -n -9 > "$TARBALL"
elif [ -n "${GJALLARHORN_SRC:-}" ]; then
    cp "${GJALLARHORN_SRC}" "$TARBALL"
elif [ -n "${GJALLARHORN_COMMIT:-}" ]; then
    rev="${GJALLARHORN_COMMIT:0:7}"
    curl -fsSL "https://github.com/KaeghanG/gjallarhorn/archive/${GJALLARHORN_COMMIT}.tar.gz" -o "$TARBALL"
else
    echo "prepare.sh: set GJALLARHORN_SRC (tarball or checkout) or GJALLARHORN_COMMIT" >&2
    exit 1
fi

pkgjson="$(tar -tzf "$TARBALL" | grep -E '^[^/]+/package\.json$' | head -n 1)"
[ -n "$pkgjson" ] || { echo "prepare.sh: no package.json at the top of the source" >&2; exit 1; }
version="$(tar -xOzf "$TARBALL" "$pkgjson" | sed -n 's/^  "version": "\([^"]*\)".*/\1/p' | head -n 1)"
version="${GJALLARHORN_VERSION:-${version:-0}${rev:+~git.${rev}}}"
sha="$(sha256sum "$TARBALL" | cut -d' ' -f1)"
# The launcher script and desktop file ship as plain files: boulder reads every % in the recipe as a macro.
rm -rf "${OUT}/pkg"; cp -r "${HERE}/pkg" "${OUT}/pkg"
sed -e "s|@VERSION@|${version}|" -e "s|@RELEASE@|${GJALLARHORN_RELEASE:-1}|" -e "s|@SHA256@|${sha}|" \
    "${HERE}/stone.yaml.in" > "${OUT}/stone.yaml"
echo "gjallarhorn ${version}-${GJALLARHORN_RELEASE:-1} from $(basename "$TARBALL") (${sha:0:12})"
