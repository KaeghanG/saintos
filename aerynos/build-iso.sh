#!/usr/bin/env bash
#
# SPDX-FileCopyrightText: © 2020 aerynOS Developers
# SPDX-FileCopyrightText: © 2026 the project's contributors
# SPDX-License-Identifier: MPL-2.0
#
# Builds the project's live ISO on top of aerynOS. Derived from aerynOS img-tests desktop/img.sh
# (https://github.com/AerynOS/img-tests, MPL-2.0); this file stays under MPL-2.0.
#

set -euo pipefail

die () { echo -e "\nERROR: $*" >&2; exit 1; }

[[ "${UID}" -eq 0 ]] || die "This script must be run as root (sudo)."

# mksquashfs compression presets (same table as upstream)
declare -A COMPRESSION_ARGS
COMPRESSION_ARGS["lz4"]="lz4"               # fast, easy to spot size regressions
COMPRESSION_ARGS["lz4hc"]="lz4 -Xhc"        # ~10% smaller than lz4
COMPRESSION_ARGS["zstd3"]="zstd -Xcompression-level 3"    # best size/speed trade-off
COMPRESSION_ARGS["zstd19"]="zstd -Xcompression-level 19"  # release images
COMPRESSION_ARGS["xz"]="xz -Xbcj x86"       # only for comparison with zstd19

print_valid_compression_types() {
    echo "Valid compression types are:"
    for key in "${!COMPRESSION_ARGS[@]}"; do
        echo "- $key"
    done
}

usage() {
    echo -e "\nUsage: sudo ./build-iso.sh [-c compression] [-o output] [-t tmpdir] [-r channel] [-y]\n"
    print_valid_compression_types
    echo -e "\nDefault compression: zstd3. Default channel: unstable (or volatile)."
}

# Defaults (upstream defaults to lz4, /tmp and the volatile channel)
COMPRESSION="zstd3"
ASK="yes"
OUTPUT=""
TMPDIR="/var/tmp"
CHANNEL="unstable"

while getopts 'c:o:t:r:hy' opt; do
  case "$opt" in
    c) COMPRESSION="$OPTARG" ;;
    o) OUTPUT="$OPTARG" ;;
    t) TMPDIR="$OPTARG" ;;
    r) CHANNEL="$OPTARG" ;;
    y) ASK="no" ;;
    h) usage; exit 0 ;;
    *) usage; exit 1 ;;
  esac
done

if [[ -z "${COMPRESSION_ARGS[$COMPRESSION]:-}" ]]; then
    echo "Invalid compression type '${COMPRESSION}'."
    usage
    exit 1
fi
case "${CHANNEL}" in
    unstable|volatile) ;;
    *) die "Unknown channel '${CHANNEL}' (use unstable or volatile)." ;;
esac

COMPRESSOR="${COMPRESSION}"

# Work directory
WORK="$(dirname "$(realpath "$0")")"

# --- Source branding.conf and validate ---
BRANDING="${WORK}/branding.conf"
test -f "${BRANDING}" || die "Missing ${BRANDING}"
# shellcheck source=/dev/null
source "${BRANDING}"

: "${NAME:?branding.conf: NAME is not set}"
: "${ID:?branding.conf: ID is not set}"
: "${VERSION:?branding.conf: VERSION is not set}"
: "${ISO_LABEL:?branding.conf: ISO_LABEL is not set}"

# Default output name from branding
OUTPUT="${OUTPUT:-${ID}-${VERSION}-x86_64}"

echo ">>> Building ${NAME} v${VERSION} (${ID})"
echo ">>> Channel: ${CHANNEL}, Compression: ${COMPRESSOR}"

# --- Safety lock ---
# Only one build at a time: a second one would wipe the first one's work folder mid-build. A second build with
# its own work folder (-t), output name (OUTPUT=) and build root (BROOT=) can take its own lock with ISO_LOCK=.
mkdir -p /run/lock
exec 9>"${ISO_LOCK:-/run/lock/${ID}-iso.lock}"
flock -n 9 || die "Another build is already running (locked)."

