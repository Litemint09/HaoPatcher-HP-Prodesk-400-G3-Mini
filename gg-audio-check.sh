#!/bin/bash
# gg-audio-check.sh - READ-ONLY. Why is there no sound in Golden Gate? Run on your TAHOE with the SSD attached.
#
#   sudo bash gg-audio-check.sh
#
# Writes ~/Desktop/gg-audio-check.txt - upload that file. It changes nothing.
# It compares what makes SimpleHDA work on your Tahoe (kexts, HAL plug-in, config) with what the Golden Gate SSD has.
# The Golden Gate registry showed SimpleHDAState=stack-registered but SimpleHDAHALMode=not-installed.

OUT="${OUT_FILE:-$HOME/Desktop/gg-audio-check.txt}"
R="${GG_SYS:-/Volumes/macOS}"
D="${GG_DATA:-/Volumes/macOS - Data}"
GGDIR=""; THDIR=""; MOUNTED=""

cleanup() { cd / 2>/dev/null; for m in $MOUNTED; do umount "$m" 2>/dev/null || diskutil unmount force "$m" >/dev/null 2>&1; done; }
trap cleanup EXIT

if [ -n "${GG_TEST_GG:-}" ]; then
  GGDIR="$GG_TEST_GG"; THDIR="$GG_TEST_TAHOE"
else
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0"; exit 1; }
  diskutil mount disk3s2 >/dev/null 2>&1; diskutil mount disk3s1 >/dev/null 2>&1
  for DEV in $(diskutil list | awk '$2=="EFI" {print $NF}'); do
    MP=$(mount | awk -v d="/dev/$DEV" '$1==d {print $3}')
    if [ -z "$MP" ]; then
      MP="/tmp/gg-audio-$DEV"; mkdir -p "$MP"
      mount -t msdos -o rdonly "/dev/$DEV" "$MP" 2>/dev/null || { rmdir "$MP" 2>/dev/null; continue; }
      MOUNTED="$MOUNTED $MP"
    fi
    if [ -d "$MP/EFI/OC/Kexts/HaoExec.kext" ] || [ -d "$MP/EFI/OC/Kexts/IntelCommpage.kext" ]; then GGDIR="$MP"
    elif [ -d "$MP/EFI/OC/Kexts/SimpleHDA.kext" ] || [ -d "$MP/EFI/OC/Kexts/Lilu.kext" ]; then THDIR="$MP"; fi
  done
fi

: > "$OUT"
section() { printf '\n===== %s =====\n' "$1" >> "$OUT"; }
run() { section "$1"; shift; ( "$@" ) >> "$OUT" 2>&1; }
plkeys() { plutil -p "$1" 2>/dev/null | grep -E 'CFBundleIdentifier|CFBundleVersion|CFBundleExecutable|OSBundleLibraries|as\.vit9696|com\.apple\.iokit|com\.apple\.kpi|IOClass|IOProviderClass|IOPCIClassMatch|IOPCIMatch|HAL|Plug|driver' | head -40; }

echo "Tahoe EFI: ${THDIR:-NOT FOUND}   Golden Gate EFI: ${GGDIR:-NOT FOUND}" >> "$OUT"

run "TAHOE: CoreAudio HAL plug-ins (where a SimpleHDA driver would live)" ls -la /Library/Audio/Plug-Ins/HAL/
run "TAHOE: anything named *SimpleHDA* or *HDA* outside the EFI" sh -c 'find /Library /Applications /usr/local "$HOME" -maxdepth 7 \( -iname "*SimpleHDA*" -o -iname "*HDA*.driver" -o -iname "*HDA*.plugin" \) 2>/dev/null | head -30'

if [ -n "$THDIR" ]; then
  K="$THDIR/EFI/OC/Kexts"
  run "TAHOE EFI: SimpleHDA.kext contents" sh -c "find '$K/SimpleHDA.kext' | head -60"
  run "TAHOE EFI: SimpleHDA Info.plist (key lines)" sh -c "$(declare -f plkeys); plkeys '$K/SimpleHDA.kext/Contents/Info.plist'"
  run "TAHOE EFI: AppleALC present? version" sh -c "ls -d '$K'/AppleALC.kext 2>&1; plutil -p '$K/AppleALC.kext/Contents/Info.plist' 2>/dev/null | grep -E 'CFBundleVersion|CFBundleShortVersionString'"
  run "TAHOE EFI config: boot-args, audio device properties, audio kexts in order" sh -c "python3 - <<'PY'
import plistlib
c = plistlib.load(open('$THDIR/EFI/OC/config.plist','rb'))
g = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
print('boot-args:', c.get('NVRAM',{}).get('Add',{}).get(g,{}).get('boot-args',''))
for p, props in c.get('DeviceProperties',{}).get('Add',{}).items():
    if '1f,0x3' in p.lower() or 'audio' in p.lower():
        print('audio props at', p, {k:(v.hex() if isinstance(v,bytes) else v) for k,v in props.items()})
print('kexts:')
for k in c['Kernel']['Add']:
    if any(w in k['BundlePath'] for w in ('Lilu','HDA','ALC','Cryptex')): print('  ', k['BundlePath'], 'enabled=%s min=%r max=%r' % (k.get('Enabled'), k.get('MinKernel'), k.get('MaxKernel')))
PY"
fi

if [ -n "$GGDIR" ]; then
  K="$GGDIR/EFI/OC/Kexts"
  run "GOLDEN GATE EFI: SimpleHDA.kext contents" sh -c "find '$K/SimpleHDA.kext' 2>&1 | head -60"
  if [ -n "$THDIR" ]; then
    run "GOLDEN GATE EFI vs TAHOE EFI: is SimpleHDA.kext identical?" sh -c "diff -rq '$THDIR/EFI/OC/Kexts/SimpleHDA.kext' '$K/SimpleHDA.kext' && echo identical"
  fi
  run "GOLDEN GATE EFI: boot-args and audio-related entries" sh -c "python3 - <<'PY'
import plistlib
c = plistlib.load(open('$GGDIR/EFI/OC/config.plist','rb'))
g = '7C436110-AB2A-4BBB-A880-FE41995C9F82'
print('boot-args:', c.get('NVRAM',{}).get('Add',{}).get(g,{}).get('boot-args',''))
for p, props in c.get('DeviceProperties',{}).get('Add',{}).items(): print('device properties at', p, sorted(props))
for k in c['Kernel']['Add']:
    if any(w in k['BundlePath'] for w in ('Lilu','HDA','ALC','Cryptex','HaoExec')): print('  ', k['BundlePath'], 'enabled=%s' % k.get('Enabled'))
PY"
fi

run "GOLDEN GATE system volume: audio / HDA kexts on disk (AppleALC patches AppleHDA, so this matters)" sh -c "ls '$R/System/Library/Extensions' 2>&1 | grep -i -E 'hda|audio|alc' ; echo '--- count of Extensions entries:' ; ls '$R/System/Library/Extensions' 2>/dev/null | wc -l"
run "GOLDEN GATE system volume: HAL plug-ins in /System/Library/Audio/Plug-Ins/HAL" sh -c "ls -la '$R/System/Library/Audio/Plug-Ins/HAL' 2>&1"
run "GOLDEN GATE data volume: HAL plug-ins in /Library/Audio/Plug-Ins/HAL" sh -c "ls -la '$D/Library/Audio/Plug-Ins/HAL' 2>&1"

echo "Report written to: $OUT"
echo "Upload that file in the chat."
