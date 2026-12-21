# SaintOS

A tinkerer's playground built on **[aerynOS](https://aerynos.com)**, with the **Niri** scrolling tiling compositor, tuned out of the box for **gaming** and **development**.

> **Status: v0.1.0 prototype.** It builds a live ISO that boots straight into Niri. There is no installer yet, and
> aerynOS itself is still alpha. Tested so far only in VirtualBox: not yet on real hardware, NVIDIA GPUs, or with
> Steam games.

![SaintOS live session: Niri with Waybar, the dusk wallpaper and the key overlay](docs/screenshot-saintos.png)

## Why aerynOS?

- **Atomic updates.** aerynOS's package manager, `moss`, builds each change as a new system state, which can be rolled back as a whole.
- **Modern, fast base.** It's a rolling release built with LLVM, with current kernels, Mesa and NVIDIA drivers.
- **Gaming pieces already packaged.** Steam, gamescope, GameMode, MangoHud, the `sched_ext` CPU schedulers with `scx_loader`, LACT, and NVIDIA's open kernel modules.

## What's in it

- **Desktop:** Niri with SaintOS defaults (desert-dusk accent, rounded corners, Omarchy-style keys), Waybar, fuzzel launcher, mako notifications, Alacritty, yazi file manager, greetd autologin
- **Gaming:** Steam, gamescope, GameMode, MangoHud, protontricks, LACT for GPU tuning, Vulkan tools
- **GPUs:** Mesa for AMD and Intel; NVIDIA's driver with the open kernel modules, 32-bit libraries and VA-API
- **Apps and tools:** Firefox, Flatpak with Flathub, GParted, starship prompt, fastfetch
- **Kernel:** aerynOS `linux-stable` (one kernel; the NVIDIA modules are built for it)

## Performance defaults

Chosen from a research pass over what measurably helps games (see [`aerynos/README.md`](aerynos/README.md) for the design notes):

| What | Why |
|---|---|
| **Kernel scheduler (EEVDF) at boot**, `scx_flash` in Gaming mode | aerynOS starts `scx_lavd` at boot, but on Intel hybrid laptops lavd was caught putting game threads on the slow E-cores. `scx_flash` in performance mode measured best for CPU-bound games |
| **Gaming mode on game launch** | GameMode switches to the performance power profile and `scx_flash` while a game runs, and puts everything back after. No core pinning or parking: pinning games to P-cores lowered 1% lows in tests |
| **NTSYNC** loaded at boot, open to the logged-in user | Windows-style sync in the kernel for Wine and Proton |
| **zram** swap (half of RAM, up to 16 GB, zstd) + **systemd-oomd** | Compressed swap in RAM with swappiness 180 and page-cluster 0; oomd stops a runaway app before the desktop freezes |
| **MGLRU** and THP `defer+madvise` | Smarter memory reclaim and no huge-page stalls when RAM fills up |
| `vm.max_map_count` 2147483642, split-lock slowdown off | Same as SteamOS: fixes crashes and slowdowns in some games |
| **BBR**, MTU probing, short FIN timeout | Better throughput and recovery on lossy connections (fq_codel stays the queue) |
| 10 GB shader caches (Mesa and NVIDIA) | Fewer shader recompiles and less stutter in big games |
| **NVIDIA:** `nvidia-powerd` when the driver loads, runtime power management, nouveau off | Dynamic Boost on laptops, and the GPU can sleep when idle |
| BFQ for spinning hard drives, Wi-Fi power saving off | Desktop stays responsive during big copies; steadier Wi-Fi latency |

### `saintctl`, the SaintOS control tool

Click the mode in the top-right of the bar, or press `Super+P`, for a menu. From a terminal:

```bash
saintctl status                 # mode, power profile, scheduler, zram, NTSYNC, GameMode
saintctl mode gaming            # or balanced, battery
saintctl sched list             # lavd, bpfland, flash, cosmos, rusty, p2dq
saintctl sched bpfland --save   # switch scheduler and keep it after reboot
saintctl sched off              # back to the kernel's own scheduler (EEVDF)
saintctl doctor                 # check the tweaks above and say how to fix what's off
```

