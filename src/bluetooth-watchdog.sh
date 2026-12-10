#!/bin/bash
# Bluetooth Doctor Watchdog — the "layer" that keeps Mint + Bluetooth alive.
# Installed as a systemd service by the v2 app (bluetooth-doctor.service).
# Every 10s: if `bluetoothctl show` says "No default controller", run the
# full recovery cycle. Logs to /var/log/bluetooth-doctor.log
# Run manually: sudo ./bluetooth-watchdog.sh --once   (one check only)
#               sudo ./bluetooth-watchdog.sh          (loop forever)
LOG=/var/log/bluetooth-doctor.log
BIN_DIR="$(dirname "$(readlink -f "$0")")"
# usbreset lives next to this script, or in /usr/local/bin
USBRESET="$BIN_DIR/usbreset"
[ -x "$USBRESET" ] || USBRESET="/usr/local/bin/usbreset"
[ -x "$USBRESET" ] || USBRESET="usbreset"

log() { echo "[$(date '+%F %T')] $*" | tee -a "$LOG"; }

controller_ok() {
  bluetoothctl show 2>/dev/null | grep -q '^Controller '
}

recover_once() {
  log "No controller — recovery cycle start"
  # 1) Unblock + service restart
  rfkill unblock bluetooth 2>/dev/null; rfkill unblock all 2>/dev/null
  systemctl restart bluetooth 2>/dev/null; sleep 2
  controller_ok && { log "Recovered: service restart se"; return 0; }

  # 2) Software replug — authorized 0/1 = USB power-cycle, no physical replug
  for dev in /sys/bus/usb/devices/*; do
    if [ -f "$dev/idVendor" ] && [ "$(cat "$dev/idVendor" 2>/dev/null)" = "0a12" ] \
       && [ "$(cat "$dev/idProduct" 2>/dev/null)" = "0001" ]; then
      log "Software replug: $dev (authorized 0 -> 1)"
      echo 0 > "$dev/authorized" 2>/dev/null; sleep 2
      echo 1 > "$dev/authorized" 2>/dev/null; sleep 4
      break
    fi
  done
  controller_ok && { log "Recovered: software replug se"; return 0; }

  # 3) usbreset ioctl
  if command -v lsusb >/dev/null && [ -x "$USBRESET" ]; then
    "$USBRESET" 0a12:0001 >>"$LOG" 2>&1; sleep 3
  fi
  controller_ok && { log "Recovered: usbreset se"; return 0; }

  # 4) Full btusb reload (last resort in the loop — heavy, so only here)
  modprobe -r btusb 2>/dev/null; sleep 2
  modprobe btusb 2>/dev/null; sleep 3
  systemctl restart bluetooth 2>/dev/null; sleep 2
  hciconfig hci0 up 2>/dev/null; bluetoothctl power on 2>/dev/null
  sleep 2
  if controller_ok; then log "Recovered: btusb reload se"; return 0; fi
  log "Recovery FAILED is baar — agle cycle me dobara try hoga (ya kernel 6.5 / patched driver chahiye)"
  return 1
}

if [ "${1:-}" = "--once" ]; then
  controller_ok && { echo "Controller OK"; exit 0; }
  recover_once; exit $?
fi

log "Watchdog started (PID $$) — har 10s check"
while true; do
  controller_ok || recover_once
  sleep 10
done
