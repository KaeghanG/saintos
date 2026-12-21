#!/bin/bash
# Build the Dust Devil OS live ISO with KIWI.
# Run on openSUSE Tumbleweed (a VM, bare metal, or a privileged Tumbleweed container).
# Usage: ./build.sh [target-dir]   (default /var/tmp/dustdevil-build)
set -euo pipefail

repo=$(cd "$(dirname "$0")" && pwd)
target=${1:-/var/tmp/dustdevil-build}

if ! command -v kiwi-ng >/dev/null; then
    echo "KIWI is missing. Install it with: sudo zypper in python3-kiwi kiwi-systemdeps" >&2
    exit 1
fi

# KIWI copies the overlay's permissions onto the real system folders (/etc, /usr, ...).
# Copies made with scp or on Windows can leave folders at 700, which locks every
# non-root user out of the system, so force folders to 755 and files to 644 (755 if executable).
chmod -R u=rwX,go=rX "$repo/kiwi/root"

sudo rm -rf "$target"
sudo kiwi-ng --color-output system build --description "$repo/kiwi" --target-dir "$target"
ls -lh "$target"/*.iso
