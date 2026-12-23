#!/bin/bash
# Get www/ ready for a test run, on the machine that runs VirtualBox (Git Bash on Windows works):
#   vmtest/prepare.sh overlay              www/overlay.tar.gz: SaintOS's newest files, laid over an older ISO
#   vmtest/prepare.sh answers CREDENTIALS  www/answers.txt for install.sh and dualboot.sh, from a file with
#                                          "user:NAME" and "password:SECRET" lines (kept outside the repo), plus
#                                          an SSH key made in keys/ so installed-test.sh can log in
#   vmtest/prepare.sh clean                delete answers.txt (it holds the password) once the installs are done
set -euo pipefail
V="$(cd "$(dirname "$0")" && pwd)"
case "${1:-}" in
overlay)
    # Everything but pictures and fonts (the ISO has those), owned by root as the package would install them.
    tar -C "$V/../rootfs" --exclude='*.png' --exclude='*.jpg' --exclude='*.webp' --exclude='*.ttf' --exclude='*.otf' \
        --exclude='__pycache__' --owner=0 --group=0 -czf "$V/www/overlay.tar.gz" usr etc
    echo "overlay.tar.gz: $(tar -tzf "$V/www/overlay.tar.gz" | grep -vc '/$') files"
    ;;
answers)
    c="${2:?usage: prepare.sh answers CREDENTIALS_FILE}"
    u="$(sed -n 's/^user:[[:space:]]*//p' "$c" | tr -d '\r' | sed 's/[[:space:]]*$//')"; p="$(sed -n 's/^password:[[:space:]]*//p' "$c" | tr -d '\r' | sed 's/[[:space:]]*$//')"
    [ -n "$u" ] && [ -n "$p" ] || { echo "no user: or password: line in $c"; exit 1; }
    mkdir -p "$V/keys"
    [ -f "$V/keys/vmtest_ed25519" ] || ssh-keygen -q -t ed25519 -N "" -C "saintos-vmtest" -f "$V/keys/vmtest_ed25519"
    umask 077
    printf '%s\n' "MODE=erase" "CONFIRM=ERASE" "FS=xfs" "FULLNAME=SaintOS Tester" "USERNAME=$u" "PASSWORD=$p" \
        "HOSTNAME=saint-vm" "TZ=America/Chicago" "LOGIN=lock" "AFTER=nothing" \
        "SSH_KEY=$(tr -d '\r\n' < "$V/keys/vmtest_ed25519.pub")" > "$V/www/answers.txt"
    echo "answers.txt written ($(wc -l < "$V/www/answers.txt") lines); delete it after the installs: prepare.sh clean"
    ;;
clean) rm -f "$V/www/answers.txt"; echo "answers.txt deleted" ;;
*) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