| Mode | Power profile | CPU scheduler |
|---|---|---|
| Gaming | performance | `scx_flash`, performance |
| Balanced | balanced | kernel EEVDF |
| Battery | power-saver | `scx_lavd`, powersave |

Steam launch options: `saint-game %command%` adds GameMode (and so Gaming mode) plus the MangoHud overlay; `SAINT_NO_HUD=1 saint-game %command%` skips the overlay. `Right Shift+F12` hides the overlay, `Left Shift+F1` cycles the FPS limit.

## Keys

| Keys | Action |
|---|---|
| `Super+Return` or `Super+T` | Terminal (Alacritty) |
| `Super+Space` or `Super+D` | App launcher (fuzzel) |
| `Super+B` / `Super+E` / `Super+G` | Firefox / files (yazi) / Steam |
| `Super+P` | SaintOS menu: modes and CPU schedulers |
| `Super+O` | Overview of all workspaces |
| `Super+Shift+/` | Show all keys |
| `Super+Shift+E` | Log out |

All of Niri's default keys work too. The config lives in `~/.config/niri/config.kdl` and Niri reloads it when you save.

## Build the ISO

On a Linux host with `moss` (built from [os-tools](https://github.com/AerynOS/os-tools)), `systemd-nspawn`, `xorriso`, `squashfs` and `dosfstools`:

```bash
cd aerynos
sudo env PATH="$PATH" STONE_CACHE=/var/cache/stones ./build-iso.sh -y -c zstd3 -r unstable
```

The ISO (about 3.6 GB, UEFI only), its package list and sha256 land in `aerynos/out/`. [`aerynos/pkglist`](aerynos/pkglist) lists the packages, [`aerynos/post-install.sh`](aerynos/post-install.sh) runs inside the image (branding, live user, services), and [`aerynos/rootfs/`](aerynos/rootfs) is copied over the image (configs, `saintctl`).

## Try it

Boot the ISO in a VM or write it to a USB stick. The live session logs in as `live` (no password) straight into Niri.

Known issues:

- The live user has no password, so don't lock the screen (`Super+Alt+L`): there is nothing to unlock it with.
- In VirtualBox with 3D acceleration, Alacritty opens as a blank window. Use `Ctrl+Alt+F2` for a text console in the VM.
- `saintctl` and `saint-game` disappear after installing packages with `moss` on the running live system. They need to become a package in a SaintOS repository.
- aerynOS's `systemd-loop@…sr0.service` fails on the live CD (harmless).

## Roadmap

- [ ] Installer
- [ ] SaintOS package repository (`saintctl`, branding, configs as `moss` packages)
- [ ] Test on real hardware: Intel + NVIDIA laptop, AMD and Intel Arc desktops
- [ ] Niri variable refresh rate for games, and a gamescope session
- [ ] SaintOS wallpaper and branding

## Earlier: Dust Devil OS (openSUSE Tumbleweed)

SaintOS started as **Dust Devil OS**, the same desktop on openSUSE Tumbleweed built with KIWI. That build is kept in [`kiwi/`](kiwi) and [`build.sh`](build.sh), and on the [`tumbleweed`](https://github.com/KaeghanG/saintos/tree/tumbleweed) branch (v0.2). It is no longer developed.

## Credits

Built on [aerynOS](https://aerynos.com). `aerynos/build-iso.sh` is derived from aerynOS [img-tests](https://github.com/AerynOS/img-tests) (MPL-2.0). The default Niri config is adapted from [niri](https://github.com/niri-wm/niri)'s own default config (GPL-3.0-or-later). The wallpaper is generated by [`assets/make-wallpaper.py`](assets/make-wallpaper.py).

SaintOS is not affiliated with or endorsed by the aerynOS project.
