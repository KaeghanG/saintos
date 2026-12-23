#!/bin/bash
# saintctl hwcheck against fake machines (a /sys and /proc built in the test folder, stand-in lspci, lsblk, journalctl,
# nvidia-smi...): a laptop like the one SaintOS targets (Intel + RTX 50 Optimus) that should be READY, and a broken one
# (nouveau, no sound, dead Wi-Fi card, Secure Boot on, BitLocker) that must be NOT READY with each problem named.
set -u
. "$(dirname "$0")/lib.sh"
H="$T/cmd-hwcheck"
copy_tool "$ROOTFS/usr/libexec/saintos/cmd/hwcheck" "$H" -e "s|/usr/libexec/saintos/lib.sh|$ROOTFS/usr/libexec/saintos/lib.sh|"

pci() {   # ROOT BUS VENDOR DEVICE CLASS [DRIVER]
    local d="$1/sys/bus/pci/devices/$2"
    mkdir -p "$d/power"; echo "$3" > "$d/vendor"; echo "$4" > "$d/device"; echo "$5" > "$d/class"; echo auto > "$d/power/control"
    [ -n "${6:-}" ] && ln -s "../../../bus/pci/drivers/$6" "$d/driver"
    return 0
}
machine() {   # ROOT good|broken
    local R="$1" S="$1/sys" P="$1/proc"
    mkdir -p "$S/class/dmi/id" "$S/firmware/efi/efivars" "$S/module" "$S/class/drm" "$S/class/net" "$S/class/bluetooth" \
        "$S/class/video4linux" "$S/class/power_supply" "$S/class/backlight" "$S/power" "$S/block" "$P/asound" "$P/bus/input" "$R/bin"
    echo "Example Corp" > "$S/class/dmi/id/sys_vendor"; echo "Gaming Laptop 15" > "$S/class/dmi/id/product_name"
    printf 'processor\t: 0\nmodel name\t: 13th Gen Intel(R) Core(TM) i7-13620H\nflags\t\t: fpu sse avx avx2 bmi1 bmi2 fma movbe f16c\nprocessor\t: 1\n' > "$P/cpuinfo"
    printf 'MemTotal:       65536000 kB\n' > "$P/meminfo"
    pci "$R" 0000:00:02.0 0x8086 0xa7a8 0x030000 i915
    mkdir -p "$S/class/drm/card1-eDP-1"; echo connected > "$S/class/drm/card1-eDP-1/status"; echo 2560x1440 > "$S/class/drm/card1-eDP-1/modes"
    mkdir -p "$S/class/drm/card1-HDMI-A-1"; echo disconnected > "$S/class/drm/card1-HDMI-A-1/status"
    mkdir -p "$S/class/power_supply/BAT0" "$S/class/power_supply/AC" "$S/class/power_supply/hidpp_battery_0"
    echo Battery > "$S/class/power_supply/BAT0/type"; echo 87 > "$S/class/power_supply/BAT0/capacity"; echo Discharging > "$S/class/power_supply/BAT0/status"
    echo 50000000 > "$S/class/power_supply/BAT0/energy_full"; echo 62000000 > "$S/class/power_supply/BAT0/energy_full_design"
    echo 100 > "$S/class/power_supply/BAT0/charge_control_end_threshold"
    echo Battery > "$S/class/power_supply/hidpp_battery_0/type"; echo Device > "$S/class/power_supply/hidpp_battery_0/scope"
    echo Mains > "$S/class/power_supply/AC/type"
    mkdir -p "$S/class/backlight/intel_backlight"
    printf 'I: Bus=0018\nN: Name="SYNA2BA6:00 06CB:CEF5 Touchpad"\n\nI: Bus=0011\nN: Name="AT Translated Set 2 keyboard"\n' > "$P/bus/input/devices"
    mkdir -p "$S/block/nvme0n1/device" "$S/block/nvme0n1/queue"; echo "WD Green SN350 2TB" > "$S/block/nvme0n1/device/model"; echo "[none] mq-deadline kyber" > "$S/block/nvme0n1/queue/scheduler"
    cat > "$R/bin/lspci" <<'EOF'
#!/bin/sh
case "$2" in
  0000:00:02.0) echo "00:02.0 VGA compatible controller: Intel Corporation Raptor Lake-P [UHD Graphics]" ;;
  0000:01:00.0) echo "01:00.0 VGA compatible controller: NVIDIA Corporation GB206M [GeForce RTX 5060 Max-Q / Mobile]" ;;
  0000:00:14.3) echo "00:14.3 Network controller: Intel Corporation Raptor Lake PCH CNVi WiFi" ;;
  0000:00:1f.3) echo "00:1f.3 Multimedia audio controller: Intel Corporation Raptor Lake-P/U/H cAVS" ;;
  0000:00:16.0) echo "00:16.0 Communication controller: Intel Corporation Raptor Lake CSME HECI" ;;
  0000:00:0e.0) echo "00:0e.0 RAID bus controller: Intel Corporation Volume Management Device NVMe RAID Controller" ;;
  "") echo "(full list)" ;;
