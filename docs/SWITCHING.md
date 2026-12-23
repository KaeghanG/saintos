# Switching from Windows to SaintOS

A checklist from "thinking about it" to "Windows is gone", built around a gaming laptop (Intel 13th gen, RTX 50
with Optimus) but true for most machines. Every step can be undone until the one that erases Windows.

## 1. Find out whether your machine works, before installing anything

Write the SaintOS ISO to a USB stick, boot it (the boot menu key is usually F12, F11 or Esc), and from the SaintOS
menu (`Super+P`) pick **Hardware check first**. Or, in a terminal:

```
saintctl hwcheck --save ~/hwcheck.txt
```

It checks graphics (both GPUs and the NVIDIA driver), the screen, Wi-Fi, Bluetooth, sound, the touchpad, the
camera, battery and charge limit, brightness, sleep, the disks (Windows, BitLocker, free space), missing firmware
and devices with no driver, and ends with **READY**, **READY WITH NOTES** or **NOT READY**. `--suspend` also
puts the machine to sleep for 20 seconds and checks that the GPU and network come back.

The live session forgets everything at shutdown, so copy `~/hwcheck.txt` to another USB stick if you want to keep it.
While you're there, try what matters to you: plug in headphones, change the brightness, close the lid, open Steam
and play something small.

## 2. Before changing anything: Windows' safety nets

1. **BitLocker recovery key.** Windows 11 often encrypts the drive by itself ("Device encryption"). Turning
   Secure Boot off or changing the storage mode makes Windows ask for the 48-digit recovery key at the next boot.
   Get it first: <https://aka.ms/myrecoverykey> (your Microsoft account), or in Windows run
   `manage-bde -protectors -get C:` as administrator. Write it on paper or keep it on your phone.
2. **Back up what you can't lose:** documents, photos, game saves that aren't in Steam Cloud, emulator saves and
   configs, browser data (sign in to Firefox Sync or export bookmarks), and SSH keys. An external drive, or cloud
   storage.
3. **Turn off Fast Startup** (Control Panel > Power Options > Choose what the power buttons do > untick
   "Turn on fast startup"), or as administrator: `powercfg /h off`. With it on, Windows doesn't really shut down:
   its drive stays locked, and Linux can only open it read-only.

## 3. BIOS settings

- **Secure Boot: off.** SaintOS's boot loader and NVIDIA driver aren't signed yet. (BitLocker key first: step 2.)
  Dual boot: some Windows games' anti-cheat refuses to start without Secure Boot (Battlefield 6, Valorant); for
  those, switch it back on before starting Windows, and off again for SaintOS.
