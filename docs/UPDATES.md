# How SaintOS updates reach your machine

SaintOS is two things on your disk: aerynOS's packages (the base system, Mesa, Steam's libraries, everything
`moss` installs), and SaintOS's own packages: `saintos-desktop` (all of `aerynos/rootfs/usr`: saintctl, themes,
configs), the SaintOS kernel, its NVIDIA modules, the patched niri, Gjallarhorn and elephant. One command updates
both, through moss, so every update is one system state you can undo.

```
saintctl update                  SaintOS + aerynOS packages, Flatpak apps, firmware (asks first)
saintctl update --check          what's waiting, changing nothing
saintctl update status           this build, its channel, what the channel has
saintctl update channel testing  follow new builds first (stable | testing | off)
saintctl rollback                back to the state before an update
```

The bar's update arrows count both kinds every 6 hours (saintos-update-check.timer).

## Where SaintOS's packages come from

A **channel** is a GitHub release on this repository, `repo-stable` or `repo-testing`. Its files are a moss
repository: `stone.index`, the `.stone` packages, `SHA256SUMS`, and `latest.txt`:

```
VERSION=0.1.0
RELEASE=2612230215        build time, YYMMDDHHMM: only ever grows
DATE=2026-12-23T02:15Z
NOTE=Divine mode: a GPU overclock tuned on your own card
```

Every SaintOS build carries the same three facts in `/usr/share/saintos/build-info`. The ISO also carries its own
packages at `/var/lib/saintos/repo` (priority 10), so a machine that never reaches GitHub still has a complete,
consistent system.

**Why the rules below are careful:** `moss sync` takes each package from the highest-priority repository that has
it and replaces the installed one whenever the two differ, older or not (read in moss's `client/sync.rs`). So
switching the channel off after a machine has taken a build from it would quietly put the ISO's older build back.
Before each update, `update-channel` compares this system's build (I), the ISO copy's (L) and the channel's (C):

| Situation | What moss is pointed at |
|---|---|
| C is newer than I, or the same | the channel (priority 20, above the ISO copy); a newer one gets installed |
| C is older than I, the channel switched off by you, unreachable, or nothing published | the ISO copy, but only if it is as new as I (L ≥ I). Otherwise moss keeps the channel it already follows: switching away would downgrade |
| You switch to a channel that is behind this system (testing → stable) | it keeps following the old channel until the new one catches up, then switches by itself |
| The followed channel itself went back (a pulled build, see below) | the channel, so the fix reaches everyone; switching it off would go back further |

`saintctl update channel off` is refused once the system runs a build newer than the ISO copy, for the same reason.
`saintctl update status` shows the decision before anything changes.

## Making a release (the gates)

Nothing reaches the stable channel without passing every step before it.

1. **Change and unit tests.** `aerynos/tests/run.sh` on the build VM: saintctl's modes, the root helper, Divine
   mode against a fake GPU, the update channel against a fake channel, `saintctl ai` against a fake GitHub,
   `hwcheck` on fake hardware, `saintctl windows` on a fake Windows drive, `publish-repo.sh` against a fake GitHub
   CLI, and the configs (JSON, TOML, udev rules, systemd units). Plus ShellCheck on every script.
2. **Build.** On the build VM: `sudo tools/release-repo.sh notes.txt` builds `saintos-desktop` with a new release
   number and gathers the kernel, NVIDIA and other SaintOS builds into `out/repo`.
3. **Live test.** An ISO from the same tree boots in the test VM, and `live.sh` checks every feature in the
   running session (modes, Divine, the bar, couch mode, themes, lights, the firewall...). How: `aerynos/vmtest/`.
4. **Install test.** `saint-install --auto` installs that ISO onto the VM's disk, and again next to a Windows
   layout (every Windows byte must be unchanged). The installed system boots and is checked over SSH: no failed
   services, every saintctl command, the desktop, then an update from a test channel, a check that losing the
   channel never downgrades, rollback and forward again, a reboot into the update.
5. **Testing channel.** `tools/publish-repo.sh out/repo testing`. The test VM follows `testing`, updates itself
   from it, and runs the checks again: this is the real update path, from GitHub, on a system that was
   installed from an older build.
6. **Soak.** At least a day on testing (and on a real machine following testing) with no failed checks, no new
   errors in the journal, no slowdown in Performance guard.
7. **Stable.** `tools/publish-repo.sh --promote testing stable` copies the exact files: what reaches stable is
   byte for byte what was tested.

## When an update goes wrong

- **Undo it:** `saintctl rollback previous`, then reboot. `/usr` goes back; `/etc` and `/home` don't change.
- **Slower after an update:** Performance guard measures before and after (`saintctl guard`) and says which
  packages changed.
- **Won't boot:** boot the SaintOS USB stick, mount the SaintOS partition and run `sudo moss -D /mnt state list`, then `sudo moss -D /mnt state activate N` with the state before the update. (Whether the boot menu also keeps the previous kernel's entry is checked by the install test.)
- **A bad build on a channel:** publish a fixed build (a higher RELEASE always wins); machines that already took
  the bad one can roll back with one command meanwhile. `publish-repo.sh` refuses to move a channel backwards;
  `--allow-older` overrides that as a last resort, and every machine following the channel then goes back too.

