#!/bin/bash
# gg-add-kexts.sh - copy kexts from your working Tahoe OpenCore EFI into the Golden Gate EFI.
#
# Run it from your Tahoe (it needs python3), with the Golden Gate SSD attached:
#   sudo bash gg-add-kexts.sh wifi audio          # what you asked for (default if no argument)
#   sudo bash gg-add-kexts.sh wifi audio bt eth   # plus Bluetooth (AX201) and Ethernet (Realtek)
#   sudo bash gg-add-kexts.sh list                # read-only: which kexts is the Golden Gate EFI really loading?
#   sudo bash gg-add-kexts.sh fix-audio           # order Lilu -> AppleALC -> SimpleHDA, Darwin-27 range, shda-lang=en
#   sudo bash gg-add-kexts.sh remove AppleALC.kext   # take kexts (or groups: wifi audio bt eth) out of the config again
#   sudo bash gg-add-kexts.sh simplehda ~/Downloads/SimpleHDA.kext   # swap in a newer SimpleHDA (e.g. 1.0.2)
#   sudo bash gg-add-kexts.sh airport ~/Downloads/AirportItlwm.kext  # swap in a different AirportItlwm build (keeps the old one)
#   sudo bash gg-add-kexts.sh airport-undo                           # put the previous AirportItlwm back
#   sudo bash gg-add-kexts.sh restore             # put the Golden Gate config back to how it was
#
# Groups:   wifi  = AirportItlwmTahoe.kext
#           audio = AppleALC.kext, then SimpleHDA.kext (the order your Tahoe and the tested X299 config use) (+ your Tahoe's audio device properties
#                   and its alcid= boot-arg, if it has them)
#           bt    = IntelBluetoothFirmware.kext, IntelBTPatcher.kext, BlueToolFixup.kext
#           eth   = RealtekRTL8111.kext
#
# The kexts are loaded by OpenCore at boot (Kernel > Add). Nothing here rebuilds BootKC/SystemKC/AuxKC.
# Both EFI partitions are found automatically. Your Tahoe EFI is only read, never changed.

set -u
ARGS="$*"
[ -n "$ARGS" ] || ARGS="wifi audio"

if [ -z "${GG_TEST_GG:-}" ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $ARGS"; exit 1; }
fi
command -v python3 >/dev/null 2>&1 || { echo "python3 not found. Run this from your Tahoe, not from Golden Gate."; exit 1; }

GGDIR=""; THDIR=""; MOUNTED=""

cleanup() {
  cd / 2>/dev/null
  sync
  for d in $MOUNTED; do umount "$d" 2>/dev/null || diskutil unmount force "$d" >/dev/null 2>&1; done
}
trap cleanup EXIT

if [ -n "${GG_TEST_GG:-}" ]; then
  GGDIR="$GG_TEST_GG"; THDIR="${GG_TEST_TAHOE:-}"
else
  echo "== looking for the two EFI partitions"
  for DEV in $(diskutil list | awk '$2=="EFI" {print $NF}'); do
    MP=$(mount | awk -v d="/dev/$DEV" '$1==d {print $3}')
    if [ -z "$MP" ]; then
      MP="/tmp/gg-efi-$DEV"; mkdir -p "$MP"
      mount -t msdos -o rdonly "/dev/$DEV" "$MP" 2>/dev/null || { rmdir "$MP" 2>/dev/null; continue; }
      MOUNTED="$MOUNTED $MP"
    fi
    if [ -d "$MP/EFI/OC/Kexts/HaoExec.kext" ] || [ -d "$MP/EFI/OC/Kexts/IntelCommpage.kext" ]; then
      GGDIR="$MP"; GGDEV="$DEV"; echo "   Golden Gate EFI: /dev/$DEV"
    elif [ -d "$MP/EFI/OC/Kexts/AirportItlwmTahoe.kext" ] || [ -d "$MP/EFI/OC/Kexts/Lilu.kext" ]; then
      THDIR="$MP"; echo "   Tahoe EFI:       /dev/$DEV"
    fi
  done
  [ -n "$GGDIR" ] || { echo "Could not find the Golden Gate EFI (looked for HaoExec.kext / IntelCommpage.kext). Is the SSD attached?"; exit 1; }
  # remount the Golden Gate EFI read-write
  umount "$GGDIR" 2>/dev/null
  mount -t msdos "/dev/$GGDEV" "$GGDIR" || { echo "Could not mount the Golden Gate EFI read-write."; exit 1; }
fi

if [ "$ARGS" = "list" ]; then
  GG_DIR="$GGDIR" python3 - <<'PYL'
import os, plistlib
gg = os.environ["GG_DIR"]
cfg = plistlib.load(open(os.path.join(gg, "EFI/OC/config.plist"), "rb"))
add = cfg["Kernel"]["Add"]
print("Golden Gate OpenCore - kexts that OpenCore will inject (in this order):")
for i, k in enumerate(add):
    print("  %2d  %-34s enabled=%-5s min=%r max=%r" % (i, k.get("BundlePath"), k.get("Enabled"), k.get("MinKernel"), k.get("MaxKernel")))
have = {k.get("BundlePath"): k for k in add}
disk = set(os.listdir(os.path.join(gg, "EFI/OC/Kexts")))
print()
GROUPS = {"wifi": ["AirportItlwmTahoe.kext"], "audio": ["AppleALC.kext", "SimpleHDA.kext"],
          "bt": ["IntelBluetoothFirmware.kext", "IntelBTPatcher.kext", "BlueToolFixup.kext"], "eth": ["RealtekRTL8111.kext"]}
for g, names in GROUPS.items():
    for n in names:
        st = "listed+enabled" if (n in have and have[n].get("Enabled")) else ("listed but DISABLED" if n in have else "NOT listed")
        print("  %-6s %-30s %-20s folder on disk: %s" % (g, n, st, "yes" if n in disk else "NO"))
ba = cfg.get("NVRAM", {}).get("Add", {}).get("7C436110-AB2A-4BBB-A880-FE41995C9F82", {}).get("boot-args", "")
print("\nboot-args:", ba)
PYL
  exit 0
fi

case "$ARGS" in
  fix-audio)
    GG_DIR="$GGDIR" python3 - <<'PYF'
