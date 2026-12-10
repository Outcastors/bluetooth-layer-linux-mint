#!/bin/bash
# Bluetooth Layer v4 — Wine-jaisi external layer, Mint Settings use hi nahi hoga.
# Nayi evidence (10 Dec): dmesg me "Failed to suspend the device for our
# Barrot 8041a02 receive-issue workaround" — matlab kernel ka force-suspend
# workaround fail ho raha hai. Hamari purani autosuspend=0 setting isko
# rok sakti hai. Isliye v4 ek AUTO-TRIAL engine hai: khud 3 strategies
# try karta hai, jo kaam kare wahi persist kar deta hai. User ko tod nahi
# dhundna, bas app me Bluetooth ON dabana hai.
#   S1 Clean slate: saari autosuspend tweaks hatao, default btusb, replug
#   S2 No-suspend:  btusb enable_autosuspend=0 reset=1, replug
#   S3 HWE kernel:  6.5 install + reboot, phir S1 (Kali wala raasta)
# Usage:
#   sudo ./bluetooth-layer.sh --install     (layer + autoconnect + autostart)
#   sudo ./bluetooth-layer.sh --on          (auto-trial karke Bluetooth ON)
#   ./bluetooth-layer.sh --off
#   ./bluetooth-layer.sh --status
#   sudo ./bluetooth-layer.sh --kernel      (S3: HWE 6.5, reboot chahiye)
VERSION="4.6.0"
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
log(){ echo -e "${CYAN}[*]${NC} $*"; }; ok(){ echo -e "${GREEN}[OK]${NC} $*"; }
warn(){ echo -e "${YELLOW}[!]${NC} $*"; }; fail(){ echo -e "${RED}[X]${NC} $*"; }
HERE="$(dirname "$(readlink -f "$0")")"
STATE=/etc/bluetooth-layer.conf
is_root(){ [ "$(id -u)" -eq 0 ]; }
need_root(){ is_root || { fail "sudo se chalao: sudo $0 $*"; exit 1; }; }
controller_ok(){ bluetoothctl show 2>/dev/null | grep -q '^Controller '; }
powered_ok(){ bluetoothctl show 2>/dev/null | grep -qi 'Powered: yes'; }

