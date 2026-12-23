# SaintOS live ISO (aerynOS-based prototype)

**SaintOS** is the same Niri gaming and dev desktop as the earlier Tumbleweed build ("Dust Devil OS"),
rebuilt on [aerynOS](https://aerynos.com) (alpha, rolling, `moss` packages). Name, ID and version live in
`branding.conf`.

**Status (2026-12-21):** builds, and boots in VirtualBox (UEFI) straight into Niri. Checked in the running
live system: the sysctls, NTSYNC access, zram, MGLRU, THP defrag, the services, and `saintctl` mode switching
(Gaming = `scx_flash`, Battery = `scx_lavd`, Balanced = kernel EEVDF) through `scx_loader` with no password
prompt. `saint-install` installs to an empty disk and the installed system boots with the splash, the lock
screen and the desktop. Not tested yet: real hardware, NVIDIA, Steam and games, installing next to Windows.

## Build

On a Linux host with `moss` (built from [os-tools](https://github.com/AerynOS/os-tools)), `systemd-nspawn`,
`xorriso`, `squashfs`, `dosfstools`:

```bash
sudo env PATH="$PATH" STONE_CACHE=/var/cache/stones ./build-iso.sh -y -c zstd3 -r unstable
```

The ISO, its package list and sha256 land in `out/`. Only one build runs at a time
(`/run/lock/<id>-iso.lock`), and the work folder is unmounted before anything in it is deleted. To build a test ISO
while a long package build holds that lock, give the second build its own of everything:

```bash
sudo env PATH="$PATH" ISO_LOCK=/run/lock/saintos-iso-test.lock BROOT=/var/cache/saintos/broot-2 OUTPUT=saintos-test-x86_64 \
    ./build-iso.sh -y -c zstd3 -r unstable -t /var/tmp/saintos-test
```

The work folder peaks near 25 GB (the whole system uncompressed); the finished ISO is about 4.3 GB.

SaintOS's own package builds (`recipes/`) take long, so the ISO build doesn't redo them. Build them once, in
this order, and every later ISO picks them up from `/var/cache/saintos/extra-stones`:

```bash
sudo env PATH="$PATH" ./package/build-recipe.sh niri                                    # ~1 h
sudo env PATH="$PATH" ./package/build-recipe.sh linux-saintos                           # hours
sudo env PATH="$PATH" ./package/build-recipe.sh nvidia-open-gpu-kernel-modules-saintos  # needs linux-saintos
sudo env PATH="$PATH" ./package/build-recipe.sh gjallarhorn  # ~10 min
sudo env PATH="$PATH" ./package/build-recipe.sh elephant     # ~15 min
sudo env PATH="$PATH" ./package/build-recipe.sh os-info      # a minute: "SaintOS" on the boot menu
```

They build against the same aerynOS channel as the image, in boulder's build root from `package/build-package.sh`.
Gjallarhorn builds from the GitHub commit pinned in `recipes/gjallarhorn/COMMIT`, or from another commit
(`GJALLARHORN_COMMIT`), a checkout (`GJALLARHORN_SRC`, uncommitted changes included) or a source tarball; its
build downloads Electron and the npm packages. The packages listed in
`pkglist-saintos` (Gjallarhorn) go into the image. Builds of packages the image has anyway (niri, os-info)
replace aerynOS's, as the image's repository outranks aerynOS's; the speed kernel and its modules only sit in the image's
repository until someone runs `saintctl kernel install saintos`.

| File | What it is |
|---|---|
| `build-iso.sh` | UEFI live ISO builder, derived from aerynOS [img-tests](https://github.com/AerynOS/img-tests) `desktop/img.sh` (MPL-2.0) |
| `pkglist` | Packages, one per line (names checked with `moss pkg info`) |
| `post-install.sh` | Runs inside the image: branding, live user, services |
| `rootfs/` | The SaintOS files (configs, `saintctl`, `saint-install`, themes, splash) |
| `package/` | Turns `rootfs/` into the `saintos-desktop` moss package, served from a repository inside the image; `build-recipe.sh` builds the recipes below into it |
| `pkglist-saintos` | SaintOS's own builds that go into the image (when built) |
| `recipes/` | SaintOS's own packages: Gjallarhorn, elephant (walker's backend, rebuilt whole), Niri with explicit sync, the speed kernel `linux-saintos` and its NVIDIA modules. The last two are written by `prepare.sh` from aerynOS's recipe at the commit in `recipes/AERYNOS_COMMIT` |
| `tools/` | Generator for the boot splash (`make-splash.py`, from the Stained Glass emblem; the theme art itself comes from `assets/make-theme-art.py`) |
| `branding.conf` | Name, ID, version and ISO label |

## Design decisions

- **`linux-stable` by default, the speed kernel opt-in.** `nvidia-graphics-driver` pulls in the stable-kernel
  NVIDIA modules, and aerynOS's `linux-gaming` has the same scheduler config (it only adds handheld patches).
  `linux-saintos` is `linux-stable` with Clang ThinLTO and `-march=x86-64-v3`. It isn't the default because
  older CPUs can't boot it and measured gains from either change are small (a few percent at most). ThinLTO
  with BTF switches Rust off in Kconfig; sched_ext needs BTF, and Rust's only user in this config is the panic
  QR code. An AutoFDO profile needs branch records (Intel LBR, AMD BRS) from real hardware, so that comes later.
- **Niri with explicit sync.** NVIDIA's driver needs `linux-drm-syncobj-v1` for native Wayland games to run at
  full speed. Upstream Niri doesn't have it yet; `recipes/niri` is aerynOS's recipe plus pull request #3956,
  ported to the 26.04 release (only imports and the handler registration changed). The local repository's
  priority keeps this Niri installed over aerynOS's, until it's rebuilt for a newer Niri.
- **elephant built in one piece.** aerynOS's repository has the elephant program at 2.22.0 but its provider
  plugins at 2.22.1, built by a newer Go; elephant refuses to load those, so walker's calculator, clipboard
  history, emoji, files and web search quietly stop working. `recipes/elephant` is aerynOS's recipe with the
  release raised, so the program and every plugin come from one build. Drop it once aerynOS republishes.
- **Config lives in `/etc`.** A moss state switch rebuilds `/usr` from package data, so the overlay is applied
  after the build's state rollback, and everything with an `/etc` location goes there.
- **No sched_ext scheduler at boot.** aerynOS starts `scx_lavd --autopower`; 2026 tests on Intel hybrid laptops
  caught lavd putting game threads on E-cores. Gaming mode (and GameMode, while a game runs) uses `scx_flash`
  in performance mode, the best-measured option for CPU-bound games.
- **NVIDIA:** NVIDIA's own `DynamicPowerManagement` default, memory zeroing left on, `nvidia-powerd` started when
  the driver binds (laptop Dynamic Boost), `nvidia-persistenced` off.
- **Boot splash as an extra initrd.** aerynOS's kernel initrd already has Plymouth's two-step engine, so the
  theme and `plymouthd.conf` ship as `/usr/lib/kernel/initrd.d/60-saintos-theme.initrd`, which moss adds to
  every boot entry; no initrd rebuild. Its name must not contain "splash": it lands on the kernel command line,
  and Plymouth only checks the first place a word appears there.
- **Installer layout = aerynOS's.** ESP at `/efi`, XBOOTLDR (type `BC13C2FF-59E6-4262-A352-B275FD6F7172`) at
  `/boot`, where moss puts kernels and boot entries.

## Known issues

- aerynOS's `systemd-loop@…sr0.service` fails on the live CD (cosmetic).
- moss titles boot entries from `/usr/lib/os-info.json`; SaintOS's `os-info` build (`recipes/os-info`) says SaintOS,
  but entries of system states from before it keep "aerynOS" until those states are removed.
- `saintos-desktop` lives in a repository inside the image, so tool updates need a new ISO until there's a
  public SaintOS repository.
- VirtualBox's 3D graphics need GTK's cairo renderer and Alacritty's GLES2 renderer; SaintOS sets both only on
  the VM graphics drivers (`vmwgfx`, `vboxvideo`).
