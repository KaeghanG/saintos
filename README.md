# Dust Devil OS

A tinkerer's playground built on **openSUSE Tumbleweed**, with the **Niri** scrolling tiling compositor, set up out of the box for **gaming** and **development**.

> **Status: v0.2, early work in progress.** It builds a live ISO you can boot and try. There is no installer yet.

![Dust Devil OS live session: Niri with Waybar, the dusk wallpaper and the key overlay](docs/screenshot.png)

## Why openSUSE instead of Arch (or Omarchy)?

[Omarchy](https://omarchy.org) is an excellent, opinionated Arch + Hyprland setup. Dust Devil OS makes different bets:

| | Omarchy (Arch) | Dust Devil OS (openSUSE Tumbleweed) |
|---|---|---|
| **How updates arrive** | Arch packages land one by one as soon as they're built | Tumbleweed ships whole snapshots, and only after [openQA](https://openqa.opensuse.org) automated testing passes |
| **Tiling** | Hyprland: dynamic tiling, new windows squeeze the others | Niri: scrollable tiling. Windows sit on an endless horizontal strip, so opening one never squishes the rest |
| **Secure Boot** | Supported since 4.6, but you clear the firmware keys and enroll your own | openSUSE's shim is signed by Microsoft, so it boots with the factory keys |
| **NVIDIA** | Prebuilt modules since 4.6 | openSUSE's open NVIDIA kernel module is in the main repo, already signed for Secure Boot |
| **Snapshots and rollback** | btrfs + snapper | snapper is SUSE's own tool: zypper snapshots before and after every change, bootable from the boot menu (comes with the installer, see the roadmap) |
| **Building a distro on top** | AUR plus your own package mirror | [Open Build Service](https://build.opensuse.org) builds and hosts your packages, repos and ISOs for free, with [KIWI](https://osinside.github.io/kiwi/) as the image builder |

**Where Omarchy and Arch are ahead:** the AUR has far more software than openSUSE's repos, the community is bigger, and Omarchy has years of polish. Dust Devil OS fills gaps with Flathub, `opi` (installs from Open Build Service and Packman) and `distrobox` (run another distro's packages, the AUR included, in a container). Some media codecs need Packman (`opi codecs`).

Omarchy details are as of Omarchy 4.6 ([Linuxiac](https://linuxiac.com/arch-based-omarchy-4-6-adds-secure-boot-fortnite-and-local-ai-support/), [Phoronix](https://phoronix.com/news/Omarchy-4.6-rc2)).

## What's in it

- **Desktop:** Niri with Dust Devil defaults (desert-dusk accent, rounded corners, shadows, Omarchy-style keys), Waybar, fuzzel launcher, mako notifications, swaylock, Alacritty, greetd + tuigreet login
- **Gaming:** Steam, GameMode, MangoHud, gamescope, Vulkan for AMD and Intel (64- and 32-bit)
- **Dev and tinkering:** git, Neovim, Podman, distrobox, Flatpak with Flathub, opi, starship prompt, fish, btop, fastfetch
- **Apps:** Firefox, Thunar, mpv, imv
- Plain Tumbleweed repos, so updates come straight from openSUSE (`sudo zypper dup`)

## Performance pack (v0.2)

Tuning that gaming distros like SteamOS, CachyOS and Pop!_OS use, on top of Tumbleweed's kernel (already fully preemptible at 1000 Hz):

| What | Why |
|---|---|
| **sched_ext + `scx_lavd`** CPU scheduler at boot | Latency-aware scheduler built for gaming on the Steam Deck. Follows the power profile. If it ever fails, the kernel falls back to its default scheduler on its own |
| **Gaming mode on game launch** | GameMode switches to the performance power profile and `scx_lavd --performance` while a game runs, and puts everything back after |
| **NTSYNC** loaded at boot | Windows-style sync in the kernel, so Wine and Proton games stutter less |
| **zram** swap (half of RAM, zstd) | Compressed swap in RAM instead of a slow swap file. Tuned with swappiness 180 and page-cluster 0 |
| **MGLRU** and THP `defer+madvise` | Smarter memory reclaim and no huge-page stalls when RAM fills up |
| `vm.max_map_count` 2147483642, split-lock slowdown off | Same as SteamOS: fixes crashes and slowdowns in some games |
| **BBR** + fq | Better download speed and lower latency on busy connections |
| **BFQ** for hard drives and USB sticks | Desktop stays responsive during big copies (NVMe and SSDs keep the faster defaults) |
| MangoHud in Dust Devil colors, GOverlay, LACT, 32-bit GameMode and MangoHud | FPS and frame-time overlay, a GUI to tune it, and GPU tuning for AMD and NVIDIA |

### `ddctl`, the Dust Devil control tool

Click the mode in the top-right of the bar, or press `Super+P`, for a menu. From a terminal:

```bash
ddctl status                 # mode, power profile, scheduler, zram, NTSYNC, GameMode
ddctl mode gaming            # or balanced, battery
ddctl sched list             # lavd, bpfland, flash, cosmos, rusty, p2dq
ddctl sched bpfland --save   # switch scheduler and keep it after reboot
ddctl sched off              # back to the kernel's own scheduler (EEVDF)
ddctl doctor                 # check every tweak above and say how to fix what's off
```

Steam launch options: `dd-game %command%` adds GameMode (and so Gaming mode) plus the MangoHud overlay. `Right Shift+F12` hides the overlay, `Left Shift+F1` cycles the FPS limit.

## Keys

| Keys | Action |
|---|---|
| `Super+Return` | Terminal (Alacritty) |
| `Super+Space` | App launcher (fuzzel) |
| `Super+B` / `Super+E` / `Super+G` | Firefox / Thunar / Steam |
| `Super+P` | Dust Devil menu: modes and CPU schedulers |
| `Super+O` | Overview of all workspaces |
| `Super+Shift+/` | Show all keys |
| `Super+Shift+E` | Log out |

All of Niri's default keys work too (`Super+T`, `Super+D`, and so on). The config lives in `~/.config/niri/config.kdl` and Niri reloads it when you save.

## Build the ISO

On openSUSE Tumbleweed (a VM, bare metal, or a privileged Tumbleweed container):

```bash
sudo zypper in python3-kiwi kiwi-systemdeps
./build.sh                  # ISO lands in /var/tmp/dustdevil-build
```

The image is described in [`kiwi/config.kiwi`](kiwi/config.kiwi) (packages and repos). [`kiwi/config.sh`](kiwi/config.sh) runs inside the image (users, services, branding), and [`kiwi/root/`](kiwi/root) is copied over the image (configs, wallpaper).

## Try it

Boot the ISO (about 2 GB, UEFI only) in a VM or write it to a USB stick. The live session logs in as `live` (no password) straight into Niri.

Tested so far: VirtualBox 7.2 with EFI, VMSVGA graphics and 3D acceleration on. Not yet tested on real hardware.

Known issues:

- The live user has no password, so don't lock the screen in the live session (`Super+Alt+L`), because there is nothing to unlock it with.
- In VirtualBox with 3D acceleration, Alacritty can open as a blank window (it still takes input). Starting it with software rendering works: `LIBGL_ALWAYS_SOFTWARE=1 alacritty`.

## Roadmap

- [ ] Installer (KIWI OEM install image) with btrfs + snapper rollback
- [ ] NVIDIA setup: openSUSE's signed open driver plus NVIDIA's userspace repo
- [ ] `dustdevil-release` and branding packages, built on Open Build Service
- [ ] Hosted repo and automatic ISO builds on Open Build Service
- [ ] A Dust Devil tweak tool for tinkerers (performance profiles, themes, gaming toggles)

## Credits

Built on [openSUSE Tumbleweed](https://get.opensuse.org/tumbleweed/) with [KIWI](https://github.com/OSInside/kiwi). The default Niri config is adapted from [niri](https://github.com/niri-wm/niri)'s own default config (GPL-3.0-or-later). The wallpaper is generated by [`assets/make-wallpaper.py`](assets/make-wallpaper.py).

Dust Devil OS is not affiliated with or endorsed by SUSE or the openSUSE Project.