esac
EOF
    printf '#!/bin/sh\nexit 0\n' > "$R/bin/curl"
    printf '#!/bin/sh\ncase "$*" in *is-active*switcheroo*) exit 0 ;; esac\nexit 0\n' > "$R/bin/systemctl"
    printf '#!/bin/sh\necho "NVIDIA GeForce RTX 5060 Laptop GPU, 8151 MiB, 115.00 W"\n' > "$R/bin/nvidia-smi"
    printf '#!/bin/sh\necho "Bus 003 Device 004: ID 13d3:56ff IMC Networks Integrated Camera"\n' > "$R/bin/lsusb"
    printf '#!/bin/sh\n[ "$1" = -n ] && shift\nexec "$@"\n' > "$R/bin/sudo"
    printf '#!/bin/sh\necho "Unpartitioned space /dev/$(basename $2): 400 GiB, 429496729600 bytes, 838860800 sectors"\n' > "$R/bin/sfdisk"
    if [ "$2" = good ]; then
        printf '\x06\x00\x00\x00\x00' > "$S/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
        pci "$R" 0000:01:00.0 0x10de 0x2d59 0x030000 nvidia
        mkdir -p "$S/module/nvidia"; echo 620.85.02 > "$S/module/nvidia/version"
        pci "$R" 0000:00:14.3 0x8086 0x51f1 0x028000 iwlwifi
        mkdir -p "$S/class/net/wlan0/device" "$S/class/net/wlan0/phy80211"; ln -s ../../../bus/pci/drivers/iwlwifi "$S/class/net/wlan0/device/driver"
        mkdir -p "$S/class/bluetooth/hci0"
        pci "$R" 0000:00:1f.3 0x8086 0x51ca 0x040100 sof-audio-pci-intel-tgl
        printf ' 0 [sofhdadsp      ]: sof-hda-dsp - sof-hda-dsp\n                      Example-Gaming Laptop 15\n' > "$P/asound/cards"
        mkdir -p "$S/class/video4linux/video0"; echo "Integrated Camera: Integrated C" > "$S/class/video4linux/video0/name"
        echo "[s2idle] deep" > "$S/power/mem_sleep"
        pci "$R" 0000:00:0e.0 0x8086 0x467f 0x010400 vmd
        pci "$R" 0000:00:16.0 0x8086 0x51e0 0x078000 mei_me
        cat > "$R/bin/lsblk" <<'EOF'
