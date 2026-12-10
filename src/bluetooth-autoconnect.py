#!/usr/bin/env python3
"""Bluetooth Autoconnect Daemon — naam pe click karke jo device connect kiya,
wo hamesha ke liye trusted list me chala jata hai. Ye daemon har 15 sec me
un devices ko khud reconnect karta hai (login pe autostart hota hai).
Trusted list: ~/.config/bluetooth-doctor/trusted.txt  (MAC<TAB>Name per line)
Usage: bluetooth-autoconnect.py [--once] [--add MAC "Name"] [--list]
"""
import os, subprocess, sys, time

CONFIG_DIR = os.path.expanduser("~/.config/bluetooth-doctor")
TRUSTED = os.path.join(CONFIG_DIR, "trusted.txt")
LOG = os.path.expanduser("~/.cache/bluetooth-doctor-autoconnect.log")

def log(msg):
    line = f"[{time.strftime('%F %T')}] {msg}"
    print(line, flush=True)
    try:
        os.makedirs(os.path.dirname(LOG), exist_ok=True)
        with open(LOG, "a") as f: f.write(line + "\n")
    except OSError:
        pass

def bt(*args, timeout=30):
    try:
        p = subprocess.run(["bluetoothctl"] + list(args),
                           capture_output=True, text=True, timeout=timeout)
        return (p.stdout or "") + (p.stderr or "")
    except (FileNotFoundError, subprocess.TimeoutExpired) as e:
        return f"error: {e}"

def parse_devices(out):
    """'Device AA:BB:CC:DD:EE:FF My Earbuds' -> [(mac, name), ...]"""
    devs = []
    for line in out.splitlines():
        line = line.strip()
        if line.startswith("Device "):
            parts = line.split(None, 2)
            if len(parts) >= 2 and len(parts[1]) == 17:
                devs.append((parts[1].upper(), parts[2] if len(parts) > 2 else parts[1]))
    return devs

def load_trusted():
    devs = {}
    try:
        with open(TRUSTED) as f:
            for line in f:
                if "\t" in line:
                    mac, name = line.strip().split("\t", 1)
                    if len(mac) == 17: devs[mac.upper()] = name
    except OSError:
        pass
    # Paired devices bhi autoconnect ke haqdar hain
    for mac, name in parse_devices(bt("devices", "Paired", timeout=10)):
        devs.setdefault(mac, name)
    return devs

def add_trusted(mac, name):
    os.makedirs(CONFIG_DIR, exist_ok=True)
    mac = mac.upper()
    existing = {}
    try:
        with open(TRUSTED) as f:
            for line in f:
                if "\t" in line:
                    m, n = line.strip().split("\t", 1); existing[m.upper()] = n
    except OSError:
        pass
    existing[mac] = name or mac
    with open(TRUSTED, "w") as f:
        for m, n in sorted(existing.items()):
            f.write(f"{m}\t{n}\n")
    log(f"Trusted list me add: {name} ({mac}) — ab ye autoconnect hoga")

def is_connected(mac):
    return "Connected: yes" in bt("info", mac, timeout=10)

def set_audio(mac):
    """Headphone/speaker connect hote hi A2DP + default output set karo."""
    try:
        cards = subprocess.run(["pactl", "list", "cards", "short"],
                               capture_output=True, text=True, timeout=10).stdout
        mac_us = mac.replace(":", "_")
        for line in cards.splitlines():
            if mac_us in line:
                card = line.split()[1]
                subprocess.run(["pactl", "set-card-profile", card, "a2dp_sink"],
                               capture_output=True, timeout=10)
                log(f"Audio profile A2DP set: {card}")
                break
        sinks = subprocess.run(["pactl", "list", "sinks", "short"],
                               capture_output=True, text=True, timeout=10).stdout
        for line in sinks.splitlines():
            if mac_us in line:
                sink = line.split()[1]
                subprocess.run(["pactl", "set-default-sink", sink],
                               capture_output=True, timeout=10)
                log(f"Default audio output: {sink}")
                break
    except Exception as e:
        log(f"Audio set skip: {e}")

def connect_device(mac, name=""):
    """Click-autoconnect ka core: pair (agar naya) -> trust -> connect -> audio.
    Returns True agar Connected: yes ho gaya."""
    mac = mac.upper()
    log(f"Connect try: {name or mac} ({mac})")
    bt("power", "on", timeout=10)
    bt("agent", "on", timeout=10)
    bt("default-agent", timeout=10)
    info = bt("info", mac, timeout=10)
    if "Paired: yes" not in info:
        log("  Naya device hai — pair kar raha hoon (device pairing mode me rakho)...")
        out = bt("pair", mac, timeout=45)
        log("  pair: " + out.strip().splitlines()[-1] if out.strip() else "  pair: no output")
    bt("trust", mac, timeout=10)
    out = bt("connect", mac, timeout=30)
    log("  connect: " + (out.strip().splitlines()[-1] if out.strip() else "no output"))
    time.sleep(2)
    if is_connected(mac):
        add_trusted(mac, name or mac)
        set_audio(mac)
        log(f"CONNECTED: {name or mac} — ab ye har baar autoconnect hoga")
        return True
    log(f"Connect nahi hua: {name or mac} — device on + paas me hai check karo")
    return False

def autoconnect_once():
    if "No default controller" in bt("show", timeout=10):
        log("No controller — watchdog layer ke recover karne ka wait kar raha hoon")
        return
    for mac, name in load_trusted().items():
        if not is_connected(mac):
            log(f"Autoconnect: {name} disconnected hai, reconnect try...")
            bt("trust", mac, timeout=10)
            bt("connect", mac, timeout=25)
            time.sleep(2)
            if is_connected(mac):
                set_audio(mac); log(f"Autoconnect OK: {name}")
            else:
                log(f"Autoconnect fail (device band/range se bahar?): {name}")

if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["--add"] and len(args) >= 2:
        add_trusted(args[1], args[2] if len(args) > 2 else args[1])
    elif args[:1] == ["--connect"] and len(args) >= 2:
        sys.exit(0 if connect_device(args[1], args[2] if len(args) > 2 else "") else 1)
    elif args[:1] == ["--list"]:
        for mac, name in load_trusted().items():
            print(f"{mac}\t{name}\t{'Connected' if is_connected(mac) else 'Disconnected'}")
    elif args[:1] == ["--once"]:
        autoconnect_once()
    else:
        log("Autoconnect daemon started — har 15s trusted devices check")
        while True:
            autoconnect_once()
            time.sleep(15)
