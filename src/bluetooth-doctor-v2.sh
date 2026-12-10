#!/bin/bash
# Bluetooth Doctor v2 — "Layer" for Linux Mint 21.3 + CSR clone dongle 0a12:0001
# v1 se kya alag hai (aur v1 kyun fail hua):
#  * v1 ne btusb autosuspend=0 laga diya tha. Galti thi: is clone ko bulk-RX
#    chalu karne ke liye EK BAAR suspend hona hi padta hai (kernel ka
#    force-suspend workaround). Autosuspend pehle se band karne se wo
#    workaround kabhi chalta hi nahi. v2 me wo option HATA diya gaya hai.
#  * v1 sirf ek baar fix karke chhod deta tha. v2 ek LAYER install karta hai:
#    boot params + udev + BlueZ config + watchdog service jo har 10s check
#    karke controller gayab hote hi software-replug karta hai.
#  * v1 me "plug after boot" trick nahi thi — ye dongle boot time pe aksar
#    timeout karta hai (Opcode 0x1003, -110) par PC chalu hone ke BAAD
#    lagane/replug karne pe chal jata hai. v2 ye replug software se karta hai.
#  * v2 me do pakke raaste bhi hain: HWE kernel 6.5, aur patched btusb driver
#    builder (5.15 ke liye, Swyter patch).
# Usage: sudo ./bluetooth-doctor-v2.sh --install-layer   (sab kuch ek baar me)
#        ./bluetooth-doctor-v2.sh --check
#        sudo ./bluetooth-doctor-v2.sh --force-controller
#        ./bluetooth-doctor-v2.sh --pair
#        sudo ./bluetooth-doctor-v2.sh --kernel-hwe
#        sudo ./bluetooth-doctor-v2.sh --patched-driver
VERSION="2.0.0"
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
log(){ echo -e "${CYAN}[*]${NC} $*"; }; ok(){ echo -e "${GREEN}[OK]${NC} $*"; }
warn(){ echo -e "${YELLOW}[!]${NC} $*"; }; fail(){ echo -e "${RED}[X]${NC} $*"; }
HERE="$(dirname "$(readlink -f "$0")")"
USBRESET="$HERE/usbreset"; [ -x "$USBRESET" ] || USBRESET="/usr/local/bin/usbreset"
WATCHDOG="$HERE/bluetooth-watchdog.sh"; [ -x "$WATCHDOG" ] || WATCHDOG="/usr/local/bin/bluetooth-watchdog.sh"
is_root(){ [ "$(id -u)" -eq 0 ]; }
need_root(){ is_root || { fail "sudo se chalao: sudo $0 $*"; exit 1; }; }
controller_ok(){ bluetoothctl show 2>/dev/null | grep -q '^Controller '; }

diagnose(){
  echo "========== Bluetooth Doctor v$VERSION — Diagnose =========="
  echo "Kernel: $(uname -r) | OS: $(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"')"
  lsusb 2>/dev/null | grep -i -E '0a12|bluetooth' || lsusb 2>/dev/null | head
  echo "--- rfkill ---"; rfkill list 2>/dev/null || echo "(rfkill missing)"
  echo "--- bluetooth service ---"; systemctl is-active bluetooth 2>/dev/null; systemctl is-enabled bluetooth 2>/dev/null
  echo "--- controller ---"; bluetoothctl show 2>&1 | head -8; bluetoothctl list 2>&1
  echo "--- dmesg bluetooth (last 20) ---"; dmesg 2>/dev/null | grep -i bluetooth | tail -20
  echo "--- timeout check (0x1003 = boot-time fail, replug-after-boot se theek hota hai) ---"
  if dmesg 2>/dev/null | grep -qi '0x1003.*timeout\|Opcode 0x1003 failed'; then warn "0x1003 timeout mila — dongle boot pe fail hua, replug-after-boot wala case hai."; fi
  echo "--- layer installed? ---"
  ls -l /etc/udev/rules.d/99-csr-bluetooth.rules /etc/systemd/system/bluetooth-doctor.service /usr/local/bin/bluetooth-watchdog.sh 2>&1
  systemctl is-active bluetooth-doctor 2>/dev/null | sed 's/^/  watchdog: /'
  grep GRUB_CMDLINE_LINUX_DEFAULT /etc/default/grub 2>/dev/null
  echo "=========================================================="
  controller_ok && ok "Controller LIVE hai." || fail "No controller — '--install-layer' phir '--force-controller' chalao, phir reboot."
}

