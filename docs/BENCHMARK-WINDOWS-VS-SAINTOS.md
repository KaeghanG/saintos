# Windows vs SaintOS: how to measure it

**Status (2026-12-23): nothing has been measured yet.** The only SaintOS numbers are VM tests of two kernels
(aerynOS's `linux-stable` against the SaintOS speed kernel, every other SaintOS tweak on in both;
[aerynos/vmtest/results](../aerynos/vmtest/results/)). They include no game FPS, no Windows numbers and no plain-aerynOS
numbers. This page covers how to get them on the laptop. **Step 1 can only be done before Windows is wiped.**

## Keep these the same in every run

- On the charger, laptop cooled down (5 minutes idle) before each game, same room.
- 2560x1440, fullscreen, the same preset and DLSS mode, V-Sync and in-game frame caps off, frame generation off.
- Settings that keep the game **below about 140 FPS on Windows**. Near the panel's 165 Hz the two systems present
  frames differently, so the numbers stop being comparable.
- The same game build: `buildid` in `steamapps/appmanifest_<id>.acf`. Steam may update a game between the two runs.
- One run means the same 60-second route or scene, started the same way. Do one warm-up run first (shaders compile),
  then 3 measured runs, and write down the median. A difference under about 3% is a tie, because hand-played runs
  don't repeat any closer than that.

## Step 1: Windows baseline (before the wipe)

- Quit Ollama (a loaded model holds about 23 GB of RAM and 7 GB of VRAM), Discord, NordVPN, Wallpaper Engine,
  Lossless Scaling and browsers. Task Manager's GPU tab should show nothing else on the NVIDIA GPU.
- Power plan: High performance (already set). In the laptop's Control Center (Thunderobot), write down the
  performance and fan mode and keep it for every run. SaintOS has no control for this vendor's modes, so also run
  one game in the Control Center's default mode. That shows how much of any Windows lead comes from the mode alone.
- Write down the Windows build, the NVIDIA driver version (621.24 at last check), HAGS (off since 2026-11-29) and Game Mode (on).
- Frame-time tool: nothing installed now can log frame times (HWiNFO64 and the NVIDIA overlay only show them).
  Install CapFrameX or Intel PresentMon and capture 60 s per run. Use the percentile "1% low" (P1), which is what
  MangoHud reports.
- **Copy the CSVs and your notes off the laptop** (USB stick or cloud) before installing SaintOS.

None of the installed Steam games has a built-in benchmark mode. Street Fighter 6's benchmark is a separate download
and is capped at 60 FPS. Use fixed, repeatable scenes:

| Game | API | Repeatable 60 s run | Notes |
|---|---|---|---|
| Warframe | DX12 | the same walk through one relay, or Simulacrum with the same spawns | uncapped; runs under Proton |
| Call of Duty: Black Ops III | DX11 | a campaign mission from its start | set the frame-rate limit to unlimited |
| THE FINALS | DX12 (UE5) | the same lap of the Practice Range | anti-cheat: check `saintctl protondb 2073850` first |
| Deadlock | DX11 | the same path in a bot or sandbox match | update pending on Windows; low settings make it a CPU test |
| ELDEN RING | DX12 | the same ride from one Site of Grace | locked at 60 FPS: compare 1% lows and hitches only |

DARK SOULS II and III, Sekiro, Nightreign and the fighting games (SF6, UNI2, Fatal Fury) are locked at 60 FPS, so
they only show stutter. Apex Legends has blocked Linux since late 2024, so it can't be compared.

## Step 2: SaintOS with the tweaks on (how you'll play)

