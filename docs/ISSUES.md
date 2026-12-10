# Issues log — real terminal evidence (10 Dec 2026)

Every issue below was hit on the actual machine (Linux Mint 21.3,
kernel 5.15.0-208-generic, dongle `0a12:0001`) and fixed in the version noted.
Kept here so anyone with the same dongle can recognise their problem fast.

## 0. The original problem

![Bluetooth turned off](screenshots/01-bluetooth-turned-off-gnome-settings.png)

```
$ uname -r; echo $XDG_CURRENT_DESKTOP; lsusb | grep -i bluetooth
5.15.0-208-generic
GNOME
Bus 002 Device 004: ID 0a12:0001 Cambridge Silicon Radio, Ltd Bluetooth Dongle (HCI mode)

$ bluetoothctl show
No default controller available

$ dmesg | grep -i bluetooth | tail -3
Bluetooth: hci0: CSR: Setting up dongle with HCI ver=12 rev=0201; LMP ver=12 subver=0201; manufacturer=10
Bluetooth: hci0: CSR: Unbranded CSR clone detected; adding workarounds and force-suspending once...
Bluetooth: hci0: CSR: Failed to suspend the device for our Barrot 8041a02 receive-issue workaround
```

Settings toggle clicks but never turns on. Same dongle works on Kali.
No dual-boot. User uses Cinnamon + GNOME via SDDM.

## 1. False "Controller LIVE" + GUI not opening → v4.1

```
$ ./BluetoothLayer-4.0.0-x86_64.AppImage
Kernel: 5.15.0-208-generic | Desktop: GNOME
No default controller available
STATUS: Controller LIVE     <-- WRONG, controller was dead
POWER: OFF
```

- Bug: `grep -qi 'Controller'` matches *"No default **controller** available"*.
  Fix: `grep -q '^Controller '`.
- GUI never opened because `python3-tk` was missing and the app only printed
  status. Fix: full terminal-menu fallback.

## 2. sudo can't run scripts inside the AppImage mount → v4.2

```
Choice [1-7]: 1
[sudo] password for breach:
sudo: /tmp/.mount_BluetojnHOHP/usr/bin/bluetooth-layer.sh: command not found
```

Root cannot traverse the user's AppImage FUSE mount. Fix: AppRun copies all
files to `~/.local/share/bluetooth-layer/bin` (real filesystem) before
launching the GUI/menu, so `sudo`/`pkexec` work.

## 3. HWE kernel pulled 6.8 and broke NVIDIA 390 → v4.3 (no kernel upgrade)

Install originally pulled the HWE kernel by default. It installed
**6.8.0-149** (not 6.5), and the NVIDIA 390.157 driver failed to build:

```
Error! Bad return status for module build on kernel: 6.8.0-149-generic (x86_64)
Consult /var/lib/dkms/nvidia/390.157/build/make.log for more information.
```

The user explicitly did **not** want a kernel upgrade from 5.15.
Rollback (before rebooting into 6.8):

```bash
sudo apt remove --purge linux-generic-hwe-22.04 linux-image-generic-hwe-22.04 \
  linux-headers-generic-hwe-22.04 linux-image-6.8.0-149-generic \
  linux-modules-6.8.0-149-generic linux-modules-extra-6.8.0-149-generic \
  linux-headers-6.8.0-149-generic linux-hwe-6.8-headers-6.8.0-149 \
  linux-hwe-6.8-tools-6.8.0-149
sudo update-grub
uname -r   # must still say 5.15.0-208-generic
```

From v4.3, Install Layer never upgrades the kernel, and a **Patched Driver**
menu option builds the fix for 5.15 itself.

## 4. Stock 5.15 cannot raise this clone (S1 + S2 both fail)

```
Choice [1-8]: 2
[*] Bluetooth ON — auto-trial engine shuru (kernel 5.15.0-208-generic)
[*] S1 Clean slate — purani autosuspend tweaks hata raha hoon...
No default controller available
[!] S1 fail — S2 try kar raha hoon...
[*] S2 No-suspend mode — btusb enable_autosuspend=0 reset=1...
No default controller available
[X] S1+S2 dono fail is kernel (5.15.0-208-generic) pe.
```