import os, shutil, plistlib
gg = os.environ["GG_DIR"]
p = os.path.join(gg, "EFI/OC/config.plist")
bak = p + ".bak-audio"
if not os.path.exists(bak): shutil.copy2(p, bak); print("Backup saved: config.plist.bak-audio")
c = plistlib.load(open(p, "rb"))
add = c["Kernel"]["Add"]
names = [k["BundlePath"] for k in add]
if "SimpleHDA.kext" not in names: raise SystemExit("SimpleHDA.kext is not in the Golden Gate config. Run 'audio' first.")
if "AppleALC.kext" not in names: raise SystemExit("AppleALC.kext is not in the Golden Gate config. Run 'audio' first.")
alc = add.pop(names.index("AppleALC.kext"))
names = [k["BundlePath"] for k in add]
add.insert(names.index("SimpleHDA.kext"), alc)               # AppleALC immediately before SimpleHDA
sh = next(k for k in add if k["BundlePath"] == "SimpleHDA.kext")
sh["MinKernel"], sh["MaxKernel"] = "27.0.0", "27.99.99"       # the Darwin 27 range of the tested X299 config
q = c["Kernel"]["Quirks"]; q["DisableLinkeditJettison"] = True
g = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
nv = c.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault(g, {})
ba = str(nv.get("boot-args", ""))
if "shda-lang=" not in ba: nv["boot-args"] = (ba + " shda-lang=en").strip()
plistlib.dump(c, open(p, "wb"), sort_keys=False)
order = [k["BundlePath"] for k in add if k["BundlePath"] in ("Lilu.kext", "AppleALC.kext", "SimpleHDA.kext")]
print("Order now:", " -> ".join(order))
print("SimpleHDA range: 27.0.0 - 27.99.99 | DisableLinkeditJettison=True | boot-args now:", nv["boot-args"])
PYF
    [ $? = 0 ] || exit 1
    plutil -lint "$GGDIR/EFI/OC/config.plist"; exit 0 ;;
  remove\ *)
    GG_DIR="$GGDIR" GG_ARGS="${ARGS#remove }" python3 - <<'PYR'
import os, shutil, plistlib
gg = os.environ["GG_DIR"]; words = os.environ["GG_ARGS"].split()
GROUPS = {"wifi": ["AirportItlwmTahoe.kext"], "audio": ["AppleALC.kext", "SimpleHDA.kext"],
          "bt": ["IntelBluetoothFirmware.kext", "IntelBTPatcher.kext", "BlueToolFixup.kext"], "eth": ["RealtekRTL8111.kext"]}