#!/bin/sh
cat <<'L'
NAME="nvme0n1" TYPE="disk" SIZE="2000398934016" FSTYPE="" PARTTYPENAME="" RM="0" TRAN="nvme" PKNAME=""
NAME="nvme0n1p1" TYPE="part" SIZE="104857600" FSTYPE="vfat" PARTTYPENAME="EFI System" RM="0" TRAN="" PKNAME="nvme0n1"
NAME="nvme0n1p2" TYPE="part" SIZE="16777216" FSTYPE="" PARTTYPENAME="Microsoft reserved" RM="0" TRAN="" PKNAME="nvme0n1"
NAME="nvme0n1p3" TYPE="part" SIZE="1500000000000" FSTYPE="ntfs" PARTTYPENAME="Microsoft basic data" RM="0" TRAN="" PKNAME="nvme0n1"
NAME="sda" TYPE="disk" SIZE="32000000000" FSTYPE="" PARTTYPENAME="" RM="1" TRAN="usb" PKNAME=""
NAME="sda1" TYPE="part" SIZE="32000000000" FSTYPE="ntfs" PARTTYPENAME="Microsoft basic data" RM="1" TRAN="" PKNAME="sda"
NAME="zram0" TYPE="disk" SIZE="8000000000" FSTYPE="" PARTTYPENAME="" RM="0" TRAN="" PKNAME=""
L
EOF
        printf '#!/bin/sh\nexit 0\n' > "$R/bin/journalctl"
    else
        printf '\x06\x00\x00\x00\x01' > "$S/firmware/efi/efivars/SecureBoot-8be4df61-93ca-11d2-aa0d-00e098032b8c"
        pci "$R" 0000:01:00.0 0x10de 0x2d59 0x030000 nouveau
        pci "$R" 0000:00:14.3 0x8086 0x51f1 0x028000
        pci "$R" 0000:00:1f.3 0x8086 0x51ca 0x040100
        : > "$P/asound/cards"
        echo "" > "$S/power/mem_sleep"
        cat > "$R/bin/lsblk" <<'EOF'
