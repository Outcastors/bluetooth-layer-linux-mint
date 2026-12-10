# Bluetooth Layer for Linux Mint 21.3 — CSR Clone Dongle Fix

A one-app **compatibility layer** that makes a fake CSR Bluetooth dongle
(`0a12:0001`) work properly on **Linux Mint 21.3** — without upgrading the
kernel, and without depending on Mint/GNOME Settings.

> **Final version: v4.6.0** · Verified on real hardware on 10 Dec 2026:
> controller live, speaker + neckband connected and working, on kernel
> **5.15.0-208-generic**, in both **Cinnamon and GNOME** (via SDDM).

![Bluetooth turned off in GNOME Settings — the toggle would click but never turn on](docs/screenshots/01-bluetooth-turned-off-gnome-settings.png)

*The original problem: Settings shows "Bluetooth Turned Off", the toggle
clicks but never turns on, and `bluetoothctl show` says
`No default controller available` — even though the dongle is plugged in
and works fine on Kali Linux.*

---

## The problem

| | |
|---|---|
| **OS** | Linux Mint 21.3 (Ubuntu 22.04 base), Cinnamon + GNOME via SDDM |
| **Kernel** | `5.15.0-208-generic` (kept as-is — **no kernel upgrade**) |
| **Dongle** | `0a12:0001 Cambridge Silicon Radio, Ltd Bluetooth Dongle (HCI mode)` — an unbranded CSR clone |
| **Symptom** | `bluetoothctl show` → `No default controller available`; Settings toggle never turns on |
| **Key log line** | `Bluetooth: hci0: CSR: Failed to suspend the device for our Barrot 8041a02 receive-issue workaround` |

### Root cause

These CSR clones have two hardware quirks:

1. They **lock up** when the kernel sends the `HCI_FLT_CLEAR_ALL` event-filter
   request during controller setup.
2. Their **suspend/wakeup handling is broken**, so the kernel's force-suspend
   workaround fails and the controller never comes up on stock 5.15.

Newer kernels (like Kali's) handle this better, which is why the same dongle
works there. But upgrading the kernel is not always an option — in this case
the HWE kernel (6.8) broke the NVIDIA 390 driver (GT 730) build, so the fix
had to work **on 5.15 itself**.

## The solution — a "layer" app

One AppImage that sits above Mint like a compatibility layer:

- **Its own ON/OFF toggle** — you never need Mint/GNOME Settings
- **Install Layer** — BlueZ config, udev rule, watchdog service,
  autoconnect daemon (kernel is **not** upgraded)
- **Auto-trial engine** — tries clean-slate settings, then no-suspend mode
- **Patched Driver build** — builds patched `bluetooth.ko` + `btusb.ko` for
  kernel 5.15 with the CSR quirks
  (`HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL` + `HCI_QUIRK_NO_SUSPEND_NOTIFIER`,
  guards in `hci_core.c` and `hci_request.c`), backs up the originals
- **Click-a-name connect** — scan, pick the device, it pairs + trusts +
  connects + sets A2DP audio, and the device **autoconnects forever after**
- **Desktop-independent** — kernel/BlueZ/systemd level, so it works the same
  in Cinnamon and GNOME; pairing is stored system-wide

## Quick start

```bash
cd ~/Downloads
chmod +x BluetoothLayer-4.6.0-x86_64.AppImage
./BluetoothLayer-4.6.0-x86_64.AppImage
```

If `python3-tk` is installed you get the GUI; otherwise a terminal menu opens
(same features). For the GUI:

```bash
sudo apt install -y python3-tk
```

### Step-by-step (the exact flow that worked)

1. **Menu `1` — Install Layer** (kernel stays 5.15), enter password, wait.
2. **Reboot** — `sudo reboot`
3. Run the AppImage again, **menu `2` — Bluetooth ON**.
   If the controller still doesn't come up (stock 5.15 can't raise this
   clone — this is expected), go to step 4.