drop = set()
for w in words: drop.update(GROUPS.get(w, [w]))
p = os.path.join(gg, "EFI/OC/config.plist")
bak = p + ".bak-remove"
if not os.path.exists(bak): shutil.copy2(p, bak); print("Backup saved: config.plist.bak-remove")
c = plistlib.load(open(p, "rb"))
before = [k["BundlePath"] for k in c["Kernel"]["Add"]]
c["Kernel"]["Add"] = [k for k in c["Kernel"]["Add"] if k["BundlePath"] not in drop]
gone = [n for n in before if n in drop]
plistlib.dump(c, open(p, "wb"), sort_keys=False)
print("Removed from Kernel > Add:", ", ".join(gone) or "nothing (not listed)")
print("The kext folders stay on the EFI; run the 'audio' / 'wifi' group again to re-add.")
PYR
    [ $? = 0 ] || exit 1
    plutil -lint "$GGDIR/EFI/OC/config.plist"; exit 0 ;;
  airport\ *)
    GG_DIR="$GGDIR" GG_NEW="${ARGS#airport }" python3 - <<'PYA'
import os, shutil, plistlib
gg = os.environ["GG_DIR"]; new = os.path.expanduser(os.environ["GG_NEW"].strip())
if new.endswith("/"): new = new[:-1]
ni = os.path.join(new, "Contents/Info.plist")
if not os.path.isfile(ni): raise SystemExit("Not a kext folder (no Contents/Info.plist): " + new)
info = plistlib.load(open(ni, "rb"))
exe = info.get("CFBundleExecutable", "")
if "airportitlwm" not in (info.get("CFBundleIdentifier", "") + exe).lower():
    raise SystemExit("That does not look like AirportItlwm (bundle id: %s)." % info.get("CFBundleIdentifier"))
if not os.path.isfile(os.path.join(new, "Contents/MacOS", exe)): raise SystemExit("Executable Contents/MacOS/%s is missing in that kext." % exe)
oldk = os.path.join(gg, "EFI/OC/Kexts/AirportItlwmTahoe.kext")
oldinfo = plistlib.load(open(os.path.join(oldk, "Contents/Info.plist"), "rb")) if os.path.isdir(oldk) else {}
oldv = oldinfo.get("CFBundleVersion", "old")
print("New kext : %s  version %s  executable %s" % (info.get("CFBundleIdentifier"), info.get("CFBundleVersion"), exe))
print("Old kext : %s  version %s" % (oldinfo.get("CFBundleIdentifier", "(none)"), oldv))
nl, ol = set(info.get("OSBundleLibraries", {})), set(oldinfo.get("OSBundleLibraries", {}))
print("Needs libraries now : " + ", ".join(sorted(nl)))
if ol and nl != ol: print("Library list differs from the old kext: added %s, dropped %s" % (sorted(nl - ol), sorted(ol - nl)))
cfgp = os.path.join(gg, "EFI/OC/config.plist"); bak = cfgp + ".bak-airport"
if not os.path.exists(bak): shutil.copy2(cfgp, bak); print("Backup saved: config.plist.bak-airport")
if os.path.isdir(oldk):
    bdir = os.path.join(gg, "EFI/OC/Backups"); os.makedirs(bdir, exist_ok=True)
    dst = os.path.join(bdir, "AirportItlwmTahoe-%s.kext" % oldv)
    if os.path.exists(dst): shutil.rmtree(dst)
    shutil.move(oldk, dst); print("Old kext kept in EFI/OC/Backups/" + os.path.basename(dst))
shutil.copytree(new, oldk)
c = plistlib.load(open(cfgp, "rb"))
ent = next((k for k in c["Kernel"]["Add"] if k["BundlePath"] == "AirportItlwmTahoe.kext"), None)
if ent is None:
    ent = {"Arch": "Any", "BundlePath": "AirportItlwmTahoe.kext", "Comment": "", "Enabled": True}; c["Kernel"]["Add"].append(ent)
