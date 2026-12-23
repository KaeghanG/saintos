# Shared helpers for SaintOS commands. Source it: . /usr/libexec/saintos/lib.sh

die() { printf 'Error: %s\n' "$*" >&2; exit 1; }
note() { printf '%s\n' "$*" >&2; }

# Names of the packages in the active moss state, one per line. Reads moss's database read-only, so it
# works without root (moss itself opens a lock file only root can write); falls back to moss.
moss_installed_names() {
    python3 - 2>/dev/null <<'PY' || moss pkg list --installed 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | awk 'NF { print $1 }'
import sqlite3
def db(name):
    return sqlite3.connect('file:/.moss/db/%s?mode=ro' % name, uri=True)
state = int(open('/usr/.stateID').read().strip())
ids = [r[0] for r in db('state').execute('select package_id from state_selections where state_id = ?', (state,))]
if not ids:
    raise SystemExit(1)
meta, names = db('install'), set()
for i in range(0, len(ids), 500):
    part = ids[i:i + 500]
    names.update(r[0] for r in meta.execute('select name from meta where package in (%s)' % ','.join('?' * len(part)), part))
print('\n'.join(sorted(names)))
PY
}

# Pick one line from stdin with a menu. Prints the chosen line; empty if cancelled.
#   saint_dmenu "Prompt"
saint_dmenu() {
    local prompt="${1:-Choose}"
    if command -v walker >/dev/null 2>&1; then
        walker --dmenu --placeholder "$prompt" 2>/dev/null
    elif command -v fuzzel >/dev/null 2>&1; then
        fuzzel --dmenu --prompt "$prompt > " 2>/dev/null
    else
        die "no menu program (walker or fuzzel) found"
    fi
}

# A boot loader record from this start (systemd-boot's LoaderEntries, LoaderEntryDefault, LoaderEntrySelected...):
# its UTF-16 strings, one per line. Readable without root. SAINTOS_EFIVARS stands in for the folder (tests).
saint_loader_var() {
    local f="${SAINTOS_EFIVARS:-/sys/firmware/efi/efivars}/$1-4a67b082-0a4c-41cf-b6c7-440b29bb8c4f"
    [ -r "$f" ] || return 1
    python3 -c 'import sys
d = open(sys.argv[1], "rb").read()[4:].decode("utf-16-le", "replace")
print("\n".join(e for e in d.split("\0") if e))' "$f"
}

# Show a desktop notification if possible.
saint_notify() {
    command -v notify-send >/dev/null 2>&1 && notify-send -a SaintOS "$@" 2>/dev/null || true
}

# Open a terminal running a command, keeping it open afterwards: saint_term_hold cmd args...
saint_term_hold() {
    exec alacritty --hold -e "$@"
}