4. **Menu `6` — Patched Driver build (5.15)**. Downloads `linux-source`
   (~154 MB) on first run, builds for 2–5 minutes. Don't close the terminal.
   > If Secure Boot is ON, the script stops and tells you — unsigned modules
   > won't load. Disable Secure Boot in BIOS and run it again.
5. **Reboot** again.
6. Run the AppImage, **menu `2` — Bluetooth ON**. Status should now say
   **`Controller LIVE`**.
7. Put your device in pairing mode, **menu `5` — Devices**, enter the MAC.
   It pairs, trusts, connects, and autoconnects from then on.

### Verify

```bash
uname -r            # 5.15.0-208-generic  (unchanged)
bluetoothctl show   # Controller 00:1A:7D:DA:71:13 ... Powered: yes
```

### Manual ON/OFF (any time, all of these work now)

```bash
bluetoothctl power on
bluetoothctl power off
```

…or the app menu (`2`/`3`), or the Settings toggle in Cinnamon/GNOME.
Turning it OFF is safe — the watchdog only acts if the controller disappears,
it won't turn Bluetooth back on against your will.

### Pairing a stubborn device manually

Some neckbands/earbuds rotate their MAC address and one-shot
`bluetoothctl pair <MAC>` never completes. Use an interactive session
(turn your phone's Bluetooth OFF first, device in pairing mode):

```bash
bluetoothctl
agent on
default-agent
scan on          # note the device's current MAC
scan off
pair <MAC>
trust <MAC>
connect <MAC>
```

## Issues hit during development (and their fixes)

Real bugs found by testing on the actual machine — full terminal evidence in
[docs/ISSUES.md](docs/ISSUES.md):

| # | Issue | Fix |
|---|---|---|
| 1 | Status falsely said `Controller LIVE` — `grep -qi Controller` matched *"No default controller available"* | Match `^Controller ` at line start (v4.1) |
| 2 | GUI didn't open — `python3-tk` missing, app just printed status and exited | Terminal-menu fallback with identical features (v4.1) |
| 3 | `sudo: /tmp/.mount_.../bluetooth-layer.sh: command not found` — root can't access the user's AppImage FUSE mount | AppRun copies files to `~/.local/share/bluetooth-layer/bin` first (v4.2) |
| 4 | HWE kernel install pulled **6.8** (not 6.5) and **NVIDIA 390 DKMS failed to build** on it | Kernel upgrade removed from Install; 5.15 stays; rollback documented (v4.3) |
| 5 | Patched-driver `extract fail` — `--wildcards` tar with the error suppressed | Exact-path extraction, errors shown (v4.4) |
| 6 | Build error: `redeclaration of HCI_QUIRK_NO_SUSPEND_NOTIFIER` — it already exists in 5.15 | Only add missing quirks, at the **end** of the enum so existing quirk numbers don't shift (v4.5) |
| 7 | `Too many arguments` listing paired devices — BlueZ 5.64 doesn't support `devices Paired` | Use `paired-devices` with fallback (v4.6) |

## Important notes

- **Kernel updates:** the patched driver is built for your exact kernel
  (e.g. `5.15.0-208`). If a kernel update arrives and Bluetooth stops,
  just run **menu `6`** again to rebuild for the new kernel.
- **Restore original driver:** backups are kept next to the modules as
  `*.ko.bak-doctor` in `/lib/modules/$(uname -r)/kernel/...`.
- **Honest limit:** some CSR clones are unstable no matter what. If the
  patched driver still can't raise yours, a supported dongle
  (e.g. TP-Link UB500, RTL8761BU) is the guaranteed hardware fix.
- This is for **your own machine and dongle** — a driver compatibility fix,
  nothing more.

## Repository layout

```
release/   BluetoothLayer-4.6.0-x86_64.AppImage  (final build, ready to run)
src/       layer, compat, watchdog, autoconnect, patched-driver builder
app/       GUI (tkinter) + AppRun
docs/      ISSUES.md (terminal evidence) + screenshots
```

## Credits

CSR quirk patch based on the work of **Swyter** and the 5.15 LTS combination
by **nevack**. Built and tested with the Outcastors community.