This proved the patched driver was the only software path left on 5.15.

## 5. Patched-driver extract fail → v4.4

```
[*] Source extract kar raha hoon (sirf bluetooth parts, /usr/src/linux-source-5.15.0.tar.bz2)...
[X] extract fail
```

Old code used `tar --wildcards` and suppressed stderr, hiding the cause.
Fix: detect the tarball's top folder, extract exact paths, show errors.
Also added: build-essential/headers auto-install, Secure Boot check,
compressed-module (`.ko.zst`/`.ko.xz`) install handling.

## 6. Duplicate quirk build error → v4.5

```
  btusb.c quirks: applied
  hci.h enum: applied
  hci_core.c guard: applied
  hci_request.c guards: applied (2)
[*] Modules build kar raha hoon (5-15 min, band mat karna)...
include/net/bluetooth/hci.h:250:9: error: redeclaration of enumerator 'HCI_QUIRK_NO_SUSPEND_NOTIFIER'
include/net/bluetooth/hci.h:147:9: note: previous definition of 'HCI_QUIRK_NO_SUSPEND_NOTIFIER'
[X] bluetooth.ko build fail
```

`HCI_QUIRK_NO_SUSPEND_NOTIFIER` already exists in 5.15. Fix: add only the
missing quirk, at the **end** of the enum (inserting mid-enum would shift
every later quirk's bit number).

## 7. Success — patched driver built and installed on 5.15

```
  btusb.c quirks: applied
  hci.h enum: 1 add hue (end me)
  hci_core.c guard: applied
  hci_request.c guards: applied (2)
  ...
  LD [M]  .../net/bluetooth/bluetooth.ko
  LD [M]  .../drivers/bluetooth/btusb.ko
[OK] bluetooth.ko install: /lib/modules/5.15.0-208-generic/kernel/net/bluetooth/bluetooth.ko (backup .bak-doctor)
[OK] btusb.ko install: /lib/modules/5.15.0-208-generic/kernel/drivers/bluetooth/btusb.ko (backup .bak-doctor)
[OK] Patched driver install ho gaya. Kernel ab bhi 5.15.0-208-generic hi hai.
```

## 8. Controller LIVE, devices connect

After reboot:

```
===== Bluetooth Layer v4.5.0 (terminal mode) =====
Kernel: 5.15.0-208-generic
Status: Controller LIVE
Choice [1-8]: 2
[OK] Bluetooth pehle se ON hai.

Choice [1-8]: 4
Controller 00:1A:7D:DA:71:13 (public)
	Name: breach
	Powered: yes
	Pairable: yes
STATUS: Controller LIVE
POWER: ON

Choice [1-8]: 5
[*] Paired devices:
Too many arguments            <-- BlueZ 5.64 bug, fixed in v4.6 (paired-devices)
[*] Scanning 12s... (device pairing mode me rakho)
[*] Sab devices:
Device D5:71:2A:FE:F3:F0 realme Buds Wireless 3 Neo
Device 0A:45:78:8A:65:A4 GOSURROUND 320
```

- **GOSURROUND 320** connected and worked immediately.
- **realme Buds Wireless 3 Neo** needed an interactive pairing session
  (rotating MAC `D5:71:...` → `FA:9D:...`; one-shot `bluetoothctl pair`
  prints `Attempting to pair` + `AdvertisementMonitor path registered`
  and never completes). With `agent on` + `default-agent` + `pair/trust/connect`
  inside one `bluetoothctl` session, it connected.

## Final state

- Bluetooth works on **kernel 5.15.0-208**, no upgrade.
- Manual ON/OFF works (app menu, Settings toggle, `bluetoothctl power on/off`).
- Works in **Cinnamon and GNOME** — no repeat process when switching desktop;
  driver + layer + pairing are all system-level.
- Kernel update caveat: rebuild the patched driver with menu `6`.
