# SaintOS

A tinkerer's playground built on **[aerynOS](https://aerynos.com)**, with the **Niri** scrolling tiling compositor, tuned out of the box for **gaming** and **development**.

> **Status: v0.1.0 prototype.** It builds a live ISO that boots straight into Niri and installs to a disk with
> `saint-install`. aerynOS itself is still alpha. Tested so far only in VirtualBox: not yet on real hardware,
> NVIDIA GPUs, or with Steam games.

![SaintOS live session: Niri with Waybar, the dusk wallpaper and the key overlay](docs/screenshot-saintos.png)

## Why aerynOS?

- **Atomic updates.** aerynOS's package manager, `moss`, builds each change as a new system state, which can be rolled back as a whole.
- **Modern, fast base.** It's a rolling release built with LLVM, with current kernels, Mesa and NVIDIA drivers.
- **Gaming pieces already packaged.** Steam, gamescope, GameMode, MangoHud, the `sched_ext` CPU schedulers with `scx_loader`, LACT, and NVIDIA's open kernel modules.

## What's in it

- **Desktop:** Niri (SaintOS's build, with explicit sync) with SaintOS defaults (rounded corners, Omarchy-style keys), Waybar, walker launcher, swaync notification center, hyprlock lock screen, Alacritty, Nautilus and yazi, night light, a boot splash, greetd autologin
- **Themes:** Stained Glass (the default, and it follows the light outside: Cathedral light), Eclipse, Neon Cathedral, Astral and Dusk, switched together for Niri, Waybar, the terminal, the launcher, notifications and the lock screen (`saintctl theme`). The art is drawn by `assets/make-theme-art.py`, with no outside images
- **Gaming:** Steam, gamescope, GameMode, MangoHud, protontricks, LACT for GPU tuning, Vulkan tools
- **Game launcher:** [Gjallarhorn](https://github.com/KaeghanG/gjallarhorn): Steam, Epic and GOG (through Heroic), Lutris and emulator games in one library, with a controller-driven couch mode. SaintOS builds it from source with Niri window control (focus-follow, moving a game to its monitor) and swaync do-not-disturb
- **GPUs:** Mesa for AMD and Intel; NVIDIA's driver with the open kernel modules, 32-bit libraries and VA-API
- **Apps and tools:** Firefox, Flatpak with Flathub, GParted, starship prompt, fastfetch
- **Kernel:** aerynOS `linux-stable`, and the SaintOS speed kernel one command away (`saintctl kernel install saintos`). The NVIDIA modules are built for both

## Performance defaults

Chosen from a research pass over what measurably helps games (see [`aerynos/README.md`](aerynos/README.md) for the design notes):

| What | Why |
|---|---|
| **Kernel scheduler (EEVDF) at boot**, `scx_flash` in Gaming mode | aerynOS starts `scx_lavd` at boot, but on Intel hybrid laptops lavd was caught putting game threads on the slow E-cores. `scx_flash` in performance mode measured best for CPU-bound games |
| **Gaming mode on game launch** | GameMode switches to the performance power profile and `scx_flash` while a game runs, and turns off Wi-Fi power saving (it causes lag spikes of up to ~280 ms). Everything goes back after. No core pinning or parking: pinning games to P-cores lowered 1% lows in tests |
| **NTSYNC** loaded at boot, open to the logged-in user | Windows-style sync in the kernel for Wine and Proton |
| **zram** swap (half of RAM, up to 16 GB, zstd) + **systemd-oomd** | Compressed swap in RAM with swappiness 180 and page-cluster 0; oomd stops a runaway app before the desktop freezes |
| **MGLRU** and THP `defer+madvise` | Smarter memory reclaim and no huge-page stalls when RAM fills up |
| `vm.max_map_count` 2147483642, split-lock slowdown off | Same as SteamOS: fixes crashes and slowdowns in some games |
| **BBR**, MTU probing, short FIN timeout | Better throughput and recovery on lossy connections (fq_codel stays the queue) |
| 10 GB shader caches (Mesa and NVIDIA) | Fewer shader recompiles and less stutter in big games |
| **NVIDIA:** `nvidia-powerd` when the driver loads, runtime power management, nouveau off | Dynamic Boost on laptops, and the GPU can sleep when idle |
| BFQ for spinning hard drives, Wi-Fi power saving off | Desktop stays responsive during big copies; steadier Wi-Fi latency |
| **Niri with explicit sync** (`linux-drm-syncobj-v1`) | Without it, NVIDIA games running native Wayland under Niri were measured about 25% slower ([niri#4091](https://github.com/niri-wm/niri/issues/4091)). SaintOS builds Niri 26.04 with the pending upstream patch ([niri#3956](https://github.com/niri-wm/niri/pull/3956)) |

### `saintctl`, the SaintOS control tool

Click the mode in the top-right of the bar, or press `Super+P`, for a menu of everything below. From a terminal:

```bash
saintctl status                 # mode, power profile, scheduler, zram, NTSYNC, GameMode
saintctl mode omega             # or gaming, balanced, battery
saintctl sched list             # lavd, bpfland, flash, cosmos, rusty, p2dq
saintctl sched bpfland --save   # switch scheduler and keep it after reboot
saintctl sched off              # back to the kernel's own scheduler (EEVDF)
saintctl doctor                 # check the tweaks above and say how to fix what's off
saintctl why                    # why is it slow right now? the busy program, heat, wrong GPU, swap... (--watch: live)
```

More commands, each with its own `--help`:

| Command | What it does |
|---|---|
| `saintctl tweaks` | Tweak Center: every SaintOS tweak with a switch, what it does, and how well it's proven |
| `saintctl update`, `saintctl updates` | Update SaintOS and aerynOS packages, Flatpaks and firmware; pending updates (checked every 6 hours, shown in Waybar). SaintOS's own packages come from a channel on GitHub (`update channel stable\|testing\|off`, `update status`) and never go backwards: see [docs/UPDATES.md](docs/UPDATES.md) |
| `saintctl rollback` | Go back to an earlier system state (undo an update) |
| `saintctl config` | Niri config safety net: every working version is kept; `undo`, `diff`, `history`. A config that breaks Niri is swapped for the last working one at login |
| `saintctl firewall` | The firewall (on by default): `allow localsend`, `kdeconnect`, `sunshine`, `ssh` or `lan`, `deny`, `listening` |
| `saintctl bg CMD` | Run a build or encode so it only uses CPU your game leaves idle (`saintctl bg make -j16`) |
| `saintctl mouse raw on` | Raw mouse aim: no pointer acceleration (touchpads keep theirs) |
| `saintctl audio headset-hq on` | Bluetooth headphones stay in music quality when a game or Discord opens a mic |
| `saintctl gpu` | Two-GPU laptops: is the discrete GPU asleep, what holds it awake, is Dynamic Boost running (a bar icon shows while it's awake). Never wakes the GPU to check |
| `saintctl io` | Disk schedulers: NVMe disks use Kyber, which keeps a game's reads quick while something else writes; `io tune` measures the schedulers on your drive and keeps the best |
| `saintctl clean` | Free disk space: old system states, the package cache, unused Flatpak runtimes, shader caches of uninstalled games, old logs. Shows what goes and asks first |
| `saintctl battery` | Laptop battery health, a charge limit (`limit 80`), and Battery mode by itself when unplugged (`auto off` to stop it). Unplugged: the laptop screen at 60 Hz and games capped at 60 FPS |
| `saintctl replay` | Instant replay: `on` keeps the last minute in memory, `Super+Alt+R` saves it to ~/Videos/Replays |
| `saintctl session` | Desktop or couch mode: switch now (`switch couch`, `switch desktop`) or pick what starts at login (`default couch`) |
| `saintctl rice` | Rice packs: `export` your look and setup to one file, `show` / `import` someone else's, `undo` |
| `saintctl sanctuary` | Sanctuary: quiet and bare for ranked games and streams (Super+Shift+S) |
| `saintctl rgb` | RGB lights in the theme's colors through OpenRGB (`saintctl rgb install` once) |
| `saintctl shaders` | Shader warm-up: Steam compiles game shaders on every core at idle priority; `night on` lets it run overnight |
| `saintctl guard` | Performance guard: measure the system once, re-measure after each update, offer a rollback if it got slower |
| `saintctl kernel` | List kernels, install the speed kernel (saintos), lts or gaming, pick which one boots |
| `saintctl game`, `saintctl tune` | Per-game profiles; benchmark the CPU schedulers in a game and keep the winner |
| `saintctl omega` | Omega mode status, and the opt-in VM mitigation switch |
| `saintctl divine` | Divine mode: Omega plus a GPU overclock tuned on your own NVIDIA GPU (`tune`, `reset`) |
| `saintctl proton`, `saintctl protondb`, `saintctl launch-options` | GE-Proton and Proton-CachyOS; a game's ProtonDB rating; Steam launch options for every game at once |
| `saintctl vrr`, `saintctl nightlight`, `saintctl audio`, `saintctl controller` | Variable refresh rate; warmer screen at night; sound output and the Proton crackle fix; controllers and battery levels |
| `saintctl apps`, `saintctl devpack` | Popular apps from Flathub (`apps install emulators` adds Dolphin, PCSX2, RPCS3, Cemu, Ryujinx, Azahar and more, plus Steam ROM Manager); developer tools (containers, distrobox, editors, lazygit, GitHub CLI) |
| `saintctl ai` | Local AI: installs Ollama's official release for your user (checked against its SHA-256), running on the NVIDIA GPU; `pull MODEL`, `update`, `remove` |
| `saintctl hwcheck` | Will this machine work? Graphics, Wi-Fi, sound, touchpad, camera, battery, sleep, disks, BitLocker, missing firmware, devices with no driver, and a READY / NOT READY verdict. Run it from the live USB before installing ([docs/SWITCHING.md](docs/SWITCHING.md)) |
| `saintctl windows` | Windows still on the disk: open it read-only in Files (BitLocker asks for the recovery key), list the games in its Steam libraries, and copy them into SaintOS's Steam library so they don't download again |
| `saintctl theme`, `saintctl build` | Switch themes; remix SaintOS into your own ISO |

| Mode | Power profile | CPU scheduler |
|---|---|---|
| Divine | performance | as Omega, plus the tuned GPU overclock in games |
| Omega | performance | `scx_flash`, performance (or the game's own) |
| Gaming | performance | `scx_flash`, performance |
| Balanced | balanced | kernel EEVDF |
| Battery | power-saver | `scx_lavd`, powersave |

Click the mode button on the bar for a dropdown of the modes; right-click it (or Super+P) for every SaintOS option.

Steam launch options: `saint-game %command%` adds GameMode (and so Gaming mode) plus the MangoHud overlay; `SAINT_NO_HUD=1 saint-game %command%` skips the overlay. `Right Shift+F12` hides the overlay, `Left Shift+F1` cycles the FPS limit.

Per game (launch options or `saintctl game`): `SAINT_FPS_CAP=162` caps the frame rate in the least-laggy place for each kind of game (with VRR, a few below the refresh rate); `SAINT_SMOOTH_MOTION=1` turns on NVIDIA's driver frame generation (RTX 40/50, never together with a game's own DLSS Frame Generation); `SAINT_DLSS_FG=1` marks a game that uses DLSS Frame Generation so low-latency mode doesn't fight it.

### Omega mode, game profiles and auto-tune

Omega is Gaming mode with everything else pushed out of the way:

- Background services get a quarter of their usual CPU and disk share while Omega is on, and update checks wait
- Notifications are held (do not disturb)
- Games start with Proton's low-latency DXVK and VKD3D (`SAINT_LOWLATENCY`): less input lag, a few percent fewer frames

**Divine** is Omega plus a GPU overclock found on your own card (NVIDIA, plugged in). Laptops can't raise the GPU's power limit, but they can raise its clocks: the GPU then runs faster at the same power and heat, a few percent to about 10% in GPU-heavy games depending on the chip. `saintctl divine tune`, then play a demanding game for about 20 minutes: every 90 seconds the core clock goes up 50 MHz (to +300 at most), then memory 200 MHz at a time (to +1000). A GPU error in the kernel log, or the game crashing just after a step, backs that one off; what's kept is a step below the highest that ran clean, and a game that ends early hands on to the next one. The overclock is on only while a game runs and the charger is in. It goes back to stock after a driver update until you tune again, and lowers itself a step if errors show up later. The CPU side is Omega's: laptop CPUs like the i7-13620H are locked.

Each game can have a profile, kept in `~/.config/saintos/games/<id>.conf`. The ID is the Steam app ID, or the program's name for other games. A profile can hold any `SAINT_` switch from `saint-game --help`. It can also set `MODE=omega`, a CPU scheduler (`SCHED=lavd`) and extra environment variables (`ENV="A=1 B=2"`). Steam launch options win over the profile, and the profile wins over `~/.config/saintos/game.conf`.

```bash
saintctl game list                              # your Steam games, and which have a profile
saintctl game set 1245620 SCHED=lavd FPS_CAP=141 MODE=omega
saintctl tune 1245620                           # find the best scheduler for this game
saintctl tune --window 20 --rounds 2 -- ./game  # same for a non-Steam game
```

`saintctl tune` starts the game, waits out the warm-up, then plays each scheduler (flash, lavd, bpfland and the kernel's EEVDF) in rotating turns while MangoHud logs frame times. It ranks them by 1% lows and keeps a winner only if it beats EEVDF by more than the run-to-run noise. Keep the game in a steady scene while it runs.

`saintctl omega vm-mitigations on` skips the CPU-bug mitigations that only guard virtual machines from each other and from the host (`mitigations=auto,no_guest_host,no_guest_guest`). The ones that protect your own programs and the kernel stay on, so it costs nothing unless you run VMs you don't trust. The measured FPS gain is about zero, so it's opt-in. It takes effect at the next boot, and the live session refuses it.

### Cathedral light

Stained Glass follows the light outside, six times a day. At dawn the window glows rose and violet; in the morning the light is soft and pale gold; by day it is the gold and ruby you know; in the golden hour before sunset the glass blazes gold; at dusk the light turns amber and falls long across the floor; at night the glass goes dim and blue under the moon. The wallpaper, the window borders, the bar, notifications, the launcher, the terminal's accents and the lock screen all change together.

Each change fades in steps over half an hour, a quarter of the way every 10 minutes, so the light moves like a real window's instead of switching. The in-between wallpapers are blended on your PC (ImageMagick) and kept for two days. With awww as the wallpaper program, each step also glides over a few seconds.

Sunrise and sunset are worked out on your PC, with no internet and no location service: from the city of your time zone, or a place you set.

```bash
saintctl theme light                         # today's sunrise and sunset, the light now and next
saintctl theme light preview golden          # see one now (dawn, morning, day, golden, dusk or night)
saintctl theme light fade off                # change at once instead of in steps
saintctl theme light set --lat 41.88 --lon -87.63   # your own location, more exact than the time zone's city
saintctl theme light off                     # keep the daylight colors
```

Your own themes can do it too: add `light-dawn.conf`, `light-dusk.conf` or `light-night.conf` next to `theme.conf`, with only the colors (and `WALLPAPER=`) that change.

### Sanctuary

One key, **Super+Shift+S**, for a ranked match or a stream: Omega mode (performance, do not disturb, background services throttled), the bar gone, Steam's shader compiling paused and the theme and lights holding still. Press it again and everything comes back as it was: your mode, the bar, the paused work, the light outside.

### RGB in the theme's colors

```bash
saintctl rgb install   # OpenRGB from Flathub and its device rules (asks for your password once)
```

After that, keyboard, mouse, RAM, fan and GPU lights take the theme's accent color, and follow Cathedral light: rose at dawn, gold by day, amber at dusk, moonlight blue at night. What lights up depends on OpenRGB's device support (most desktop RGB, some laptop keyboards). OpenRGB's device rules are checked before they are installed: nothing in them may run a program.

### Stained glass that moves

New windows grow in quickly with a brief glint of colored light through panes of glass in the theme's colors, clearing from the middle outward; closing ones shrink a little and fade with the glass showing through. Both are eased and short (240 ms open, 170 ms close), so a window never seems to hang (Niri custom shaders, `saintctl theme glass off` for Niri's own). The boot splash fills the rose window with light as the system boots.

### Seasons

Stained Glass changes through the year: frost on the glass in winter, a blossoming branch's shadow and drifting petals in spring, leaves in autumn; summer is the plain window. Every season has all six lights. South of the equator the seasons flip. `saintctl theme season` shows it, `saintctl theme season preview spring` tries one, `saintctl theme season off` keeps the plain window.

### Rice packs

```bash
saintctl rice export my-rice          # ~/my-rice.saintrice: theme, wallpapers, Niri, Waybar, Alacritty, MangoHud
saintctl rice show their.saintrice    # what's inside, and every command its configs would run
saintctl rice import their.saintrice  # the look first; then it asks before using any of their configs
saintctl rice undo                    # everything back as it was
```

A pack is checked before anything is unpacked: plain files with known names only, no links, nothing outside its folders, real pictures, and theme values without characters a config could misread. Your monitor layout, your location and the files SaintOS generates never go into a pack, and export points out lines that name your home folder.

### The lock screen and the fetch

The lock screen fades in smoothly over your desktop with the rose window fully lit above the clock (a still picture: nothing on the lock screen ticks or steps). Below it: the light outside and your battery. `fastfetch` (or `neofetch`) shows the rose window as pixel art in your theme's colors, with your session and the light.

### Couch mode

SaintOS can start as a console instead of a desktop: Gjallarhorn's couch mode full screen, driven with a controller, with Steam, Epic, GOG and emulator games in one place. Underneath it is still Niri, with its own config: no bar, every window full size, your monitors, VRR, keyboard and touchpad settings carried over from the desktop, and Gjallarhorn started again if it ever closes.

```bash
saintctl session switch couch     # now, without logging out (or Super+Ctrl+G, or the Super+P menu)
saintctl session default couch    # start in couch mode at every login
saintctl session default desktop  # back to the desktop at login
```

From couch mode, **Switch to desktop** in Gjallarhorn's menu (or Super+Ctrl+G) goes back. The live ISO's boot menu has a **couch mode** entry; on an installed system, add `saintos.session=couch` to an entry's kernel command line in the boot menu (press `e`) for one couch boot. Your own couch settings go in `~/.config/saintos/couch.kdl`. If you set up a locked login, couch mode opens locked too.

### Shader warm-up

Steam downloads the list of shaders each game uses and compiles them before you play, so they don't stutter in the game. By default it does that on one thread. SaintOS gives it every thread (at most one per 2 GB of RAM) and runs those workers at idle priority, CPU and disk: they only use time nothing else wants, so they never slow a game or your work. On NVIDIA, the driver deletes compiled shaders once its cache passes about 1 GB, so they compile again mid-game; SaintOS raises that to 10 GB and turns the cleanup off.

```bash
saintctl shaders            # what's set, what's compiling now, the biggest shader caches
saintctl shaders night on   # at 03:30 on AC power, start Steam so it updates games and compiles shaders overnight
saintctl shaders off        # back to Steam's defaults
```

Steam's own switch is Settings > Downloads > Shader Pre-Caching, which has to be on (it is by default).

### Performance guard

Updates sometimes make a system slower: a kernel scheduler change, a driver regression, clocks that stop boosting. Performance guard notices.

```bash
saintctl guard baseline   # measure now and keep it as the reference (about a minute, on AC power)
saintctl guard            # the reference and the last check
saintctl guard check      # measure again now and compare
```

It measures, three times each: CPU speed on one core and on all cores (a fixed compression job), how long a woken thread waits while the CPU is busy (what kernel and scheduler changes move), and GPU frame times (average FPS and 1% lows of vkcube on the game GPU, through `saint-game`). Every measurement runs in Gaming mode, on AC power, with no game open.

`saintctl update` offers to take the reference before its first update. After an update makes a new system state, the first login after the next reboot runs a check by itself. If anything got slower by more than its run-to-run noise, a notification says what dropped and which packages changed (kernel, drivers and Mesa first). It offers **Roll back** (to the state from before the update, with `saintctl rollback`), **Details** or **Keep** (makes this the new reference). Nothing is rolled back without you.

It catches real regressions: a slower kernel or driver, a broken GPU path, clocks stuck low. A 1-2% change in one particular game is below what a one-minute test can see; `saintctl tune` measures inside a game.

### Safe by default

- **Firewall:** an nftables firewall drops connections nobody asked for. Things on your own network that games need stay allowed (Steam Remote Play and game transfers, mDNS); `saintctl firewall allow` opens LocalSend, KDE Connect, Sunshine, SSH or the whole LAN, only to your own network. VMs and containers on this PC keep working. Your own rules go in `/etc/saintos/firewall-custom.nft`.
- **Niri config history:** see Keys below.
- **Laptops:** unplugging switches to Battery mode and plugging in goes back to the mode you had (a mode you pick yourself is kept). `saintctl battery limit 80` stops charging at 80% on laptops whose firmware allows it, which roughly doubles the battery's useful life. Copies to USB sticks and SD cards get a small write cache of their own, so unplugging or shutting down never waits minutes for a copy that looked finished; system-wide, at most 1 GiB of unwritten data piles up instead of a fifth of RAM. `saintctl doctor` checks that NVIDIA keeps game memory over sleep and can power the GPU off. NVIDIA Dynamic Boost (more power for the GPU when the CPU doesn't need it) runs in Gaming and Omega mode on mains power.

### The speed kernel

`saintctl kernel install saintos` adds `linux-saintos`: aerynOS's `linux-stable` (same version, patches and config) built with Clang ThinLTO for x86-64-v3. Any Intel CPU since Haswell (2013) and any AMD CPU since Zen 1 can run it, and the installer checks yours first. The matching NVIDIA modules come with it. Pick it in the boot menu, or make it the default with `saintctl kernel default saintos` (it stays the default through updates). Because of ThinLTO, the panic screen shows the kernel log instead of a QR code. AutoFDO profiling is built in but has no profile yet: one has to be recorded on real hardware.

Measured so far only in a VM (7 rounds booting the two kernels alternately, `vmtest/ab-compare.py`): first use of fresh memory about 18% faster, memory copies a little faster, CPU throughput, program start and typical timer wake-ups the same. Worst-case timer wake-ups while idle came out worse in 6 of 7 rounds, which the VM's noise can't settle. That's why it stays opt-in. To try it on your machine: `saintctl guard baseline` on the stock kernel, then `saintctl kernel install saintos`, `saintctl kernel default saintos`, restart, and `saintctl guard check`; `saintctl kernel default stable` goes back.

## Keys

| Keys | Action |
|---|---|
| `Super+Return` or `Super+T` | Terminal (Alacritty) |
| `Super+Space` or `Super+D` | App launcher (walker) |
| `Super+B` / `Super+E` / `Super+G` | Firefox / files / Steam |
| `Super+Shift+G` | Gjallarhorn, every game in one library (couch mode for controllers) |
| `Super+Shift+S` | Sanctuary: Omega mode, no bar, notifications held, shader compiling paused (again to leave) |
| `Super+Ctrl+G` | Couch mode: switch the whole session to Gjallarhorn full screen (again to come back) |
| `Super+Alt+R` | Instant replay: save the last minute (after `saintctl replay on`) |
| `Super+P` | SaintOS menu: modes, theme, tweaks, updates |
| `Super+N` | Notification center |
| `Super+Alt+L` | Lock the screen |
| `Super+O` | Overview of all workspaces |
| `Super+Shift+/` | Show all keys |
| `Super+Shift+E` | Log out |

All of Niri's default keys work too. The config lives in `~/.config/niri/config.kdl` and Niri reloads it when you save. Every version that works is kept, so a bad edit is one `saintctl config undo` away; if Niri won't start with it, SaintOS puts back the last working version at login and tells you.

## Build the ISO

On a Linux host with `moss` (built from [os-tools](https://github.com/AerynOS/os-tools)), `systemd-nspawn`, `xorriso`, `squashfs` and `dosfstools`:

```bash
cd aerynos
sudo env PATH="$PATH" STONE_CACHE=/var/cache/stones ./build-iso.sh -y -c zstd3 -r unstable
```

The ISO (about 3.6 GB, UEFI only), its package list and sha256 land in `aerynos/out/`. [`aerynos/pkglist`](aerynos/pkglist) lists the packages, [`aerynos/post-install.sh`](aerynos/post-install.sh) runs inside the image (branding, live user, services), and [`aerynos/rootfs/`](aerynos/rootfs) holds the SaintOS files. They ship as the `moss` package `saintos-desktop` ([`aerynos/package/`](aerynos/package)) from a repository inside the image, so they survive `moss` updates.

## Try it

Boot the ISO in a VM or write it to a USB stick. The live session logs in as `live` (no password) straight into Niri.

Coming from Windows? [docs/SWITCHING.md](docs/SWITCHING.md) walks through it: the hardware check from the live USB, BitLocker and Fast Startup, dual boot or not, and where each of your Windows apps went.

To install, open **Install SaintOS** from the launcher or the `Super+P` menu, or run `sudo saint-install`. It either erases the disk you pick or installs into its free space next to Windows or another Linux, and sets up UEFI boot with systemd-boot (an ESP plus an XBOOTLDR `/boot`, the aerynOS layout), XFS, ext4 or btrfs, your user, and either the lock screen or a text login. Erasing a disk and installing next to a Windows 11 layout have both been tested in a VM (Windows' partitions came through byte for byte); neither on real hardware yet.

Known issues:

- The live user has no password, so don't lock the screen in the live session: there is nothing to unlock it with.
- After updating from an older ISO, the boot entries of earlier system states still say "aerynOS" (new ones say SaintOS) until `saintctl clean` removes those states.
- Tool updates need a public SaintOS package repository, which doesn't exist yet. Until then, new SaintOS tools arrive with a new ISO.
- aerynOS's `systemd-loop@…sr0.service` fails on the live CD (harmless).

## Roadmap

- [x] Installer (`saint-install`)
- [x] SaintOS tools, branding and configs as a `moss` package (`saintos-desktop`)
- [ ] Public SaintOS package repository, so the tools update without a new ISO
- [ ] Test on real hardware: Intel + NVIDIA laptop, AMD and Intel Arc desktops
- [x] Variable refresh rate for games (`saintctl vrr`)
- [x] Couch mode: boot or switch into Gjallarhorn full screen (`saintctl session`)
- [x] Omega mode, game profiles, scheduler auto-tune
- [x] Speed kernel (ThinLTO, x86-64-v3); next: an AutoFDO profile recorded on real hardware
- [x] Niri with explicit sync for NVIDIA
- [x] Performance guard: a speed check after every update, with rollback
- [x] Gjallarhorn, the game launcher, built in
- [x] New SaintOS artwork (Stained Glass)
- [x] Cathedral light: Stained Glass follows sunrise and sunset
- [x] Sanctuary mode, RGB in the theme's colors, a rose-window lock screen, rose-window fetch art
- [x] Stained-glass window animations, a boot splash that fills with light, seasons, rice packs
- [x] Shader warm-up: Steam compiles shaders on every core at idle priority, NVIDIA keeps them

## Earlier: Dust Devil OS (openSUSE Tumbleweed)

SaintOS started as **Dust Devil OS**, the same desktop on openSUSE Tumbleweed built with KIWI. That build is kept in [`kiwi/`](kiwi) and [`build.sh`](build.sh), and on the [`tumbleweed`](https://github.com/KaeghanG/saintos/tree/tumbleweed) branch (v0.2). It is no longer developed.

## Credits

Built on [aerynOS](https://aerynos.com). `aerynos/build-iso.sh` is derived from aerynOS [img-tests](https://github.com/AerynOS/img-tests) (MPL-2.0). The default Niri config is adapted from [niri](https://github.com/niri-wm/niri)'s own default config (GPL-3.0-or-later). The wallpapers, emblems and boot splash are generated by scripts in [`assets/`](assets) and [`aerynos/tools/`](aerynos/tools).

SaintOS is not affiliated with or endorsed by the aerynOS project.
