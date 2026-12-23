# SaintOS VM tests

The release gates in [docs/UPDATES.md](../../docs/UPDATES.md) run here: a SaintOS ISO booted in a VirtualBox VM,
tested in its live session, installed to the VM's disk (on its own and next to a Windows layout), then the installed
system tested over SSH: an update from a test channel, rollback, a reboot, hours of soak.

## The VM, once

EFI, 8 GB RAM, 4 CPUs, NAT networking, a SATA controller with 3 ports: the ISO on port 0, an empty 64 GB disk on
port 1, and for the next-to-Windows test an empty 80 GB disk on port 2. SSH to the installed system:

```
VBoxManage modifyvm saintos-test --natpf1 "ssh,tcp,127.0.0.1,2226,,22"
```

A credentials file outside the repo with two lines, `user:NAME` and `password:SECRET`, for the test user.

## A run

```
python3 vmtest/serve.py &                         # serves www/ to the VM; reports land in results/
vmtest/prepare.sh overlay                         # only to test newer files over an older ISO
vmtest/prepare.sh answers CREDENTIALS             # the installer's answers and an SSH key in keys/

powershell -File vmtest/run-iso.ps1 -Iso X.iso                                            # live session
powershell -File vmtest/run-iso.ps1 -Iso X.iso -Script install.sh -Result install.txt      # install, power off
# detach the ISO, start the VM from its disk, then:
vmtest/installed.sh CREDENTIALS health            # boot, services, every saintctl command, the desktop
vmtest/installed.sh CREDENTIALS update            # update from www/repo-testing, no downgrade, rollback
vmtest/installed.sh CREDENTIALS ssh 'sudo -S reboot' < <(sed -n 's/^password://p' CREDENTIALS)
vmtest/installed.sh CREDENTIALS after-reboot
vmtest/installed.sh CREDENTIALS soak 240          # four hours; results/soak.txt every 10 minutes
# with the 80 GB disk attached as the only empty one:
powershell -File vmtest/run-iso.ps1 -Iso X.iso -Script dualboot.sh -Result dualboot.txt
vmtest/prepare.sh clean
```

The test channel: `tools/release-repo.sh` output copied to `www/repo-testing/` (stone.index, the packages,
latest.txt). `installed.sh update` points the installed system's update channel at it.

| Script (in the VM) | What it checks |
|---|---|
| `live.sh` | Niri, modes, game profiles, the game hook, tune, kernel tool, hwcheck, the update channel, apps, AI; ends with `couch-test.sh` (desktop ⇄ couch mode) |
| `install.sh` | `saint-install --auto` onto the empty disk, the password never in the log, partitions, boot loader, fstab, user, SSH key |
| `dualboot.sh` | a Windows 11 layout (EFI, MSR, C: shrunk, recovery at the end) with known bytes, `MODE=free`, then: every Windows byte and partition-table entry unchanged, Windows in the boot menu |
| `installed-test.sh` | `health`, `update`, `after-reboot` (above) |
| `soak.sh` | hours of mode, theme and night-light switching, terminals, update checks; memory growth, errors, crashes, failed units |
| `bench.sh`, `diet.sh` | kernel comparison numbers; boot time and idle memory |
