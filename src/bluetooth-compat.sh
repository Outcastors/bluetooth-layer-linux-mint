#!/bin/bash
# Bluetooth Compat v3 — Linux Mint 21.3 + CSR clone dongle (0a12:0001)
# Mint 21.3 ko samjho: Ubuntu 22.04 base, Cinnamon, kernel 5.15, BlueZ 5.64,
# Blueman tray, PulseAudio. Dongle ko samjho: fake CSR, boot pe timeout
# (Opcode 0x1003), replug-after-boot pe chalta hai, Kali ke naye kernel pe
# chalta hai. Compatibility ka matlab: Mint ko rakho, sirf kernel ko HWE 6.5
# pe le jao (Mint ka official raasta) + layer + autoconnect daemon.
# Usage:
#   sudo ./bluetooth-compat.sh --make-compatible   (EK button, sab kuch)
#   ./bluetooth-compat.sh --check
#   ./bluetooth-compat.sh --list-devices           (scan karke naam list)
#   ./bluetooth-compat.sh --connect MAC "Name"     (click-autoconnect core)
VERSION="3.0.0"
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
log(){ echo -e "${CYAN}[*]${NC} $*"; }; ok(){ echo -e "${GREEN}[OK]${NC} $*"; }
warn(){ echo -e "${YELLOW}[!]${NC} $*"; }; fail(){ echo -e "${RED}[X]${NC} $*"; }
HERE="$(dirname "$(readlink -f "$0")")"
is_root(){ [ "$(id -u)" -eq 0 ]; }
need_root(){ is_root || { fail "sudo se chalao: sudo $0 $*"; exit 1; }; }
controller_ok(){ bluetoothctl show 2>/dev/null | grep -q '^Controller '; }
REAL_USER="${SUDO_USER:-$USER}"
REAL_HOME="$(getent passwd "$REAL_USER" | cut -d: -f6)"; [ -n "$REAL_HOME" ] || REAL_HOME="$HOME"

diagnose(){
  echo "========== Bluetooth Compat v$VERSION — Diagnose =========="
  echo "Mint/Kernel: $(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"') | kernel $(uname -r)"
  echo "BlueZ: $(bluetoothd --version 2>/dev/null || /usr/lib/bluetooth/bluetoothd --version 2>/dev/null || echo unknown)"
  lsusb 2>/dev/null | grep -i -E '0a12|bluetooth' || echo "(dongle lsusb me nahi)"
  rfkill list 2>/dev/null | head -4
  bluetoothctl show 2>&1 | head -6
  dmesg 2>/dev/null | grep -i bluetooth | tail -8
  echo "Watchdog: $(systemctl is-active bluetooth-doctor 2>/dev/null) | Autoconnect autostart: $(ls "$REAL_HOME/.config/autostart/bluetooth-autoconnect.desktop" 2>/dev/null && echo yes || echo no)"
  controller_ok && ok "Controller LIVE" || fail "No controller — Make Compatible dabao, phir REBOOT"
  if [ "$(uname -r | cut -d. -f1-2)" = "5.15" ]; then warn "Kernel 5.15 pe ho — yehi dongle se incompatible hai. Make Compatible HWE 6.5 lagayega."; fi
}

install_autoconnect(){
  log "Autoconnect daemon install (click kiya device hamesha reconnect hoga)..."
  cp "$HERE/bluetooth-autoconnect.py" /usr/local/bin/bluetooth-autoconnect.py
  chmod +x /usr/local/bin/bluetooth-autoconnect.py
  mkdir -p "$REAL_HOME/.config/autostart" "$REAL_HOME/.config/bluetooth-doctor"
  cat > "$REAL_HOME/.config/autostart/bluetooth-autoconnect.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Bluetooth Autoconnect
Comment=Trusted Bluetooth devices ko automatically reconnect karo
Exec=/usr/bin/python3 /usr/local/bin/bluetooth-autoconnect.py
Terminal=false
X-GNOME-Autostart-enabled=true
EOF
  chown -R "$REAL_USER" "$REAL_HOME/.config/autostart" "$REAL_HOME/.config/bluetooth-doctor" 2>/dev/null || true
  ok "Autoconnect login pe khud start hoga."
}

make_compatible(){
  need_root "$@"
  echo "========== MAKE COMPATIBLE — Mint 21.3 + CSR dongle =========="
  NO_KERNEL=0; [ "${2:-}" = "--no-kernel" ] && NO_KERNEL=1
  echo "Step 1: Layer (BlueZ config + udev + GRUB + watchdog)"
  bash "$HERE/bluetooth-doctor-v2.sh" --install-layer || warn "Layer step me kuch fail — aage badh raha hoon"
  echo "Step 2: Autoconnect daemon"
  install_autoconnect
  echo "Step 3: Kernel compatibility"
  if [ "$NO_KERNEL" = "1" ]; then
    ok "Kernel upgrade SKIP — tum 5.15 pe hi rahoge, jaisa tumne kaha."
  elif [ "$(uname -r | cut -d. -f1-2)" = "5.15" ]; then
    apt-get update -qq
    DEBIAN_FRONTEND=noninteractive apt-get install -y linux-generic-hwe-22.04 linux-firmware \
      && ok "HWE kernel 6.5 install ho gaya" || fail "HWE install fail — internet check karo, phir dobara chalao"
  else
    ok "Kernel pehle se naya hai ($(uname -r)) — HWE ki zaroorat nahi"
  fi
  echo "=============================================================="
  ok "COMPATIBLE SETUP READY. Ab REBOOT karo — bina reboot naya kernel nahi lagega."
  echo "Reboot ke baad: app kholo, device ke NAAM pe click karo — pair+trust+connect"
  echo "automatic hoga, aur wo device hamesha ke liye autoconnect list me chala jayega."
}

list_devices(){
  controller_ok || { fail "No controller — pehle Make Compatible + reboot"; exit 1; }
  bluetoothctl power on >/dev/null 2>&1
  log "Paired devices:"; bluetoothctl paired-devices 2>/dev/null || bluetoothctl devices Paired 2>&1
  log "Scanning 12s... (device pairing mode me rakho)"
  bluetoothctl scan on >/dev/null 2>&1 & sleep 12; kill $! 2>/dev/null; bluetoothctl scan off >/dev/null 2>&1
  log "Sab devices:"; bluetoothctl devices 2>&1
}

case "${1:-}" in
  --check) diagnose;;
  --make-compatible) make_compatible "$@";;
  --make-compatible-no-kernel) make_compatible --make-compatible --no-kernel;;
  --install-autoconnect) need_root "$@"; install_autoconnect;;
  --list-devices) list_devices;;
  --connect) shift; python3 "$HERE/bluetooth-autoconnect.py" --connect "$@";;
  --force-controller) need_root "$@"; bash "$HERE/bluetooth-doctor-v2.sh" --force-controller;;
  --version) echo "Bluetooth Compat v$VERSION";;
  --help|-h) echo "Usage: $0 [--check|--make-compatible|--list-devices|--connect MAC Name|--force-controller]";;
  *) echo "Unknown: $1 — $0 --help dekho"; exit 1;;
esac
