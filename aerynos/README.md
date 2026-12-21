# SaintOS live ISO (aerynOS-based prototype)

**SaintOS** is the same Niri gaming and dev desktop as the earlier Tumbleweed build ("Dust Devil OS"),
rebuilt on [aerynOS](https://aerynos.com) (alpha, rolling, `moss` packages). Name, ID and version live in
`branding.conf`.

**Status (2026-12-21):** builds, and boots in VirtualBox (UEFI) straight into Niri. Checked in the running
live system: the sysctls, NTSYNC access, zram, MGLRU, THP defrag, the services, and `saintctl` mode switching
(Gaming = `scx_flash`, Battery = `scx_lavd`, Balanced = kernel EEVDF) through `scx_loader` with no password
prompt. Not tested yet: real hardware, NVIDIA, Steam and games.

## Build

On a Linux host with `moss` (built from [os-tools](https://github.com/AerynOS/os-tools)), `systemd-nspawn`,
`xorriso`, `squashfs`, `dosfstools`:

```bash
sudo env PATH="$PATH" STONE_CACHE=/var/cache/stones ./build-iso.sh -y -c zstd3 -r unstable
```

The ISO, its package list and sha256 land in `out/`. Only one build runs at a time
(`/run/lock/<id>-iso.lock`), and the work folder is unmounted before anything in it is deleted.

| File | What it is |
|---|---|
| `build-iso.sh` | UEFI live ISO builder, derived from aerynOS [img-tests](https://github.com/AerynOS/img-tests) `desktop/img.sh` (MPL-2.0) |
| `pkglist` | Packages, one per line (names checked with `moss pkg info`) |
| `post-install.sh` | Runs inside the image: branding, live user, services |
| `rootfs/` | Files copied over the image (configs, `saintctl`) |
| `branding.conf` | Name, ID, version and ISO label |

## Design decisions

- **One kernel, `linux-stable`.** `nvidia-graphics-driver` pulls in the stable-kernel NVIDIA modules, and
  aerynOS's `linux-gaming` has the same scheduler config (it only adds handheld patches).
- **Config lives in `/etc`.** A moss state switch rebuilds `/usr` from package data, so the overlay is applied
  after the build's state rollback, and everything with an `/etc` location goes there.
- **No sched_ext scheduler at boot.** aerynOS starts `scx_lavd --autopower`; 2026 tests on Intel hybrid laptops
  caught lavd putting game threads on E-cores. Gaming mode (and GameMode, while a game runs) uses `scx_flash`
  in performance mode, the best-measured option for CPU-bound games.
- **NVIDIA:** NVIDIA's own `DynamicPowerManagement` default, memory zeroing left on, `nvidia-powerd` started when
  the driver binds (laptop Dynamic Boost), `nvidia-persistenced` off.

## Known issues

- Alacritty draws nothing under VirtualBox's 3D graphics (a VM graphics quirk; real GPUs are fine). Use
  Ctrl+Alt+F2 for a text console in the VM.
- aerynOS's `systemd-loop@…sr0.service` fails on the live CD (cosmetic).
- The tools in `/usr` (`saintctl`, `saint-game`, the polkit action) disappear after a `moss` transaction on the
  running system; they need to become a `.stone` package in our own repository.
- No installer yet, and the live session has no lock screen.
