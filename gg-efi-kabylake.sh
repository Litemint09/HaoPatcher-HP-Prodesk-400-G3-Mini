#!/bin/bash
# gg-efi-kabylake.sh - the OpenCore basics a Kaby Lake desktop needs on a HAO "generic" Golden Gate image.
# Run on a working macOS (your Tahoe) with the Golden Gate SSD attached.
#
#   sudo bash gg-efi-kabylake.sh check       read-only: show what is missing
#   sudo bash gg-efi-kabylake.sh apply       make the changes (backup: config.plist.bak-kbl)
#   sudo bash gg-efi-kabylake.sh restore     put the backup back
#
# What "apply" does to the Golden Gate EFI (EFI/OC/config.plist):
#   1. Turns OFF the Ivy Bridge-era AppleIntelCPUPowerManagement(+Client) kexts the generic image injects.
#      On a Kaby Lake CPU they panic at boot: "CPU 3 has no HPET assigned to it".
#   2. Adds the boot-args  watchdog=0 wdt=-1  (stops the userspace-watchdog panic while a broken WindowServer is
#      being debugged; harmless later).
#   3. Gives the Intel HD 630 a framebuffer configuration (device properties for PciRoot(0x0)/Pci(0x2,0x0)).
#      The values are COPIED FROM YOUR OWN working Tahoe config when it has them. If it does not, the defaults
#      used on the author's machine are applied (desktop Kaby Lake HD 630, platform-id 0x59120000).
#   4. Copies WhateverGreen.kext from your Tahoe EFI and adds it to Kernel > Add (after Lilu).
#
# Without 3 and 4 the display stays black after the verbose boot text even though macOS is running.

MODE="${1:-}"
GGDIR=""; THDIR=""; MOUNTED=""
cleanup() { cd / 2>/dev/null; sync; for m in $MOUNTED; do umount "$m" 2>/dev/null || diskutil unmount force "$m" >/dev/null 2>&1; done; }
trap cleanup EXIT

if [ -n "${GG_TEST_GG:-}" ]; then
  GGDIR="$GG_TEST_GG"; THDIR="${GG_TEST_TAHOE:-}"
else
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $MODE"; exit 1; }
  for DEV in $(diskutil list | awk '$2=="EFI" {print $NF}'); do
    MP=$(mount | awk -v d="/dev/$DEV" '$1==d {print $3}')
    if [ -z "$MP" ]; then
      MP="/tmp/gg-kbl-$DEV"; mkdir -p "$MP"
      mount -t msdos -o rdonly "/dev/$DEV" "$MP" 2>/dev/null || { rmdir "$MP" 2>/dev/null; continue; }
      MOUNTED="$MOUNTED $MP"
    fi
    if [ -d "$MP/EFI/OC/Kexts/HaoExec.kext" ] || [ -d "$MP/EFI/OC/Kexts/IntelCommpage.kext" ]; then GGDIR="$MP"; GGDEV="$DEV"
    elif [ -d "$MP/EFI/OC/Kexts/Lilu.kext" ]; then THDIR="$MP"; fi
  done
  [ -n "$GGDIR" ] || { echo "Golden Gate EFI not found (looked for HaoExec.kext / IntelCommpage.kext). Is the SSD attached?"; exit 1; }
  if [ "$MODE" = apply ] || [ "$MODE" = restore ]; then
    umount "$GGDIR" 2>/dev/null; mount -t msdos "/dev/$GGDEV" "$GGDIR" || { echo "Could not mount the Golden Gate EFI read-write."; exit 1; }
  fi
fi
echo "Golden Gate EFI: $GGDIR   Tahoe EFI: ${THDIR:-not found}"

case "$MODE" in
  restore)
    B="$GGDIR/EFI/OC/config.plist.bak-kbl"
    [ -f "$B" ] || { echo "No backup ($B)."; exit 1; }
    cp "$B" "$GGDIR/EFI/OC/config.plist" && echo "Restored."; exit 0 ;;
  check|apply) ;;
  *) echo "Usage: sudo bash $0 check | apply | restore"; exit 1 ;;
esac

