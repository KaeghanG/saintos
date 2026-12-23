#!/usr/bin/bash
# Runs inside the image root (as root, through systemd-nspawn) after packages and the rootfs/
# overlay are in place. build-iso.sh passes NAME, ID and VERSION from branding.conf.
set -euxo pipefail
: "${NAME:?}" "${ID:?}" "${VERSION:?}"

#--- Branding: /etc/os-release overrides aerynOS's /usr/lib/os-release, keeping its ID so tools
# still recognise the base (ID_LIKE points back at it too).
base_id=$(. /usr/lib/os-release; echo "${ID:-aerynos}")
base_version=$(. /usr/lib/os-release; echo "${VERSION_ID:-}")
{
    grep -vE '^(PRETTY_NAME|VARIANT|VARIANT_ID|ID_LIKE|IMAGE_ID|IMAGE_VERSION)=' /usr/lib/os-release
    echo "PRETTY_NAME=\"${NAME} ${VERSION} (aerynOS ${base_version})\""
    echo "VARIANT=\"${NAME}\""
    echo "VARIANT_ID=${ID}"
    echo "ID_LIKE=${base_id}"
    echo "IMAGE_ID=${ID}"
    echo "IMAGE_VERSION=${VERSION}"
} > /etc/os-release.new
mv /etc/os-release.new /etc/os-release

#--- SaintOS's tools come from the saintos-desktop package (modes are set there, and `saint` is its symlink).
[ -x /usr/bin/saintctl ] || { echo "saintos-desktop is missing" >&2; exit 1; }

#--- Default theme for new users: render Stained Glass into /etc/skel, so Niri's include files exist at first login.
/usr/libexec/saintos/cmd/theme set stained-glass --home /etc/skel --no-reload

#--- Hostname (aerynOS falls back to "aerynos" without one; the installer writes the user's choice).
[ -s /etc/hostname ] || echo saintos > /etc/hostname

#--- This image is the live session: `saintctl lock` checks this (the live user has no password to unlock with).
# The installer must not copy it to the installed system.
mkdir -p /etc/saintos
touch /etc/saintos/live-session

#--- Starship prompt for new users (before useradd, which copies /etc/skel).
grep -q 'starship init bash' /etc/skel/.bashrc 2>/dev/null ||
    echo 'command -v starship >/dev/null && eval "$(starship init bash)"' >> /etc/skel/.bashrc
# "neofetch" is the name people type; fastfetch is what SaintOS ships (with the rose window). A real neofetch wins.
grep -q 'alias neofetch' /etc/skel/.bashrc 2>/dev/null ||
    echo 'command -v neofetch >/dev/null || alias neofetch=fastfetch' >> /etc/skel/.bashrc

#--- Live user: no password, admin, autologin into Niri through greetd.
groups="audio,adm,wheel,render,input,users,video"
getent group gamemode >/dev/null && groups="${groups},gamemode"
id live >/dev/null 2>&1 || useradd -c "Live User" -d /home/live -G "${groups}" -m -U -s /usr/bin/bash live
passwd -d live
install -d /home/live/.local/share/applications
cat > /home/live/.local/share/applications/saint-install.desktop <<'DESKTOP'
[Desktop Entry]
Type=Application
Name=Install SaintOS
Comment=Put SaintOS on this computer's disk
Icon=system-software-install
Exec=alacritty --class saintos-installer -o window.dimensions.columns=100 -o window.dimensions.lines=32 -e sudo saint-install
Categories=System;
DESKTOP
chown -R live:live /home/live
chmod 0440 /etc/sudoers.d/live

#--- greetd runs its greeter as this system user.
getent passwd greeter >/dev/null ||
    useradd -r -M -d /var/lib/greeter -s "$(command -v nologin || echo /usr/bin/false)" -c "greetd greeter" -G video,input greeter

#--- Services. Missing units are reported, not fatal, so one renamed package doesn't break the build.
enable_unit() {
    if systemctl enable "$1" 2>/dev/null; then echo "enabled $1"; else echo "WARNING: could not enable $1"; fi
}
for unit in greetd.service NetworkManager.service bluetooth.service power-profiles-daemon.service lactd.service \
            switcheroo-control.service systemd-oomd.service saintos-update-check.timer fwupd-refresh.timer; do
    enable_unit "$unit"
done
# Another display manager, or aerynOS's kmscon console on tty1, would fight greetd for the screen.
for dm in gdm.service sddm.service lightdm.service kmsconvt@tty1.service getty@tty1.service; do
    systemctl disable "$dm" 2>/dev/null || true
done
# Nothing in the live session needs the network before login; this only slows boot.
systemctl disable NetworkManager-wait-online.service 2>/dev/null || true
systemctl set-default graphical.target
# nvidia-persistenced keeps the dGPU awake, which defeats laptop power-down (NVIDIA advises against it here).
systemctl disable nvidia-persistenced.service 2>/dev/null || true
# Polkit password prompts inside the Niri session (user unit, started with graphical-session.target).
systemctl --global enable hyprpolkitagent.service 2>/dev/null || echo "WARNING: could not enable hyprpolkitagent"
# Performance guard: after an update and a reboot, checks the new state's speed (saintctl guard).
systemctl --global enable saintos-guard.timer 2>/dev/null || echo "WARNING: could not enable saintos-guard.timer"
systemctl --global enable saintos-shaders.service 2>/dev/null || echo "WARNING: could not enable saintos-shaders.service"
systemctl --global enable saintos-light.timer 2>/dev/null || echo "WARNING: could not enable saintos-light.timer"
systemctl --global enable saintos-config.path 2>/dev/null || echo "WARNING: could not enable saintos-config.path"
systemctl enable saintos-firewall.service 2>/dev/null || echo "WARNING: could not enable saintos-firewall.service"

#--- Flathub for apps that aren't in the aerynOS repo.
flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true

#--- moss's presets trigger sets a service to its preset the first time it meets one, at the next moss transaction.
# This image has no note of having met any, so the first update after installing would put every service back to
# the presets: no greetd (a text login instead of the desktop), no SaintOS timers. Note every unit here as met;
# services that arrive later still get a preset (SaintOS's own in /usr/lib/systemd/*-preset/40-saintos.preset).
seen=/var/lib/moss/triggers/presets
mkdir -p "$seen"
for kind in system user; do
    for f in /usr/lib/systemd/"$kind"/*.automount /usr/lib/systemd/"$kind"/*.mount /usr/lib/systemd/"$kind"/*.service \
             /usr/lib/systemd/"$kind"/*.slice /usr/lib/systemd/"$kind"/*.socket /usr/lib/systemd/"$kind"/*.target \
             /usr/lib/systemd/"$kind"/*.timer; do
        [ -e "$f" ] || [ -L "$f" ] || continue
        : > "$seen/$kind-${f##*/}"
    done
done
echo "noted $(ls "$seen" | wc -l) units as met by moss's presets trigger"

echo "post-install done"
