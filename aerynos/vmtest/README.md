# SaintOS VM tests

The release gates in [docs/UPDATES.md](../../docs/UPDATES.md) run here: a SaintOS ISO booted in a VirtualBox VM,
tested in its live session, installed to the VM's disk (on its own and next to a Windows layout), then the installed
system tested over SSH: an update from a test channel, rollback, a reboot, hours of soak.

## The VM, once

EFI, 8 GB RAM, 4 CPUs, NAT networking, a SATA controller with 3 ports: the ISO on port 0, an empty 64 GB disk on
port 1, and for the next-to-Windows test an empty 80 GB disk on port 2. SSH to the installed system:

```
VBoxManage modifyvm saintos-test --natpf1 "ssh,tcp,127.0.0.1,2226,,22"
VBoxManage modifyvm saintos-test --nat-localhostreachable1 on
```

The second line matters for a VM made with VirtualBox 7: its NAT no longer reaches the host's own 127.0.0.1 through
10.0.2.2 by default, so `curl 10.0.2.2:8765/...` (serve.py) fails with "Could not connect" and the scripts never
start. A second test VM needs its own SSH port (2227, say): `SAINTOS_VMTEST_PORT=2227 vmtest/installed.sh ...`.

A credentials file outside the repo with two lines, `user:NAME` and `password:SECRET`, for the test user.

## A run

```
python3 vmtest/serve.py &                         # serves www/ to the VM; reports land in results/
vmtest/prepare.sh overlay                         # only to test newer files over an older ISO
vmtest/prepare.sh answers CREDENTIALS             # the installer's answers and an SSH key in keys/

powershell -File vmtest/run-iso.ps1 -Iso X.iso                                            # live session
powershell -File vmtest/run-iso.ps1 -Iso X.iso -Script install.sh -Result install.txt      # install, power off
# start the VM again: it boots its disk (the install put its boot entry first; leave the ISO in, as an empty
# drive makes the firmware forget the CD-ROM. run-iso.ps1 puts the CD-ROM first again either way). Then:
vmtest/installed.sh CREDENTIALS health            # boot, services, every saintctl command, the desktop
vmtest/installed.sh CREDENTIALS update            # update from www/repo-testing, no downgrade, rollback
vmtest/installed.sh CREDENTIALS reboot
vmtest/installed.sh CREDENTIALS after-reboot
vmtest/installed.sh CREDENTIALS soak 240          # four hours; results/soak.txt every 10 minutes
# kernel A/B: three runs on each kernel (about 12 minutes a run, one at a time), then compare the medians
vmtest/installed.sh CREDENTIALS bench-stock-1     # ...-2, -3; then in the VM, as root: saintctl kernel install
                                                  # saintos --yes; saintctl kernel default saintos; reboot
vmtest/installed.sh CREDENTIALS bench-saintos-1   # ...-2, -3
python3 vmtest/bench-compare.py vmtest/results stock saintos
# better in a VM: the kernels alternating boot by boot (the host's load moves the numbers more than a kernel does)
vmtest/ab-interleaved.sh CREDENTIALS 4            # 4 rounds, ~7 minutes a boot; a later start appends: ... 4 5
python3 vmtest/ab-compare.py vmtest/results/ab-interleaved.txt
# with the 80 GB disk attached as the only empty one (and, like a laptop, the only disk):
powershell -File vmtest/run-iso.ps1 -Iso X.iso -Script dualboot.sh -Result dualboot.txt
# start it again (it boots SaintOS from that disk), then:
vmtest/installed.sh CREDENTIALS dualboot          # Windows in the boot menu, saintctl windows restart --check
vmtest/installed.sh CREDENTIALS restart-windows   # restarts into the stand-in Windows loader (a systemd-boot copy)
vmtest/installed.sh CREDENTIALS after-windows     # that loader ran, the one-shot is used up, SaintOS is back
vmtest/prepare.sh clean
```

The test channel: `tools/release-repo.sh` output copied to `www/repo-testing/` (stone.index, the packages,
latest.txt). `installed.sh update` points the installed system's update channel at it.

| Script (in the VM) | What it checks |
|---|---|
| `live.sh` | Niri, modes, game profiles, the game hook, tune, kernel tool, hwcheck, the update channel, apps, AI; ends with `couch-test.sh` (desktop ⇄ couch mode) |
| `install.sh` | `saint-install --auto` onto the empty disk, the password never in the log, partitions, boot loader, fstab, user, SSH key |
| `dualboot.sh` | a Windows 11 layout (EFI, MSR, C: shrunk, recovery at the end) with known bytes, `MODE=free`, then: every Windows byte and partition-table entry unchanged, Windows in the boot menu |
| `installed-test.sh` | `health`, `update`, `after-reboot`, `dualboot`, `after-windows`, `bench-TAG` (above) |
| `soak.sh` | hours of mode, theme and night-light switching, terminals, update checks; memory growth, errors, crashes, failed units |
| `bench-extra.py` | timer wake-ups, program start, page faults, memory copy (bench.sh and ab-interleaved.sh) |
| `bench.sh`, `diet.sh` | kernel comparison numbers (one run at a time, detached: the busy tests can starve SSH); boot time and idle memory |

Boot reliability: `vmtest/boot-loop.sh CREDENTIALS 24` reboots the installed VM 24 times (alternating the stock and
speed kernels; name kernels after the count to pick others) and counts the boots that don't answer within 4 minutes.
For each of those it keeps a screenshot, the kernel's task lists (sent through SysRq to the serial port, which
VirtualBox writes to `serial.log` in the VM's folder) and the stuck boot's last journal lines. Its first run adds a
kernel option file for that on the test VM (see the script's header).

When the VM hangs or a measurement looks odd, check the host first: `Logs/VBox.log` in the VM's folder says
"Guest seems to be unresponsive" when Windows' hypervisor paused the whole VM (seen for 30 s to 6 minutes at a time),
and the guest then logs soft lockups on every CPU at once. The test VMs keep their journal synced every 2 s
(`installed-test.sh` sets it up), so a power-cycled VM still shows where it stopped.