- Same games and settings. Use one Proton for every SaintOS run (Valve's Proton; write down the version). GE-Proton
  or Proton-CachyOS can be extra rows later.
- `uname -r` should end in `.stable`: aerynOS's own kernel, which SaintOS uses by default.
- If `/sys/firmware/acpi/platform_profile` exists, write down its value. It's the closest thing to the vendor mode.
- Steam launch options: `saint-game %command%`. While the game runs, SaintOS switches to Gaming mode: performance
  power profile, `scx_flash`, background services throttled, Wi-Fi power saving off, NVIDIA Dynamic Boost on AC.
  saint-game also puts the game on the NVIDIA GPU and turns on NVAPI (DLSS, Reflex).
- Logging: add these two lines to `~/.config/MangoHud/MangoHud.conf`:

  ```
  output_folder=/home/YOU/bench
  log_duration=60
  ```

  Press **Left Shift+F2** at the start of the route; logging stops after 60 s. Each log is a frame-time CSV, with
  average FPS and "1% Min FPS" in its summary. Hide the overlay with Right Shift+F12 during runs. It costs a little
  FPS, and logging keeps running while it's hidden.

## Step 3: SaintOS with the tweaks off (close to plain aerynOS)

SaintOS has no single "plain aerynOS" switch. The kernel already is aerynOS's (the speed kernel is opt-in), and
the run-time tweaks can be turned off for one session:

1. `saintctl mode balanced`: balanced power profile, the kernel's EEVDF scheduler, nvidia-powerd stopped.
2. `saintctl sched lavd auto`: plain aerynOS starts `scx_lavd` at boot and SaintOS doesn't. This lasts until reboot.
3. Launch options **without** saint-game, so GameMode doesn't switch to Gaming mode, but still on the NVIDIA GPU
   with DLSS, as in Step 2. If `saintctl launch-options apply` set saint-game, replace it for this run:

   ```
   __NV_PRIME_RENDER_OFFLOAD=1 __VK_LAYER_NV_optimus=NVIDIA_only __GLX_VENDOR_LIBRARY_NAME=nvidia PROTON_ENABLE_NVAPI=1 PROTON_NO_NTSYNC=1 mangohud %command%
   ```

   `PROTON_NO_NTSYNC=1` turns off NTSYNC, which SaintOS loads and opens to you at boot.
4. Optional, until reboot: put back the kernel defaults that SaintOS changes for memory, CPU and disk:

   ```
   sudo sysctl -w vm.swappiness=60 vm.page-cluster=3 vm.watermark_boost_factor=15000 vm.watermark_scale_factor=10 vm.dirty_ratio=20 vm.dirty_background_ratio=10 kernel.split_lock_mitigate=1 kernel.nmi_watchdog=1
   echo madvise | sudo tee /sys/kernel/mm/transparent_hugepage/defrag
   saintctl io scheduler none    # this one is saved: put it back after with saintctl io scheduler kyber
   ```

   With 64 GB of RAM and nothing downloading, expect no change from these. They matter when a download runs or RAM
   is nearly full.
5. Afterwards: reboot, `saintctl io scheduler kyber`, and restore the launch options.

What this can't separate:

- **The desktop.** Plain aerynOS comes with GNOME, KDE Plasma or COSMIC, not Niri, and SaintOS's Niri has an
  explicit-sync patch for NVIDIA. Compositor differences aren't part of this test.
- **Boot-time files**, which stay on: zram, MGLRU, the NVIDIA module options, 10 GB shader caches, systemd-oomd,
  NetworkManager's Wi-Fi setting and BBR. The shader cache size only matters after weeks of play anyway.
- So "off" means aerynOS's kernel with SaintOS's run-time gaming switches off. If on and off land within about 3%,
  the tweaks don't move FPS in that game. They may still help with stutter during downloads or under memory pressure.

Optional extra rows: Omega mode (low-latency DXVK and VKD3D, a few percent fewer FPS for less input lag); Divine
after `saintctl divine tune`; the speed kernel (`saintctl guard baseline`, `saintctl kernel install saintos`,
`saintctl kernel default saintos`, reboot, `saintctl guard check`); `saintctl tune <appid>`, which compares the CPU
schedulers inside one game by 1% lows, with a noise estimate.

## Results

Once: Windows build, NVIDIA driver (Windows / SaintOS), Proton version, Control Center mode, platform_profile,
`uname -r`, date.

| Game (build) | Settings | Windows avg / 1% low | SaintOS off avg / 1% low | SaintOS on avg / 1% low | On vs Windows | On vs off |
|---|---|---|---|---|---|---|
| Warframe | 1440p, ___, DLSS ___ | / | / | / | % / % | % / % |
| Black Ops III | | / | / | / | | |
| THE FINALS | | / | / | / | | |
| Deadlock (low, CPU test) | | / | / | / | | |
| ELDEN RING (60 cap) | | 60 / | 60 / | 60 / | | |

Difference = (SaintOS − Windows) / Windows × 100, for the average and the 1% low. Each cell is the median of 3 runs.

## What to expect (a guess until the table is filled in)

- **Against Windows:** on NVIDIA through Proton, DX11 games often come close to Windows, and DX12 games are often some
  percent behind. 1% lows can go either way.
- **Tweaks on vs off:** the parts most likely to change FPS are the performance power profile, Dynamic Boost (if the
  firmware lets nvidia-powerd work on Linux) and the scheduler in CPU-bound scenes. Most of the rest (memory, disk,
  network, Wi-Fi) targets stutter and lag under background load, so it won't show in a clean benchmark.