soft_replug(){
  for dev in /sys/bus/usb/devices/*; do
    if [ -f "$dev/idVendor" ] && [ "$(cat "$dev/idVendor" 2>/dev/null)" = "0a12" ] && [ "$(cat "$dev/idProduct" 2>/dev/null)" = "0001" ]; then
      echo 0 > "$dev/authorized" 2>/dev/null; sleep 2
      echo 1 > "$dev/authorized" 2>/dev/null; sleep 4; return 0
    fi
  done; return 1
}

try_power(){
  rfkill unblock bluetooth 2>/dev/null; rfkill unblock all 2>/dev/null
  systemctl restart bluetooth 2>/dev/null; sleep 2
  hciconfig hci0 up 2>/dev/null
  bluetoothctl power on 2>/dev/null; sleep 2
  controller_ok
}

strategy_s1(){
  log "S1 Clean slate — purani autosuspend tweaks hata raha hoon..."
  rm -f /etc/modprobe.d/btusb.conf /etc/udev/rules.d/99-csr-bluetooth.rules
  if [ -f /etc/default/grub ] && grep -q 'usbcore.autosuspend' /etc/default/grub; then
    sed -i 's/ usbcore.autosuspend=-1//g; s/ btusb.enable_autosuspend=0//g' /etc/default/grub
    update-grub 2>/dev/null || true; log "GRUB se autosuspend params hataye (reboot pe poora asar)"
  fi
  udevadm control --reload-rules 2>/dev/null || true
  modprobe -r btusb 2>/dev/null; sleep 2; modprobe btusb 2>/dev/null; sleep 3
  soft_replug
  try_power
}

strategy_s2(){
  log "S2 No-suspend mode — btusb enable_autosuspend=0 reset=1..."
  printf 'options btusb enable_autosuspend=0 reset=1\n' > /etc/modprobe.d/btusb.conf
  modprobe -r btusb 2>/dev/null; sleep 2
  modprobe btusb enable_autosuspend=0 reset=1 2>/dev/null; sleep 3
  soft_replug
  try_power
}

bluetooth_on(){
  need_root "$@"
  if controller_ok && powered_ok; then ok "Bluetooth pehle se ON hai."; return 0; fi
  log "Bluetooth ON — auto-trial engine shuru (kernel $(uname -r))"
  if strategy_s1; then
    echo "strategy=S1" > "$STATE"; ok "S1 kaam kar gaya — controller LIVE, Bluetooth ON."
    bluetoothctl power on; return 0
  fi
  warn "S1 fail — S2 try kar raha hoon..."
  if strategy_s2; then
    echo "strategy=S2" > "$STATE"; ok "S2 kaam kar gaya — controller LIVE, Bluetooth ON."
    bluetoothctl power on; return 0
  fi
  fail "S1+S2 dono fail is kernel ($(uname -r)) pe."
  echo "Ab raaste hain: menu me 6) Patched Driver (5.15 pe hi), ya naya dongle."
  echo "Kernel upgrade tumne mana kiya hai, isliye wo nahi hoga."
  return 1
}

install_layer(){
  need_root "$@"
  echo "========== Bluetooth Layer v$VERSION Install =========="
  bash "$HERE/bluetooth-compat.sh" --make-compatible-no-kernel || warn "compat step me kuch fail"
  # v4 correction: make-compatible ke GRUB autosuspend params wapas hatao,
  # kyunki Barrot force-suspend workaround ko suspend chahiye hota hai.
  if [ -f /etc/default/grub ] && grep -q 'usbcore.autosuspend' /etc/default/grub; then
    sed -i 's/ usbcore.autosuspend=-1//g; s/ btusb.enable_autosuspend=0//g' /etc/default/grub
    update-grub 2>/dev/null || true; log "GRUB autosuspend params hataye (v4 correction)"
  fi
  rm -f /etc/udev/rules.d/99-csr-bluetooth.rules
  cp "$HERE/bluetooth-layer.sh" /usr/local/bin/bluetooth-layer.sh; chmod +x /usr/local/bin/bluetooth-layer.sh
  ok "Layer install ho gaya. REBOOT karo, phir app me Bluetooth ON dabao."
  echo "Mint/GNOME Settings me jaane ki zaroorat nahi — toggle is app me hai."
}


menu(){
  while true; do
    echo ""
    echo "===== Bluetooth Layer v$VERSION (terminal mode) ====="
    echo "Kernel: $(uname -r)"
    controller_ok && echo "Status: Controller LIVE" || echo "Status: NO CONTROLLER (pehle Install, phir reboot)"
    echo " 1) Install Layer (kernel 5.15 hi rahega)  [sudo, phir REBOOT]"
    echo " 2) Bluetooth ON karo       [sudo, auto-trial S1/S2]"
    echo " 3) Bluetooth OFF"
    echo " 4) Status / Diagnose"
    echo " 5) Devices list + naam se connect"
    echo " 6) Patched Driver build (5.15 ke liye)  [sudo]"
    echo " 7) Reboot PC"
    echo " 8) Exit"
    echo -n "Choice [1-8]: "; read -r c
    case "$c" in
      1) sudo "$0" --install;;
      2) sudo "$0" --on;;
      3) "$0" --off;;
      4) "$0" --status;;
      5) bash "$HERE/bluetooth-compat.sh" --list-devices
         echo -n "Device ka MAC daalo connect ke liye (ya Enter skip): "; read -r mac
         [ -n "$mac" ] && python3 "$HERE/bluetooth-autoconnect.py" --connect "$mac";;
      6) sudo bash "$HERE/build-csr-patched-driver.sh";;
      7) sudo reboot;;
      8) exit 0;;
      *) echo "Galat choice";;
    esac
  done
}

case "${1:-}" in
  --install) install_layer "$@";;
  --on) bluetooth_on "$@";;
  --off) bluetoothctl power off 2>/dev/null; echo "Bluetooth OFF";;
  --status)
    echo "Kernel: $(uname -r) | Desktop: ${XDG_CURRENT_DESKTOP:-unknown}"
    bluetoothctl show 2>&1 | head -8
    controller_ok && echo "STATUS: Controller LIVE" || echo "STATUS: No controller"
    powered_ok && echo "POWER: ON" || echo "POWER: OFF"
    [ -f "$STATE" ] && cat "$STATE";;
  --kernel) need_root "$@"; apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y linux-generic-hwe-22.04 linux-firmware && ok "HWE install — REBOOT karo";;
  --menu|"") menu;;
  --version) echo "Bluetooth Layer v$VERSION";;
  --help|-h) echo "Usage: $0 [--install|--on|--off|--status|--kernel|--menu]";;
  *) echo "Unknown: $1"; exit 1;;
esac