#!/bin/sh
cat <<'L'
NAME="nvme0n1" TYPE="disk" SIZE="2000398934016" FSTYPE="" PARTTYPENAME="" RM="0" TRAN="nvme" PKNAME=""
NAME="nvme0n1p3" TYPE="part" SIZE="1500000000000" FSTYPE="BitLocker" PARTTYPENAME="Microsoft basic data" RM="0" TRAN="" PKNAME="nvme0n1"
L
EOF
        printf '#!/bin/sh\necho "kernel: iwlwifi 0000:00:14.3: Direct firmware load for iwlwifi-gl-c0-fm-c0-98.ucode failed with error -2"\n' > "$R/bin/journalctl"
    fi
    chmod +x "$R"/bin/*
}
run() { SAINTOS_SYS="$1/sys" SAINTOS_PROC="$1/proc" PATH="$1/bin:$PATH" NIRI_SOCKET= "$H" "${@:2}"; }

echo "== a working laptop"
machine "$T/good" good
out="$(run "$T/good" --save "$T/good-report.txt" 2>&1)"; rc=$?; echo "$out" | sed 's/^/  | /'
ok good-ready '[ $rc = 0 ] && echo "$out" | grep -q "^READY"'
ok good-machine 'echo "$out" | grep -q "Example Corp Gaming Laptop 15"'
ok good-secureboot 'echo "$out" | grep -q "\[OK\]    Secure Boot is off"'
ok good-cpu 'echo "$out" | grep -q "i7-13620H, 2 threads: the speed kernel runs on it"'
ok good-mem 'echo "$out" | grep -q "\[OK\]    63 GB memory"'
ok good-nvidia 'echo "$out" | grep -q "RTX 5060 Max-Q / Mobile\]: NVIDIA driver 620.85.02" && echo "$out" | grep -q "nvidia-smi: NVIDIA GeForce RTX 5060 Laptop GPU"'
ok good-intel 'echo "$out" | grep -q "UHD Graphics\]: Intel graphics (i915)"'
ok good-optimus 'echo "$out" | grep -q "hybrid graphics (Optimus): the desktop on the built-in GPU" && echo "$out" | grep -q "NVIDIA GPU can sleep"'
ok good-screen 'echo "$out" | grep -q "eDP-1 connected, up to 2560x1440" && ! echo "$out" | grep -q HDMI'
ok good-wifi 'echo "$out" | grep -q "Wi-Fi wlan0 (iwlwifi)" && echo "$out" | grep -q "\[OK\]    Bluetooth" && echo "$out" | grep -q "\[OK\]    online"'
ok good-sound 'echo "$out" | grep -q "sound: sof-hda-dsp - sof-hda-dsp"'
ok good-input 'echo "$out" | grep -q "\[OK\]    touchpad" && echo "$out" | grep -q "\[OK\]    keyboard" && echo "$out" | grep -q "camera: Integrated Camera"'
ok good-battery 'echo "$out" | grep -q "battery BAT0: 87% Discharging, health 80%" && echo "$out" | grep -q "charge limit supported" && ! echo "$out" | grep -q hidpp'
ok good-backlight-sleep 'echo "$out" | grep -q "brightness control (intel_backlight)" && echo "$out" | grep -q "sleep: supported (\[s2idle\] deep)"'
ok good-vmd 'echo "$out" | grep -q "Intel VMD/RST storage mode: SaintOS supports it"'
ok good-disks 'echo "$out" | grep -q "nvme0n1: WD Green SN350 2TB, 2000 GB (internal)" && echo "$out" | grep -q "sda: disk, 32 GB (removable/USB)" && ! echo "$out" | grep -q zram0'
ok good-windows 'echo "$out" | grep -q "Windows found, not encrypted" && echo "$out" | grep -q "nvme0n1 has 429 GB free outside its partitions: room to install" && [ "$(echo "$out" | grep -c "GB free outside")" = 1 ]'
ok good-drivers 'echo "$out" | grep -q "no missing firmware" && echo "$out" | grep -q "every device that needs a driver has one"'
ok good-saved '[ -s "$T/good-report.txt" ] && grep -q "^READY" "$T/good-report.txt" && grep -q "== lspci -nnk" "$T/good-report.txt" && ! grep -q $'"'"'\033'"'"' "$T/good-report.txt"'

echo "== a machine that isn't ready"
machine "$T/bad" broken
out="$(run "$T/bad" 2>&1)"; rc=$?; echo "$out" | sed 's/^/  | /'
ok bad-not-ready '[ $rc != 0 ] && echo "$out" | grep -q "^NOT READY"'
ok bad-secureboot 'echo "$out" | grep -q "\[NO\]    Secure Boot is on"'
ok bad-nouveau 'echo "$out" | grep -q "\[NO\] .*running on nouveau"'
ok bad-wifi 'echo "$out" | grep -q "\[NO\]    the Wi-Fi card isn.t working: Intel Corporation Raptor Lake PCH CNVi WiFi (driver: none)"'
ok bad-sound 'echo "$out" | grep -q "\[NO\]    no sound card"'
ok bad-sleep 'echo "$out" | grep -q "\[NO\]    sleep isn.t supported"'
ok bad-bitlocker 'echo "$out" | grep -q "BitLocker: write down its recovery key BEFORE"'
ok bad-firmware 'echo "$out" | grep -q "missing firmware: Direct firmware load for iwlwifi-gl-c0-fm-c0-98.ucode failed"'
ok bad-unclaimed 'echo "$out" | grep -q "no driver: Intel Corporation Raptor Lake-P/U/H cAVS \[0000:00:1f.3\]"'
ok bad-no-optimus-claim '! echo "$out" | grep -q "hybrid graphics"'

echo "== no UEFI"
rm -rf "$T/bad/sys/firmware/efi"
out="$(run "$T/bad" 2>&1)"; ok legacy-bios 'echo "$out" | grep -q "legacy BIOS mode: SaintOS installs for UEFI only"'
out="$(run "$T/good" --help)"; ok help 'echo "$out" | grep -q "saintctl hwcheck --suspend"'
run "$T/good" --bogus >/dev/null 2>&1; ok bad-option '[ $? != 0 ]'

finish