# --- TMPFS ---
[[ "${TMPDIR}" == /* ]] || die "The tmp dir must be an absolute path (got '${TMPDIR}')."
TMPFS="${TMPDIR%/}/${ID}_iso"

# --- Cleanup: unmount first, then delete (SAFETY) ---
cleanup() {
    echo "Cleaning up..."
    # Lazily unmount anything under TMPFS, deepest first
    local target
    while read -r target; do
        [[ -n "${target}" ]] || continue
        echo "  umount -Rl '${target}'"
        umount -Rl "${target}" 2>/dev/null || true
    done < <(findmnt -rn -o TARGET | grep -F "${TMPFS}/" | sort -r)
    # Double-check: die if anything is still mounted under TMPFS
    if grep -qF "${TMPFS}/" <<< "$(findmnt -rn -o TARGET)"; then
        die "Something is still mounted under ${TMPFS}. Aborting to protect data."
    fi
    # Now safe to remove
    rm -rf "${TMPFS:?}"/* || echo "  Some removals failed (non-fatal)"
}

trap cleanup EXIT INT TERM

# --- Binary prerequisites ---
BINARIES=(
    fallocate
    mkfs.ext4
    mkfs.vfat
    truncate
    mksquashfs
    moss
    mount
    sync
    systemd-nspawn
    xorriso
    findmnt
    flock
    fsck.vfat
    gawk
)

RED='\033[0;31m'
RESET='\033[0m'

echo -e "\nChecking for necessary prerequisites..."
BINARY_NOT_FOUND=0
for b in "${BINARIES[@]}"; do
    command -v "${b}" >/dev/null 2>&1 || {
        echo -e "- ${RED}${b} not found${RESET} in \$PATH."
        BINARY_NOT_FOUND=1
    }
done
test "${BINARY_NOT_FOUND}" -eq 0 || die "Necessary prerequisites not met. Install missing tools and retry."
echo -e "\nAll necessary binaries found.\n"

# --- Helper: read package list (strip blanks and comments) ---
read_pkglist() {
    sed -E -e '/^\s*$/d' -e '/^[[:space:]]*#.*$/d' "$1"
}

# --- build() ---
build() {
    set -e

    # Start clean: a crashed earlier run may have left a half-built root behind.
    cleanup

    # Directories
    export BOOT="${TMPFS}/boot"
    # Downloaded .stone packages are kept between builds; STONE_CACHE moves them out of the source tree.
    export CACHE="${STONE_CACHE:-${WORK}/cached_stones}"
    export MOUNT="${TMPFS}/mount"
    export AFSDIR="${TMPFS}/aerynosfs"
    CHROOT=(systemd-nspawn --as-pid2 --private-users=identity --user=0 --quiet)

    mkdir -pv "${CACHE}"
    # The image is a sparse file that fills as packages go in, beside the squashfs and the ISO: about 25 GB at the
    # peak. With less, the disk fills mid-build and the image's ext4 turns read-only ("Read-only file system").
    local need_gb="${SAINTOS_ISO_FREE_GB:-28}" free_gb
    free_gb=$(( $(df -Pk "${TMPDIR}" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
    [ "${free_gb}" -ge "${need_gb}" ] \
        || die "only ${free_gb} GB free under ${TMPDIR}; the build needs about ${need_gb} GB (boulder's leftover build trees in /var/cache/saintos/broot/var/cache/boulder/{build,root} can go)"
    mkdir -pv "${BOOT}"
    mkdir -pv "${MOUNT}" "${AFSDIR}"
    # The image root gets a loop-mounted filesystem of its own. moss's boot sync (blsforme) looks for an EFI
    # partition on the disk holding the root it installs into. In a plain folder that is the build host's own
    # disk, and it put aerynOS's systemd-boot and kernel on the host's ESP, which then couldn't boot. With no
    # partition table behind the root it finds no ESP and skips; the live ISO makes its own boot files below.
    truncate -s "${ROOTFS_SIZE:-48G}" "${TMPFS}/aerynosfs.img"
    mkfs.ext4 -q -F -L saintos-build "${TMPFS}/aerynosfs.img"
    mount -o loop "${TMPFS}/aerynosfs.img" "${AFSDIR}"
    findmnt -n -o SOURCE "${AFSDIR}" | grep -q '^/dev/loop' \
        || die_and_cleanup "The image root isn't on its own loop filesystem; refusing to run moss on it."
    rmdir "${AFSDIR}/lost+found"
    chown -Rc root:root "${MOUNT}" "${AFSDIR}"
    chmod -Rc u=rwX,g=rX,o=rX "${MOUNT}" "${AFSDIR}"

    export RUST_BACKTRACE=1
    MOSS=(moss -D "${AFSDIR}" --cache-dir "${CACHE}")

    # Add moss repo for the chosen channel
    echo ">>> Add ${CHANNEL} repository to ${AFSDIR}/ ..."
    time "${MOSS[@]}" repo add "${CHANNEL}" https://cdn.aerynos.dev \
        --root-index "channel=main,version=stream/${CHANNEL}" \
        --comment "aerynOS ${CHANNEL}" || die_and_cleanup "Adding moss repo failed!"

    # SaintOS's own files (rootfs/usr) as a moss package in a local repository, so moss keeps them through
    # updates. The image carries the repository at /var/lib/saintos/repo. During the build moss reads it from
    # the host path; afterwards the repo entry is pointed at the path inside the installed system.
    echo ">>> Build the saintos-desktop package ..."
    STONE_CACHE="${CACHE}" "${WORK}/package/build-package.sh" || die_and_cleanup "Building saintos-desktop failed!"
    install -d -m 0755 "${AFSDIR}/var/lib/saintos/repo"
    cp "${WORK}/out/repo/"*.stone "${WORK}/out/repo/stone.index" "${AFSDIR}/var/lib/saintos/repo/"
    "${MOSS[@]}" repo add saintos "file://${AFSDIR}/var/lib/saintos/repo/stone.index" --priority 10 \
        --comment "SaintOS (local)" || die_and_cleanup "Adding the SaintOS repo failed!"

    # Package list (only pkglist, no base overlays), plus SaintOS's own package
    readarray -t PACKAGES < <(read_pkglist "${WORK}/pkglist")
    PACKAGES+=(saintos-desktop)
    # SaintOS's own builds that belong in the image (pkglist-saintos), when they have been built.
    local own extra="${SAINTOS_EXTRA_STONES:-/var/cache/saintos/extra-stones}"
    while read -r own; do
        if [ -s "${extra}/${own}.list" ]; then
            PACKAGES+=("${own}")
        else
            echo "WARNING: ${own} isn't built (sudo ./package/build-recipe.sh ${own}); the image goes without it."
        fi
    done < <(read_pkglist "${WORK}/pkglist-saintos")
    # The boot splash goes into every initrd (the dracut trigger's and the live one), so pick it before
    # anything is installed; the /etc overlay only comes at the end.
    mkdir -p "${AFSDIR}/etc/plymouth"
    cp "${WORK}/rootfs/etc/plymouth/plymouthd.conf" "${AFSDIR}/etc/plymouth/plymouthd.conf"

    echo ">>> Installing ${#PACKAGES[@]} packages to ${AFSDIR}/ ..."
    du -csx -BM "${TMPFS}" "${AFSDIR}"
    time "${MOSS[@]}" pkg add -y "${PACKAGES[@]}" || die_and_cleanup "Installing packages failed!"
    # Point the SaintOS repo at its path inside the image (it was the host path for the build).
    sed -i "s|file://${AFSDIR}/var/lib/saintos/repo/|file:///var/lib/saintos/repo/|" \
        "${AFSDIR}"/etc/moss/repo.d/saintos.kdl || die_and_cleanup "Fixing the SaintOS repo path failed!"
    grep -q 'file:///var/lib/saintos/repo/stone.index' "${AFSDIR}"/etc/moss/repo.d/saintos.kdl \
        || die_and_cleanup "SaintOS repo entry has an unexpected format: $(cat "${AFSDIR}"/etc/moss/repo.d/saintos.kdl)"
    du -csx -BM "${TMPFS}" "${AFSDIR}"

    # Basic systemd environment
    echo ">>> Set up basic environment in ${AFSDIR}/ ..."
    time "${CHROOT[@]}" -D "${AFSDIR}" systemd-firstboot \
        --force --delete-root-password \
        --locale=en_US.UTF-8 --timezone=UTC --root-shell=/usr/bin/bash

    echo ">>> Force enable systemd presets ..."
    time "${CHROOT[@]}" -D "${AFSDIR}" systemctl preset-all --force --system
    time "${CHROOT[@]}" -D "${AFSDIR}" systemctl preset-all --force --global

    # Flatpak appstream refresh (keep but allow failure). flatpak needs a real /var/tmp
    # (O_TMPFILE), which systemd-tmpfiles would normally create at boot.
    echo ">>> Refresh flatpak appstream ..."
    install -d -m 1777 "${AFSDIR}/var/tmp"
    time "${CHROOT[@]}" -D "${AFSDIR}" flatpak update --system --appstream --no-deps --no-related -v || \
        echo "flatpak refresh failed, continuing"

    # --- Extract boot assets ---
    # The live image boots exactly one kernel. A second one usually means a package pulled in
    # another kernel flavour (e.g. NVIDIA modules built for linux-stable), so stop and say so.
    echo ">>> Extract boot assets..."
    mapfile -t kernels < <(ls "${AFSDIR}/usr/lib/modules")
    [[ "${#kernels[@]}" -eq 1 ]] || die_and_cleanup "Expected exactly one kernel in the image, found: ${kernels[*]:-none}"
    kernelVersion="${kernels[0]}"
    cp -av "${AFSDIR}/usr/lib/systemd/boot/efi/systemd-bootx64.efi" "${BOOT}/bootx64.efi"
    cp -av "${AFSDIR}/usr/lib/modules/${kernelVersion}/vmlinux" "${BOOT}/kernel"

    # --- Generate initrd (dracut) ---
    readarray -t initrd < "${WORK}/initrdlist"
    if test -f "${WORK}/initrdlist" && [[ -s "${WORK}/initrdlist" ]]; then
        echo ">>> Install dracut packages ..."
        du -csx -BM "${TMPFS}" "${AFSDIR}"
        time "${MOSS[@]}" pkg add "${initrd[@]}" -y || die_and_cleanup "Failed to install initrd packages!"

        echo ">>> Regenerate dracut initrd..."
        vfio_modules="vfio_pci vfio_iommu_type1"
        omit_modules="amdgpu hyperv_drm i915 nouveau qxl radeon vboxvideo virtio-gpu vmwgfx xe"

        time "${CHROOT[@]}" -D "${AFSDIR}/" \
            dracut \
                --add "bash rescue systemd plymouth virtiofs lvm dm dmsquash-live moss zz-init-extension" \
                --add-drivers "${vfio_modules}" \
                --omit-drivers "${omit_modules}" \
                --force \
                --fwdir /usr/lib/firmware \
                --hardlink \
                --kver "${kernelVersion}" \
                --no-early-microcode \
                --no-firmware \
                --no-hostonly \
                --nolvmconf \
                --nomdadmconf \
                --strip \
                --reproducible \
                --tmpdir /tmp \
                --verbose \
                --zstd \
                /initrd

        mv -v "${AFSDIR}/initrd" "${BOOT}/initrd"
    else
        echo ">>> No initrdlist; skipping dracut."
    fi

    # --- Generate live-os.conf (boot entry) ---
    cat > "${TMPFS}/live-os.conf" <<EOF
title ${NAME} ${VERSION} (live)
linux /kernel
initrd /initrd
options root=live:LABEL=${ISO_LABEL} rd.live.image ro rd.live.overlay.overlayfs=1 overlay.redirect_dir=on overlay.redirect_always_follow=on radeon.si_support=0 radeon.cik_support=0 amdgpu.si_support=1 amdgpu.cik_support=1 rd.lvm=0 rd.luks=0 rd.md=0 rd.dm=0 rd.multipath=0 plymouth.use-simpledrm quiet splash
EOF
    # A second entry starts the live session in couch mode: Gjallarhorn full screen, for a controller
    # (saintos.session=couch, read by /usr/libexec/saintos/niri-session).
    sed -e 's/^title \(.*\) (live)$/title \1 (live, couch mode)/' -e 's/^options .*/& saintos.session=couch/' \
        "${TMPFS}/live-os.conf" > "${TMPFS}/live-os-couch.conf"

    # --- State rollback / prune ---
    echo ">>> Roll back and prune moss state ..."
    # Only when the initrd step added packages (dracut itself is in the image already).
    active_state="$("${MOSS[@]}" state get-active 2>/dev/null | tr -dc '0-9')"
    if [[ -n "${active_state}" && "${active_state}" != 1 ]]; then
        time "${MOSS[@]}" state activate 1 -y || die_and_cleanup "Failed to activate initial state!"
        time "${MOSS[@]}" state remove "${active_state}" -y || die_and_cleanup "Failed to prune moss state!"
    fi
    # Installed systems boot the kernel package's own initrd (/usr/lib/kernel/<version>/*.initrd, via blsforme).
    ls "${AFSDIR}"/usr/lib/kernel/*/*.initrd >/dev/null 2>&1 || echo ">>> WARNING: no initrd in /usr/lib/kernel/<version>: installed systems won't boot"

    # Remove downloaded stones
    rm -rf "${AFSDIR}"/.moss/cache/downloads/*

    # Copy the rootfs overlay, except usr/ (that is the saintos-desktop package now). This runs after the
    # moss state rollback, which rewrites /usr. --remove-destination stops cp from writing through a moss
    # hardlink into the content store.
    echo ">>> Apply rootfs overlay ..."
    for top in "${WORK}"/rootfs/* "${WORK}"/rootfs/.[!.]*; do
        [ -e "${top}" ] || continue
        [ "$(basename "${top}")" = usr ] && continue
        cp -dR --remove-destination --preserve=mode,timestamps "${top}" "${AFSDIR}/"
    done

    # Make only the paths that came from the overlay root-owned (never chown -R a system tree:
    # chown clears setuid bits, which would break sudo and passwd). home/ keeps its owner.
    # Directories from the overlay get 0755 because Windows checkouts can lose their modes.
    while IFS= read -r -d '' rel; do
        rel="${rel#./}"
        [[ "${rel}" == home || "${rel}" == home/* ]] && continue
        dest="${AFSDIR}/${rel}"
        chown -h root:root "${dest}"
        if [[ -d "${dest}" && ! -L "${dest}" ]]; then
            chmod 0755 "${dest}"
        fi
    done < <(cd "${WORK}/rootfs" && find . -mindepth 1 -path ./usr -prune -o -print0)

    # Run post-install script inside the image root. It is bind-mounted read-only rather than copied:
    # systemd-nspawn gives the container a fresh /tmp, and nothing has to be cleaned out of the image.
    if test -f "${WORK}/post-install.sh"; then
        echo ">>> Running post-install.sh ..."
        time "${CHROOT[@]}" --setenv="NAME=${NAME}" --setenv="ID=${ID}" --setenv="VERSION=${VERSION}" \
            --bind-ro="${WORK}/post-install.sh:/run/post-install.sh" \
            -D "${AFSDIR}" /usr/bin/bash /run/post-install.sh || die_and_cleanup "post-install.sh failed!"
    fi


    # --- NVR file ---
    mkdir -p "${WORK}/out"
    time "${MOSS[@]}" pkg list --installed | gawk '{print $1 " " $2}' | sort -h > "${WORK}/out/${OUTPUT}.iso.nvr"

    echo ">>> Build squashfs image..."
    mkdir -pv "${TMPFS}/root/LiveOS/"
    du -csx -BM "${TMPFS}" "${AFSDIR}"
    # The table entry is a compressor name plus its options ("zstd -Xcompression-level 3"): split it.
    read -ra comp_args <<< "${COMPRESSION_ARGS[$COMPRESSOR]}"
    time mksquashfs "${AFSDIR}"/* "${AFSDIR}/.moss" "${TMPFS}/root/LiveOS/squashfs.img" \
        -root-becomes LiveOS -keep-as-directory -b 1M -progress \
        -comp "${comp_args[@]}"

    # --- EFI image ---
    echo ">>> Create and mount the EFI image..."
    EFI_SIZE=$(du -c "${BOOT}/bootx64.efi" "${BOOT}/kernel" "${BOOT}/initrd" "${TMPFS}/live-os.conf" "${TMPFS}/live-os-couch.conf" | grep total | awk '{print $1}')
    EFI_SIZE=$((EFI_SIZE + 1024))
    fallocate -l "${EFI_SIZE}"K "${TMPFS}/efi.img"
    mkfs.vfat -F 16 "${TMPFS}/efi.img" -n EFIBOOTISO
    mount -vo loop "${TMPFS}/efi.img" "${MOUNT}"

    echo ">>> Set up EFI image..."
    mkdir -pv "${MOUNT}/EFI/Boot/"
    cp -v "${BOOT}/bootx64.efi" "${MOUNT}/EFI/Boot/bootx64.efi"
    sync
    mkdir -pv "${MOUNT}/loader/entries/"
    cp -v "${TMPFS}/live-os.conf" "${MOUNT}/loader/entries/live-os.conf"
    cp -v "${TMPFS}/live-os-couch.conf" "${MOUNT}/loader/entries/live-os-couch.conf"
    printf 'timeout 3\ndefault live-os.conf\n' > "${MOUNT}/loader/loader.conf"
    cp -v "${BOOT}/kernel" "${MOUNT}/"
    cp -v "${BOOT}/initrd" "${MOUNT}/"
    sync
    umount -Rlv "${MOUNT}"

    echo ">>> Run fsck on EFI image..."
    fsck.vfat -av "${TMPFS}/efi.img"

    # --- ISO assembly (UEFI only, appended partition) ---
    echo ">>> Put EFI image in place..."
    mkdir -pv "${TMPFS}/root/EFI/Boot"
    cp -v "${TMPFS}/efi.img" "${TMPFS}/root/EFI/Boot/efiboot.img"

    echo ">>> Create the ISO file (UEFI)..."
    xorriso -as mkisofs \
        -iso-level 3 \
        -full-iso9660-filenames \
        -joliet -joliet-long \
        -rational-rock \
        -volid "${ISO_LABEL}" \
        -appid "${NAME} live" \
        -publisher "${NAME}" \
        -partition_offset 16 \
        -append_partition 2 C12A7328-F81F-11D2-BA4B-00A0C93EC93B "${TMPFS}/efi.img" \
        -appended_part_as_gpt \
        -eltorito-alt-boot \
        -e --interval:appended_partition_2:all:: \
        -no-emul-boot \
        -output "${WORK}/out/${OUTPUT}.iso" \
        "${TMPFS}/root"

    # --- Output info ---
    echo ""
    ls -lh "${WORK}/out/${OUTPUT}.iso"
    sha256sum "${WORK}/out/${OUTPUT}.iso" | tee "${WORK}/out/${OUTPUT}.iso.sha256"
    echo ""
    echo "Build complete: ${WORK}/out/${OUTPUT}.iso"
}

# --- ask_to_continue() ---
die_and_cleanup() { cleanup; die "$*"; }

ask_to_continue() {
    echo -e "\nBuilding ${NAME} v${VERSION} live ISO:"
    echo -e "  compression : ${COMPRESSOR}"
    echo -e "  output      : ${OUTPUT}.iso"
    echo -e "  tmp dir     : ${TMPDIR}"
    echo -e "  channel     : ${CHANNEL}"

    if [[ "${ASK}" == "yes" ]]; then
        echo -e "\nContinue? (Use -y to skip this prompt)"
        select yn in "Yes" "No"; do
            case $yn in
                Yes) build; exit 0 ;;
                No) die_and_cleanup "User aborted." ;;
            esac
        done
    else
        echo -e "\nContinuing without prompt (-y)..."
        build; exit 0
    fi
}

ask_to_continue
