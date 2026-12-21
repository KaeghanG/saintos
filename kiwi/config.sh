#!/bin/bash
# Runs inside the image root after packages and the root/ overlay are in place.
set -euxo pipefail

test -f /.kconfig && . /.kconfig
test -f /.profile && . /.profile

#--- Branding: a Dust Devil OS variant of Tumbleweed.
# ID stays "opensuse-tumbleweed" so zypper, opi and other tools keep recognising the base.
osr=/usr/lib/os-release
# shellcheck source=/dev/null
tw_version=$(. "$osr"; echo "${VERSION_ID:-}")
sed -i -e '/^PRETTY_NAME=/d' -e '/^VARIANT=/d' -e '/^VARIANT_ID=/d' "$osr"
cat >> "$osr" <<EOF
PRETTY_NAME="Dust Devil OS (openSUSE Tumbleweed ${tw_version})"
VARIANT="Dust Devil OS"
VARIANT_ID=dustdevil
EOF

#--- Shell prompt for new users (starship), before /etc/skel is copied.
grep -q 'starship init bash' /etc/skel/.bashrc 2>/dev/null ||
    echo 'command -v starship >/dev/null && eval "$(starship init bash)"' >> /etc/skel/.bashrc

#--- Live user: no password, passwordless sudo, logged straight into Niri by greetd.
groups=""
for g in wheel video audio input render gamemode; do
    getent group "$g" >/dev/null && groups="${groups:+$groups,}$g"
done
id live >/dev/null 2>&1 || useradd -m -U -G "$groups" -s /bin/bash -c "Dust Devil Live" live
passwd -d live
echo 'live ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/50-live
chmod 0440 /etc/sudoers.d/50-live

#--- Services
systemctl enable greetd.service NetworkManager.service bluetooth.service power-profiles-daemon.service
systemctl disable wicked.service 2>/dev/null || true
systemctl disable sshd.service 2>/dev/null || true
systemctl set-default graphical.target

#--- Flathub, so apps not in Tumbleweed are one command away.
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true

# Performance pack. Scripts copied from Windows lose their execute bit, so set it here.
chmod 0755 /usr/bin/ddctl /usr/bin/dd-game /usr/libexec/dustdevil/ddctl-helper
# sched_ext scheduler at boot (scx_lavd, see /etc/default/scx) and the LACT GPU daemon.
systemctl enable scx.service
systemctl enable lactd.service 2>/dev/null || true
# Nothing on the desktop needs to wait for the network before boot finishes.
systemctl disable NetworkManager-wait-online.service 2>/dev/null || true

# The overlay in kiwi/root/ can change the permissions of folders that packages own
# (/usr/share/polkit-1/rules.d, for one). Put every packaged file back to its packaged mode.
rpm --setperms -a >/dev/null 2>&1 || true