# Software replug: authorized 0 -> 1 (USB power-cycle, bina haath lagaye)
soft_replug(){
  for dev in /sys/bus/usb/devices/*; do
    if [ -f "$dev/idVendor" ] && [ "$(cat "$dev/idVendor" 2>/dev/null)" = "0a12" ] && [ "$(cat "$dev/idProduct" 2>/dev/null)" = "0001" ]; then
      log "Software replug: $dev"
      echo 0 > "$dev/authorized" 2>/dev/null; sleep 2
      echo 1 > "$dev/authorized" 2>/dev/null; sleep 4
      return 0
    fi
  done
  warn "CSR dongle sysfs me nahi mila (lsusb me hai?)"
  return 1
}

force_controller(){
  need_root "$@"
  log "Force-controller sequence (3 attempts, har attempt alag tareeka)..."
  for attempt in 1 2 3; do
    log "Attempt $attempt/3..."
    rfkill unblock bluetooth; rfkill unblock all
    systemctl restart bluetooth; sleep 2
    if controller_ok; then ok "Attempt $attempt: service restart se controller aa gaya."; return 0; fi
    soft_replug
    systemctl restart bluetooth; sleep 2
    hciconfig hci0 up 2>/dev/null; bluetoothctl power on 2>/dev/null; sleep 2
    if controller_ok; then ok "Attempt $attempt: software-replug se controller aa gaya."; return 0; fi
    if [ -x "$USBRESET" ]; then "$USBRESET" 0a12:0001 2>/dev/null; sleep 3; systemctl restart bluetooth; sleep 2; fi
    if controller_ok; then ok "Attempt $attempt: usbreset se controller aa gaya."; return 0; fi
    modprobe -r btusb 2>/dev/null; sleep 2; modprobe btusb 2>/dev/null; sleep 3
    systemctl restart bluetooth; sleep 2; hciconfig hci0 up 2>/dev/null; bluetoothctl power on 2>/dev/null; sleep 2
    if controller_ok; then ok "Attempt $attempt: btusb reload se controller aa gaya."; return 0; fi
  done
  fail "3 attempts ke baad bhi no controller."
  echo "  Iska matlab kernel 5.15 ka stock btusb is clone ko nahi utha pa raha."
  echo "  Ab do raaste hain (app me buttons hain):"
  echo "    1) Kernel HWE 6.5 install + reboot  (sabse aasan, Kali jaisa kernel)"
  echo "    2) Patched driver build (5.15 ke liye, 10-25 min, reboot)"
  echo "  Aur ek sach: kuch CSR clones kabhi stable nahi hote — Home Assistant bhi"
  echo "  inko 'unrecoverable' kehta hai. Agar dono raaste fail hon to TP-Link UB500"
  echo "  (~₹800, RTL8761BU) lena hi aakhri pakka hal hai."
  return 1
}

install_layer(){
  need_root "$@"
  echo "========== Bluetooth Doctor v$VERSION — Layer Install =========="
  log "Step 1/7 — purani modprobe setting clean kar raha hoon (GRUB param se handle hoga)..."
  rm -f /etc/modprobe.d/btusb.conf
  log "Step 2/7 — Packages..."
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y bluez bluez-tools blueman pulseaudio-module-bluetooth rfkill usbutils || warn "kuch packages fail — aage badh raha hoon"
  log "Step 3/7 — BlueZ config (backup ke saath)..."
  [ -f /etc/bluetooth/main.conf ] && cp -n /etc/bluetooth/main.conf "/etc/bluetooth/main.conf.bak.$(date +%F)" 2>/dev/null
  python3 - <<'PYEOF'
import configparser
p="/etc/bluetooth/main.conf"; c=configparser.ConfigParser(); c.optionxform=str
try: c.read(p)
except Exception: pass
for s in ("General","Policy"):
    if s not in c: c.add_section(s)
for k,v in {"AutoEnable":"true","FastConnectable":"true","ControllerMode":"dual","DiscoverableTimeout":"0","PairableTimeout":"0","JustWorksRepairing":"always","Privacy":"off","Cache":"always"}.items(): c.set("General",k,v)
for k,v in {"AutoEnable":"true","ReconnectAttempts":"7","ReconnectIntervals":"1,2,4,8,16,32,64"}.items(): c.set("Policy",k,v)
with open(p,"w") as f: c.write(f, space_around_delimiters=False)
print("main.conf updated")
PYEOF
  BT_BIN=""; for b in /usr/lib/bluetooth/bluetoothd /usr/libexec/bluetooth/bluetoothd; do [ -x "$b" ] && BT_BIN="$b" && break; done
  if [ -n "$BT_BIN" ]; then mkdir -p /etc/systemd/system/bluetooth.service.d; printf '[Service]\nExecStart=\nExecStart=%s --experimental\n' "$BT_BIN" > /etc/systemd/system/bluetooth.service.d/override.conf; fi
  log "Step 4/7 — udev rule (CSR dongle: power on rakho, suspend ke BAAD wakeup)..."
  cat > /etc/udev/rules.d/99-csr-bluetooth.rules <<'EOF'
# CSR clone 0a12:0001 — kernel force-suspend workaround ke baad runtime-suspend forbid karta hai.
# Yahan sirf power/control=on rakhte hain; modprobe autosuspend=0 NAHI lagate (v1 ki galti).
ACTION=="add", SUBSYSTEM=="usb", ATTR{idVendor}=="0a12", ATTR{idProduct}=="0001", ATTR{power/control}="on"
EOF
  udevadm control --reload-rules 2>/dev/null; udevadm trigger --subsystem-match=usb --attr-match=idVendor=0a12 2>/dev/null || true
  log "Step 5/7 — GRUB boot params (USB autosuspend off at boot)..."
  if [ -f /etc/default/grub ] && ! grep -q 'usbcore.autosuspend=-1' /etc/default/grub; then
    cp -n /etc/default/grub /etc/default/grub.bak-doctor 2>/dev/null
    sed -i 's/^GRUB_CMDLINE_LINUX_DEFAULT="\([^"]*\)"/GRUB_CMDLINE_LINUX_DEFAULT="\1 usbcore.autosuspend=-1 btusb.enable_autosuspend=0"/' /etc/default/grub
    # Note: kernel cmdline param hai; kernel ka force-suspend workaround setup ke time explicit suspend karta hai, ye sirf uske baad autosuspend rokta hai.
    update-grub 2>/dev/null || grub-mkconfig -o /boot/grub/grub.cfg 2>/dev/null || warn "grub update fail — manually update-grub chalana"
    ok "GRUB updated (reboot ke baad lagega)."
  else log "GRUB params pehle se hain ya grub nahi mila — skip."; fi
  log "Step 6/7 — Watchdog layer install (systemd service)..."
  cp "$HERE/usbreset" /usr/local/bin/usbreset 2>/dev/null; chmod +x /usr/local/bin/usbreset 2>/dev/null || true
  cp "$HERE/bluetooth-watchdog.sh" /usr/local/bin/bluetooth-watchdog.sh; chmod +x /usr/local/bin/bluetooth-watchdog.sh
  cp "$HERE/bluetooth-doctor.service" /etc/systemd/system/bluetooth-doctor.service
  systemctl daemon-reload; systemctl enable bluetooth bluetooth-doctor 2>/dev/null
  log "Step 7/7 — Service restart + force-controller..."
  systemctl restart bluetooth; sleep 2
  force_controller || warn "Abhi controller nahi aaya — REBOOT karo, watchdog boot pe khud try karega."
  systemctl start bluetooth-doctor 2>/dev/null || true
  echo "=========================================================="
  ok "Layer install ho gaya. REBOOT zaroor karo (GRUB + udev + watchdog ke liye)."
  echo "Reboot ke baad: bluetoothctl show me Controller dikhna chahiye."
  echo "Agar reboot ke baad bhi no controller: app me 'Kernel 6.5' ya 'Patched Driver' dabao."
}

pair_wizard(){
  echo "========== Fast Pairing =========="
  controller_ok || { fail "Pehle controller chahiye — '--force-controller' chalao."; exit 1; }
  log "Device ko PAIRING MODE me daalo, phir Enter dabao."; read -r _
  bluetoothctl power on >/dev/null 2>&1; bluetoothctl agent on >/dev/null 2>&1; bluetoothctl default-agent >/dev/null 2>&1
  log "Scanning 15s..."; bluetoothctl scan on >/dev/null 2>&1 & sleep 15; kill $! 2>/dev/null; bluetoothctl scan off >/dev/null 2>&1
  bluetoothctl devices 2>&1; echo -n "MAC daalo (XX:XX:XX:XX:XX:XX): "; read -r MAC
  MAC=$(echo "$MAC" | tr 'a-f' 'A-F')
  bluetoothctl pair "$MAC"; bluetoothctl trust "$MAC"; bluetoothctl connect "$MAC"; sleep 2
  bluetoothctl info "$MAC" 2>&1 | grep -qi 'Connected: yes' && ok "CONNECTED — $MAC" || warn "Connect nahi hua — pairing mode me dobara daal ke retry karo."
}

kernel_hwe(){
  need_root "$@"
  echo "HWE kernel 6.5 install hoga (Mint 21.3 official, Kali jaisa naya kernel). [y/N]"; read -r a
  case "$a" in y|Y) ;; *) echo Cancelled; exit 0;; esac
  apt-get update -qq; DEBIAN_FRONTEND=noninteractive apt-get install -y linux-generic-hwe-22.04 linux-firmware
  ok "Install ho gaya — REBOOT karo, phir sudo $0 --install-layer"
}
patched_driver(){ need_root "$@"; bash "$HERE/build-csr-patched-driver.sh"; }

menu(){
  while true; do echo ""; echo "===== Bluetooth Doctor v$VERSION ====="; echo "Kernel: $(uname -r)"; controller_ok && echo "Status: Controller LIVE" || echo "Status: NO CONTROLLER"; echo " 1) Diagnose"; echo " 2) Install Layer (sab kuch) [sudo]"; echo " 3) Force Controller [sudo]"; echo " 4) Pair device"; echo " 5) Kernel 6.5 HWE [sudo]"; echo " 6) Patched driver build (5.15) [sudo]"; echo " 7) Watchdog status"; echo " 8) Exit"; echo -n "Choice: "; read -r c
  case "$c" in 1) diagnose;; 2) install_layer "$@";; 3) force_controller "$@";; 4) pair_wizard;; 5) kernel_hwe "$@";; 6) patched_driver "$@";; 7) systemctl status bluetooth-doctor --no-pager 2>&1 | head -20; tail -20 /var/log/bluetooth-doctor.log 2>/dev/null || echo "(koi log nahi)";;
  8) exit 0;; *) echo "Galat choice";; esac; done
}
case "${1:-}" in
  --check) diagnose;; --install-layer) install_layer "$@";; --force-controller) force_controller "$@";; --pair) pair_wizard;; --kernel-hwe) kernel_hwe "$@";; --patched-driver) patched_driver "$@";; --version) echo "Bluetooth Doctor v$VERSION";; --help|-h) echo "Usage: $0 [--check|--install-layer|--force-controller|--pair|--kernel-hwe|--patched-driver]";;
  "") menu "$@";; *) echo "Unknown: $1"; exit 1;;
esac