- **Storage mode (Intel VMD / RST / RAID):** leave it as it is. SaintOS supports Intel VMD, and `hwcheck` shows
  the disk if it works. Only if it shows no disk: switch to AHCI, after telling Windows (boot Windows in Safe Mode
  once after the switch, or it won't start).
- **Boot from USB:** usually allowed already; otherwise enable it, or use the one-time boot menu key.

## 4. Choose: next to Windows, or Windows gone

**Next to Windows (dual boot)** while you get used to it. In Windows, Disk Management > right-click C: >
Shrink Volume, and leave at least 100 GB free (more for games). Then in SaintOS's installer choose
**Use free space**: it keeps Windows, reuses its EFI partition (nothing there is formatted) and adds Windows to
SaintOS's boot menu. SaintOS can read and write your Windows drive from Nautilus (with Fast Startup off).
To start Windows, pick **Windows Boot Manager** in the boot menu (it shows for 3 seconds at every start), or from
SaintOS run `saintctl windows restart` (or **Restart into Windows** in the SaintOS menu, Super+P): it restarts into
Windows once, and the start after that is SaintOS again.
*Status: tested in a virtual machine against a Windows 11 disk layout (Windows' partitions and boot files come
through byte for byte, Windows shows in the boot menu, restarting into it works), not yet on real hardware. Have
the backup from step 2.*

**Windows gone:** choose **Erase disk**. Everything on that disk is deleted: the backup from step 2 is all
that's left of Windows.

Either way the installer asks for a disk, a filesystem (XFS is the default; btrfs if you want snapshots),
your name and password, and whether to start at the lock screen or a text login.

## 5. After the first boot

```
saintctl update            # everything up to date (SaintOS, aerynOS, Flatpak apps, firmware)
saintctl hwcheck           # the same check, now on the installed system
saintctl battery limit 80  # laptops: keep the battery healthy when plugged in most of the time
```

## Your Windows apps, on SaintOS

| On Windows | On SaintOS |
|---|---|
| Steam | Installed. Windows games run through Proton (Steam > Settings > Compatibility > enable for all titles). Check a game first: `saintctl protondb "game name"` gives its ProtonDB rating and anti-cheat status. Games whose anti-cheat blocks Linux (Valorant, for one) don't run: check yours at <https://areweanticheatyet.com>. Kept Windows next to SaintOS? `saintctl windows games` lists the games in your Windows Steam library and `saintctl windows copy` brings them over without downloading them again (Steam only checks the files). |
| Game performance tools | Omega, Gaming, Balanced and Battery modes in the bar's dropdown; Divine mode for a GPU overclock tuned on your own card; `saintctl tune` to find the fastest CPU scheduler for each game, MangoHud; Performance guard after every update. |
| Discord | `saintctl apps install discord` (or `vesktop` for better screen sharing with sound). |
| Emulators | `saintctl apps install emulators`: Dolphin, PCSX2, RPCS3, DuckStation, PPSSPP, Cemu, Ryujinx, Azahar, melonDS, mGBA, Flycast, xemu, and Steam ROM Manager to add the games to Steam. Bring your own games, BIOS files and keys, from your Windows backup: they go in each emulator's folder under `~/.var/app/`. |
| Epic, GOG, Amazon games | `saintctl apps install heroic` |
| Other Windows programs | `saintctl apps install bottles` (Wine, one bottle per program), or a Windows virtual machine in Boxes. |
| Ollama (local AI) | `saintctl ai install`: Ollama's official release, running on the NVIDIA GPU. Then `saintctl ai pull qwen3:8b`. Chat window: `saintctl apps install alpaca`. Your models from Windows can be copied into `~/.ollama/models`. |
| WSL (Ubuntu) | Not needed: you're on Linux. For an Ubuntu environment anyway: `saintctl devpack install distrobox`, then `distrobox create --name ubuntu --image ubuntu:24.04`. |
| Rocky Linux 9 VM (VirtualBox) | `saintctl apps install boxes`, then install Rocky from its ISO (quicker than converting the VirtualBox disk). Labs on SELinux, LVM, GRUB and firewalld need a full VM like this; package and shell practice also works in `distrobox create --name rocky --image rockylinux:9`. |
| VS Code, Git | `saintctl devpack install vscodium neovim lazygit github` (git is built in). |
| OBS | `saintctl apps install obs`; for game clips, `saintctl replay` keeps the last minutes ready to save. |
| Spotify, Obsidian | `saintctl apps install spotify obsidian` |
| Printing | Not set up out of the box yet: `sudo moss pkg add cups cups-filters`, then `sudo systemctl enable --now cups`. |

## Not ready yet (honest list)

- Tested in virtual machines only so far: the first real-hardware install is still to come.
- Secure Boot isn't supported.
- Installing next to Windows is tested in a virtual machine (a Windows 11 disk layout), not yet on a real disk.
- An external screen on a port wired to the NVIDIA GPU (on many gaming laptops, the HDMI port) hasn't been
  tested; ports on the Intel side work like the built-in screen. `saintctl hwcheck` lists every port it sees.
- aerynOS, the base, is alpha software: updates can still break things, which is what `saintctl rollback` and
  Performance guard are for.