ent.update({"ExecutablePath": "Contents/MacOS/" + exe, "PlistPath": "Contents/Info.plist", "MinKernel": "", "MaxKernel": "", "Enabled": True})
plistlib.dump(c, open(cfgp, "wb"), sort_keys=False)
print("Installed as EFI/OC/Kexts/AirportItlwmTahoe.kext (same name, so the config entry stays valid; executable path updated).")
PYA
    [ $? = 0 ] || exit 1
    plutil -lint "$GGDIR/EFI/OC/config.plist"; exit 0 ;;
  airport-undo)
    B="$GGDIR/EFI/OC/config.plist.bak-airport"
    OLDK=$(ls -d "$GGDIR"/EFI/OC/Backups/AirportItlwmTahoe-*.kext 2>/dev/null | tail -1)
    [ -f "$B" ] && [ -n "$OLDK" ] || { echo "No airport backup found (config.plist.bak-airport and EFI/OC/Backups/AirportItlwmTahoe-*.kext)."; exit 1; }
    rm -rf "$GGDIR/EFI/OC/Kexts/AirportItlwmTahoe.kext"; cp -R "$OLDK" "$GGDIR/EFI/OC/Kexts/AirportItlwmTahoe.kext"
    cp "$B" "$GGDIR/EFI/OC/config.plist" && plutil -lint "$GGDIR/EFI/OC/config.plist"
    echo "Previous AirportItlwm restored from $(basename "$OLDK")."; exit 0 ;;
  simplehda\ *)
    NEW="${ARGS#simplehda }"
    [ -d "$NEW" ] || { echo "Folder not found: $NEW  (give the path to the SimpleHDA.kext folder)"; exit 1; }
    ID=$(plutil -extract CFBundleIdentifier raw "$NEW/Contents/Info.plist" 2>/dev/null)
    VER=$(plutil -extract CFBundleVersion raw "$NEW/Contents/Info.plist" 2>/dev/null)
    [ "$ID" = "cn.laobamac.SimpleHDA" ] || { echo "That is not laobamac's SimpleHDA (bundle id: ${ID:-none})."; exit 1; }
    OLDV=$(plutil -extract CFBundleVersion raw "$GGDIR/EFI/OC/Kexts/SimpleHDA.kext/Contents/Info.plist" 2>/dev/null)
    mkdir -p "$GGDIR/EFI/OC/Backups"
    rm -rf "$GGDIR/EFI/OC/Backups/SimpleHDA-${OLDV:-old}.kext"
    mv "$GGDIR/EFI/OC/Kexts/SimpleHDA.kext" "$GGDIR/EFI/OC/Backups/SimpleHDA-${OLDV:-old}.kext" 2>/dev/null
    cp -R "$NEW" "$GGDIR/EFI/OC/Kexts/SimpleHDA.kext" && echo "SimpleHDA ${OLDV:-?} replaced by $VER (old copy kept in EFI/OC/Backups)."
    exit 0 ;;
esac

if [ "$ARGS" = "restore" ]; then
  B="$GGDIR/EFI/OC/config.plist.bak-kexts"
  [ -f "$B" ] || { echo "No backup found ($B). Nothing to restore."; exit 1; }
  cp "$B" "$GGDIR/EFI/OC/config.plist" && plutil -lint "$GGDIR/EFI/OC/config.plist"
  echo "Restored the Golden Gate config from config.plist.bak-kexts."
  exit 0
fi

[ -n "$THDIR" ] || { echo "Could not find your Tahoe EFI (looked for AirportItlwmTahoe.kext / Lilu.kext)."; exit 1; }

GG_DIR="$GGDIR" TH_DIR="$THDIR" GG_ARGS="$ARGS" python3 - <<'PY'
import os, sys, shutil, copy, plistlib

gg = os.environ["GG_DIR"]; th = os.environ["TH_DIR"]; args = os.environ["GG_ARGS"].split()
GROUPS = {
    "wifi":  ["AirportItlwmTahoe.kext"],
    "audio": ["AppleALC.kext", "SimpleHDA.kext"],
    "bt":    ["IntelBluetoothFirmware.kext", "IntelBTPatcher.kext", "BlueToolFixup.kext"],
    "eth":   ["RealtekRTL8111.kext"],
}
unknown = [a for a in args if a not in GROUPS]
if unknown:
    sys.exit("Unknown group(s): %s. Use: wifi audio bt eth restore" % " ".join(unknown))