## aerynOS's own updates

aerynOS is rolling: its updates reach SaintOS machines straight from aerynOS (`unstable` stream), not through
SaintOS's gates. Today the safety net is the same: moss states, rollback and Performance guard. Next step: aerynOS's
repository can be pinned to a tagged snapshot (`moss repo add ... --root-index version=tag/...`); once aerynOS
publishes tags regularly, SaintOS stable can pin a snapshot that passed the gates above, and move it forward
with each SaintOS release.

## Services across updates

After every moss transaction, aerynOS runs a presets trigger: each service it hasn't met before gets switched on or
off by the preset files, once, and a note in `/var/lib/moss/triggers/presets` says it was met. So:

- **What you switch on or off yourself stays that way** (`systemctl enable --now docker`): moss presets a service only
  the first time it meets it.
- **A new SaintOS service that arrives in an update** is switched on or off by SaintOS's presets,
  `/usr/lib/systemd/system-preset/40-saintos.preset` and `user-preset/40-saintos.preset`. Add new default-on
  services there, and to `post-install.sh` (`aerynos/tests/configs.sh` checks the two agree).
- **The ISO and the installer note every service there is as met.** Without that, the first update after installing
  put every service back to aerynOS's presets: no greetd (a text login instead of the desktop), no SSH, no SaintOS
  timers. The VM tests check the services survive an update and a reboot.
- SSH asked for at install (`SSH_KEY`) also gets a preset of your own, `/etc/systemd/system-preset/20-saintos-install.preset`,
  which outranks the system's "sshd off".

## Publishing safely

- Packages are checked by moss against the SHA-256 in the index, and the index comes over HTTPS from GitHub. Whoever
  can publish releases on this repository can publish SaintOS updates: keep two-factor login on the GitHub account.
- `publish-repo.sh` uploads new packages first, then the index, then removes old packages, so a machine updating
  at that moment never sees an index that names a missing file. (GitHub replaces a file by deleting it first, so
  for a moment there may be no index at all: an update at that second fails and simply works next time.)
- If a channel exists but its `latest.txt` can't be read, `publish-repo.sh` stops rather than guess, so a network
  hiccup can't let an older build through. `aerynos/tests/publish-repo.sh` checks all of this against a fake
  GitHub CLI.
- Release files are limited to 2 GiB each; the largest SaintOS package (the kernel) is far below that.

## Later

- Build and test in GitHub Actions instead of the build VM (aerynOS in a container), so every push to `main` gets
  steps 1 and 2 by itself.
- Automatic boot fallback: if a new state fails to reach the desktop twice, go back to the previous one.