command -v python3 >/dev/null 2>&1 || { echo "python3 is required."; exit 1; }
GG_DIR="$GGDIR" TH_DIR="$THDIR" GG_MODE="$MODE" python3 - <<'PY'
import os, shutil, copy, plistlib
gg = os.environ["GG_DIR"]; th = os.environ["TH_DIR"]; mode = os.environ["GG_MODE"]
p = os.path.join(gg, "EFI/OC/config.plist")
c = plistlib.load(open(p, "rb"))
add = c["Kernel"]["Add"]
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
IGPU = "PciRoot(0x0)/Pci(0x2,0x0)"
todo = []

# 1. legacy CPU power management kexts
for k in add:
    if k["BundlePath"].startswith("AppleIntelCPUPowerManagement") and k.get("Enabled"):
        todo.append("disable " + k["BundlePath"])
        if mode == "apply": k["Enabled"] = False

# 2. boot-args
nv = c.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault(G, {})
ba = str(nv.get("boot-args", ""))
for arg in ("watchdog=0", "wdt=-1"):
    if arg not in ba.split():
        todo.append("add boot-arg " + arg)
        if mode == "apply": ba = (ba + " " + arg).strip()
if mode == "apply": nv["boot-args"] = ba

# 3. iGPU framebuffer properties
dp = c.setdefault("DeviceProperties", {}).setdefault("Add", {})
have = dp.get(IGPU, {})
src = None
if th:
    try:
        thc = plistlib.load(open(os.path.join(th, "EFI/OC/config.plist"), "rb"))
        for path, props in thc.get("DeviceProperties", {}).get("Add", {}).items():
            if path.lower() == IGPU.lower() and "AAPL,ig-platform-id" in props: src = ("your Tahoe config", props)
    except Exception as e:
        print("could not read the Tahoe config:", e)
if src is None:
    src = ("author's defaults (desktop HD 630)", {
        "AAPL,ig-platform-id": bytes.fromhex("00001259"),
        "framebuffer-patch-enable": bytes.fromhex("01000000"),
        "framebuffer-fbmem": bytes.fromhex("00009000"),
        "framebuffer-stolenmem": bytes.fromhex("00003001")})
missing = [k for k in src[1] if k not in have]
if missing:
    todo.append("iGPU properties from %s: %s" % (src[0], ", ".join(sorted(missing))))
    if mode == "apply":
        dp.setdefault(IGPU, {}).update({k: v for k, v in src[1].items()})

# 4. WhateverGreen
names = [k["BundlePath"] for k in add]
if "WhateverGreen.kext" not in names:
    kdir = os.path.join(gg, "EFI/OC/Kexts/WhateverGreen.kext")
    tdir = os.path.join(th, "EFI/OC/Kexts/WhateverGreen.kext") if th else ""
    if os.path.isdir(kdir) or os.path.isdir(tdir):
        todo.append("add WhateverGreen.kext" + ("" if os.path.isdir(kdir) else " (copied from your Tahoe EFI)"))
        if mode == "apply":
            if not os.path.isdir(kdir): shutil.copytree(tdir, kdir)
            info = plistlib.load(open(os.path.join(kdir, "Contents/Info.plist"), "rb"))
            ent = {"Arch": "Any", "BundlePath": "WhateverGreen.kext", "Comment": "", "Enabled": True,
                   "ExecutablePath": "Contents/MacOS/" + info.get("CFBundleExecutable", "WhateverGreen"),
                   "MaxKernel": "", "MinKernel": "", "PlistPath": "Contents/Info.plist"}
            at = names.index("Lilu.kext") + 1 if "Lilu.kext" in names else len(add)
            add.insert(at, ent)
    else:
        todo.append("WhateverGreen.kext is NOT available (not in this EFI, no Tahoe EFI with it found) - add it yourself")

if not todo:
    print("Nothing to do: the Golden Gate EFI already has these settings.")
else:
    print(("Would change:" if mode == "check" else "Changed:"))
    for t in todo: print("  -", t)
if mode == "apply" and todo:
    bak = p + ".bak-kbl"
    if not os.path.exists(bak): shutil.copy2(p, bak); print("Backup saved: config.plist.bak-kbl")
    plistlib.dump(c, open(p, "wb"), sort_keys=False)
    print("Written. Boot the SSD.")
PY
RC=$?
[ $RC = 0 ] || exit $RC
[ "$MODE" = apply ] && command -v plutil >/dev/null 2>&1 && plutil -lint "$GGDIR/EFI/OC/config.plist"
exit 0