gg_cfg = os.path.join(gg, "EFI/OC/config.plist")
th_cfg = os.path.join(th, "EFI/OC/config.plist")
if not os.path.exists(th_cfg):
    sys.exit("Tahoe config.plist not found at " + th_cfg)
bak = gg_cfg + ".bak-kexts"
if not os.path.exists(bak):
    shutil.copy2(gg_cfg, bak)
    print("Backup saved: config.plist.bak-kexts (the first backup is never overwritten).")

with open(gg_cfg, "rb") as f: cfg = plistlib.load(f)
with open(th_cfg, "rb") as f: thc = plistlib.load(f)
add = cfg["Kernel"]["Add"]
th_add = thc.get("Kernel", {}).get("Add", [])
have = {k.get("BundlePath") for k in add}

def entries_for(name):
    found = [e for e in th_add if e.get("BundlePath") == name or str(e.get("BundlePath", "")).startswith(name + "/")]
    out = []
    for e in found:
        e = copy.deepcopy(e)
        e["MinKernel"] = ""; e["MaxKernel"] = ""      # Tahoe limits would hide the kext on Darwin 27
        e["Enabled"] = True
        out.append(e)
    if out:
        return out
    info = plistlib.load(open(os.path.join(th, "EFI/OC/Kexts", name, "Contents/Info.plist"), "rb"))
    exe = info.get("CFBundleExecutable", name[:-5])
    return [{"Arch": "Any", "BundlePath": name, "Comment": "", "Enabled": True,
             "ExecutablePath": "Contents/MacOS/" + exe, "MaxKernel": "", "MinKernel": "",
             "PlistPath": "Contents/Info.plist"}]

added, skipped = [], []
for group in args:
    for name in GROUPS[group]:
        src = os.path.join(th, "EFI/OC/Kexts", name)
        if not os.path.isdir(src):
            skipped.append("%s (not in your Tahoe EFI)" % name); continue
        dst = os.path.join(gg, "EFI/OC/Kexts", name)
        shutil.copytree(src, dst, dirs_exist_ok=True)
        for e in entries_for(name):
            if e["BundlePath"] in have:
                skipped.append("%s (already listed)" % e["BundlePath"]); continue
            add.append(e); have.add(e["BundlePath"]); added.append(e["BundlePath"])

# audio device properties from the Tahoe config, if any
if "audio" in args:
    th_dp = thc.get("DeviceProperties", {}).get("Add", {})
    gg_dp = cfg.setdefault("DeviceProperties", {}).setdefault("Add", {})
    for path, props in th_dp.items():
        if "pci(0x1f,0x3)" in path.lower():
            gg_dp.setdefault(path, {}).update(props)
            print("Copied audio device properties for %s: %s" % (path, ", ".join(sorted(props)) or "(none)"))

    GUID = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
    th_ba = thc.get("NVRAM", {}).get("Add", {}).get(GUID, {}).get("boot-args", "")
    alcid = [t for t in str(th_ba).split() if t.startswith("alcid=")]
    gg_nv = cfg.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault(GUID, {})
    gg_ba = str(gg_nv.get("boot-args", ""))
    if alcid and "alcid=" not in gg_ba:
        gg_nv["boot-args"] = (gg_ba + " " + alcid[0]).strip()
        print("Added boot-arg %s (from your Tahoe config)." % alcid[0])
    elif alcid:
        print("Golden Gate already has an alcid= boot-arg; left as is.")
    else:
        print("Your Tahoe config has no alcid= boot-arg (layout comes from device properties).")

with open(gg_cfg, "wb") as f: plistlib.dump(cfg, f, sort_keys=False)
print("Added to Kernel > Add:", ", ".join(added) or "nothing new")
for s in skipped: print("Skipped:", s)
PY
RC=$?
[ $RC = 0 ] || { echo "Failed (exit $RC). Your Tahoe EFI was not touched. If unsure about the Golden Gate config, run: sudo bash $0 restore"; exit $RC; }

plutil -lint "$GGDIR/EFI/OC/config.plist"
echo
echo "Done. Boot the Golden Gate SSD. To check what loaded, in Terminal there:"
echo "  kmutil showloaded --no-kernel | grep -i -E 'itlwm|HDA|Bluetooth|Realtek'"
echo "If it fails to boot, start your Tahoe and run:  sudo bash $0 restore"
