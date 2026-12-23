#!/bin/bash
# Run the installed-system tests over SSH (the VM's port 22 forwarded to the host's 127.0.0.1:2226):
#   vmtest/installed.sh CREDENTIALS health | update | after-reboot
#   vmtest/installed.sh CREDENTIALS soak MINUTES       starts the soak test in the background and returns
#   vmtest/installed.sh CREDENTIALS ssh 'command'      anything else, as the test user
# CREDENTIALS: the same file prepare.sh answers read; its password goes to sudo on stdin, never on a command line.
set -uo pipefail
V="$(cd "$(dirname "$0")" && pwd)"
c="${1:?usage: installed.sh CREDENTIALS PART}"; part="${2:?usage: installed.sh CREDENTIALS PART}"
u="$(sed -n 's/^user://p' "$c" | tr -d '\r')"
SSH=(ssh -p "${SAINTOS_VMTEST_PORT:-2226}" -i "$V/keys/vmtest_ed25519" -o UserKnownHostsFile="$V/keys/known_hosts"
     -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10 -o ServerAliveInterval=30 "$u@127.0.0.1")
SCP=(scp -q -P "${SAINTOS_VMTEST_PORT:-2226}" -i "$V/keys/vmtest_ed25519" -o UserKnownHostsFile="$V/keys/known_hosts"
     -o StrictHostKeyChecking=accept-new)
pw() { sed -n 's/^password://p' "$c" | tr -d '\r'; }
case "$part" in
    health|update|after-reboot)
        "${SCP[@]}" "$V/www/installed-test.sh" "$u@127.0.0.1:installed-test.sh" || exit 1
        pw | "${SSH[@]}" "bash installed-test.sh $part" ;;
    soak)
        "${SCP[@]}" "$V/www/soak.sh" "$u@127.0.0.1:soak.sh" || exit 1
        "${SSH[@]}" "nohup bash soak.sh ${3:-120} > /dev/null 2>&1 < /dev/null & echo soak started for ${3:-120} minutes" ;;
    ssh) "${SSH[@]}" "${3:?command}" ;;
    *) sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
