#!/bin/bash
# Patched btusb.ko + bluetooth.ko for CSR clone 0a12:0001, kernel 5.15 ONLY.
# Patch (Swyter/nevack, tested on 5.15 LTS): HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL
# + HCI_QUIRK_NO_SUSPEND_NOTIFIER, guards in hci_core.c and hci_request.c.
# Marker-based edits, every edit verified, originals backed up (.bak-doctor).
# Kernel nahi badlega — sirf do driver modules patch honge.
set -u
KVER="$(uname -r)"; KMAJOR="$(echo "$KVER" | cut -d. -f1-2)"
log(){ echo "[*] $*"; }; ok(){ echo "[OK] $*"; }; fail(){ echo "[X] $*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || fail "sudo se chalao: sudo $0"
if [ "${1:-}" = "--check-only" ]; then
  echo "Kernel: $KVER"; echo "Headers: $(ls -d /lib/modules/$KVER/build 2>/dev/null || echo MISSING)"
  echo "Source: $(ls /usr/src/linux-source-*.tar.bz2 2>/dev/null || echo MISSING)"
  echo "gcc: $(gcc --version 2>/dev/null | head -1 || echo MISSING)"
  echo "SecureBoot: $(mokutil --sb-state 2>/dev/null || echo unknown)"; exit 0
fi
[ "$KMAJOR" = "5.15" ] || fail "Ye patch sirf 5.15.x ke liye hai, tumhara kernel $KVER hai."
if mokutil --sb-state 2>/dev/null | grep -qi 'enabled'; then
  fail "Secure Boot ON hai — unsigned patched driver load nahi hoga. BIOS me Secure Boot OFF karke dobara chalao."
fi
# Build tools + headers pakka karo (gcc missing hone pe pehle fail hota tha)
if ! command -v gcc >/dev/null || [ ! -d "/lib/modules/$KVER/build" ]; then
  log "Build tools + kernel headers install kar raha hoon..."
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential "linux-headers-$KVER" patch python3 bzip2 || fail "build tools install fail"
fi
BUILD=/usr/src/csr-patch-build
SRC_TARBALL=$(ls /usr/src/linux-source-5.15*.tar.bz2 2>/dev/null | head -1)
if [ -z "$SRC_TARBALL" ]; then
  log "linux-source install kar raha hoon..."
  DEBIAN_FRONTEND=noninteractive apt-get install -y linux-source || fail "linux-source install fail"
  SRC_TARBALL=$(ls /usr/src/linux-source-5.15*.tar.bz2 2>/dev/null | head -1)
fi
[ -n "$SRC_TARBALL" ] || fail "linux-source tarball nahi mila /usr/src me"
log "Source extract kar raha hoon (sirf bluetooth parts, $SRC_TARBALL)..."
rm -rf "$BUILD"; mkdir -p "$BUILD"
# Tarball ke andar ka top folder pehle pata karo, phir exact paths extract karo.
# (Purana --wildcards wala tareeka fail ho raha tha aur error chhupa raha tha.)
TOP=$(tar -tjf "$SRC_TARBALL" 2>/tmp/csr-tar-err.log | head -1 | cut -d/ -f1)
[ -n "$TOP" ] || { cat /tmp/csr-tar-err.log; fail "tarball list nahi ho raha — file corrupt ho sakti hai, linux-source reinstall karo"; }
log "Tarball top folder: $TOP"
tar -xjf "$SRC_TARBALL" -C "$BUILD" \
  "$TOP/drivers/bluetooth" "$TOP/net/bluetooth" "$TOP/include/net/bluetooth" \
  || fail "extract fail (upar tar ka error dekho)"
SRCDIR="$BUILD/$TOP"
[ -f "$SRCDIR/drivers/bluetooth/btusb.c" ] || fail "btusb.c nahi mila extract ke baad"
ok "Extract ho gaya: $SRCDIR"
cp "/lib/modules/$KVER/build/.config" "$SRCDIR/.config" 2>/dev/null || cp "/boot/config-$KVER" "$SRCDIR/.config" 2>/dev/null || true

log "Patch apply kar raha hoon..."
python3 - "$SRCDIR" <<'PYEOF'
import sys, re
src = sys.argv[1]; ok = True
def load(p):
    with open(p) as f: return f.read()
def save(p, t):
    with open(p, "w") as f: f.write(t)

# 1) btusb.c quirks
p = f"{src}/drivers/bluetooth/btusb.c"; t = load(p)
if "HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL" in t:
    print("  btusb.c: pehle se patched")
elif "set_bit(HCI_QUIRK_BROKEN_ERR_DATA_REPORTING, &hdev->quirks);" in t:
    m = "set_bit(HCI_QUIRK_BROKEN_ERR_DATA_REPORTING, &hdev->quirks);"
    save(p, t.replace(m, m + "\n\t\tset_bit(HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL, &hdev->quirks);\n\t\tset_bit(HCI_QUIRK_NO_SUSPEND_NOTIFIER, &hdev->quirks);", 1))
    print("  btusb.c quirks: applied")
else:
    print("  btusb.c: MARKER NAHI MILA"); ok = False

# 2) hci.h enum — sirf jo missing hai wahi add karo, enum ke END me
# (NO_SUSPEND_NOTIFIER 5.15 me pehle se hai; beech me add karne se baaki
#  quirk numbers shift ho jate hain, isliye end me jodna hai)
p = f"{src}/include/net/bluetooth/hci.h"; t = load(p)
add = []
if "HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL" not in t: add.append("\tHCI_QUIRK_BROKEN_FILTER_CLEAR_ALL,\n")
if "HCI_QUIRK_NO_SUSPEND_NOTIFIER" not in t: add.append("\tHCI_QUIRK_NO_SUSPEND_NOTIFIER,\n")
if not add:
    print("  hci.h: pehle se patched")
elif "/* HCI device flags */" in t:
    t = t.replace("};\n\n/* HCI device flags */", "".join(add) + "};\n\n/* HCI device flags */", 1)
    save(p, t); print(f"  hci.h enum: {len(add)} add hue (end me)")
else:
    print("  hci.h: enum end MARKER NAHI MILA"); ok = False

# 3) hci_core.c bredr_setup guard (poora request skip, sirf assignment nahi)
p = f"{src}/net/bluetooth/hci_core.c"; t = load(p)
if "BROKEN_FILTER_CLEAR_ALL" in t:
    print("  hci_core.c: pehle se patched")
else:
    old = "\t/* Clear Event Filters */\n\tflt_type = HCI_FLT_CLEAR_ALL;\n\thci_req_add(req, HCI_OP_SET_EVENT_FLT, 1, &flt_type);"
    new = ("\t/* Clear Event Filters; fake CSR lock up hota hai, request hi skip karo */\n"
           "\tif (!test_bit(HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL, &req->hdev->quirks)) {\n"
           "\t\tflt_type = HCI_FLT_CLEAR_ALL;\n"
           "\t\thci_req_add(req, HCI_OP_SET_EVENT_FLT, 1, &flt_type);\n\t}")
    if old in t:
        save(p, t.replace(old, new, 1)); print("  hci_core.c guard: applied")
    else:
        print("  hci_core.c: MARKER NAHI MILA"); ok = False

# 4) hci_request.c dono filter functions me guard
p = f"{src}/net/bluetooth/hci_request.c"; t = load(p)
if "BROKEN_FILTER_CLEAR_ALL" in t:
    print("  hci_request.c: pehle se patched")
else:
    n = 0
    # hci_req_clear_event_filter ke andar pehla check
    t2 = re.sub(r"(static void hci_req_clear_event_filter\(struct hci_request \*req\)\s*\{[^}]*?)(\n\tif \(!hci_dev_test_flag)",
                r"\1\n\tif (test_bit(HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL, &req->hdev->quirks))\n\t\treturn;\2", t, count=1, flags=re.S)
    if t2 != t: n += 1; t = t2
    t2 = re.sub(r"(static void hci_req_set_event_filter\(struct hci_request \*req\)\s*\{)",
                r"\1\n\tif (test_bit(HCI_QUIRK_BROKEN_FILTER_CLEAR_ALL, &req->hdev->quirks))\n\t\treturn;\n", t, count=1)
    if t2 != t: n += 1; t = t2
    if n == 2:
        save(p, t); print("  hci_request.c guards: applied (2)")
    else:
        print(f"  hci_request.c: sirf {n}/2 guard lage — ruk raha hoon"); ok = False
sys.exit(0 if ok else 1)
PYEOF
[ $? -eq 0 ] || fail "Patch fail — original driver untouched hai, kuch install nahi hua."

log "Modules build kar raha hoon (5-15 min, band mat karna)..."
make -C "/lib/modules/$KVER/build" M="$SRCDIR/net/bluetooth" \
  ccflags-y="-include $SRCDIR/include/net/bluetooth/bluetooth.h -include $SRCDIR/include/net/bluetooth/hci.h" modules -j"$(nproc)" \
  || fail "bluetooth.ko build fail (upar error dekho)"
make -C "/lib/modules/$KVER/build" M="$SRCDIR/drivers/bluetooth" \
  ccflags-y="-include $SRCDIR/include/net/bluetooth/bluetooth.h -include $SRCDIR/include/net/bluetooth/hci.h" modules -j"$(nproc)" \
  || fail "btusb.ko build fail (upar error dekho)"
[ -f "$SRCDIR/net/bluetooth/bluetooth.ko" ] && [ -f "$SRCDIR/drivers/bluetooth/btusb.ko" ] || fail "ko files nahi bani"

log "Backup + install (compressed .ko.zst/.xz bhi handle hoga)..."
install_mod() {
  local built="$1" dir="$2" name="$3"
  for old in "$dir/$name.ko" "$dir/$name.ko.zst" "$dir/$name.ko.xz" "$dir/$name.ko.gz"; do
    [ -f "$old" ] && cp -n "$old" "$old.bak-doctor" && rm -f "$old"
  done
  strip --strip-debug "$built" 2>/dev/null || true
  cp "$built" "$dir/$name.ko"
  ok "$name.ko install: $dir/$name.ko (backup .bak-doctor)"
}
install_mod "$SRCDIR/net/bluetooth/bluetooth.ko" "/lib/modules/$KVER/kernel/net/bluetooth" bluetooth
install_mod "$SRCDIR/drivers/bluetooth/btusb.ko" "/lib/modules/$KVER/kernel/drivers/bluetooth" btusb
depmod -a "$KVER"
ok "Patched driver install ho gaya. Kernel ab bhi $KVER hi hai."
echo "AB REBOOT KARO, phir app me menu 2) Bluetooth ON dabao."
