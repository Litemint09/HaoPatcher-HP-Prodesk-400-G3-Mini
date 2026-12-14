#!/bin/bash
# gg-metal-plugin.sh - let macOS 27's Metal compiler service load Intel's compiler plugin. Run on a working macOS
# (your Tahoe) with the Golden Gate SSD attached.
#
#   sudo bash gg-metal-plugin.sh check     read-only: what is the plugin's CPU label now?
#   sudo bash gg-metal-plugin.sh apply     relabel x86_64h -> x86_64, ad-hoc sign, make a boot snapshot
#   sudo bash gg-metal-plugin.sh revert    put the original file back
#
# The problem (found in the SSD's logs once private log data was switched on):
#   MTLCompilerService: Failed to dlopen compiler plugin ... (mach-o file, but is an incompatible architecture
#   (have 'x86_64h', need 'x86_64'))
# macOS 27's compiler service runs as plain x86_64; Tahoe's Intel plugin is Haswell-only (x86_64h). Every compile
# request aborted the service, WindowServer died with "Metal failed to build render pipeline", and the userspace
# watchdog then panicked the machine. The fix changes ONE header field (cpusubtype 8 -> 3) of one file and
# re-signs it. A Haswell-or-newer CPU runs the code unchanged.
#
# Two traps this script handles (both cost the author several reboots):
#   * the host mounts the SSD's system volume read-only  -> mount -uw
#   * a system-volume edit is thrown away at boot unless a new snapshot is blessed -> bless --create-snapshot

MODE="${1:-}"
R="${GG_SYS:-/Volumes/macOS}"
F="$R/System/Library/Extensions/AppleIntelGraphicsShared.bundle/Contents/MacOS/libMTLIGCCompilerPlugin.dylib"
BACKUP="${GG_BACKUP:-$HOME/gg-orig}/libMTLIGCCompilerPlugin.dylib.orig"
CS="${GG_CODESIGN:-codesign}"
TEST="${GG_TEST:-0}"

if [ "$TEST" != 1 ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $MODE"; exit 1; }
  diskutil mount disk3s2 >/dev/null 2>&1
fi
[ -f "$F" ] || { echo "Plugin not found at $F. Mount the SSD's system volume (diskutil list; diskutil mount ...)."; exit 1; }

subtype() { python3 - "$1" <<'PY'
import struct, sys
b = open(sys.argv[1], "rb").read(12)
magic, cpu, sub = struct.unpack("<III", b)
if magic != 0xFEEDFACF: print("not-thin-macho")
elif cpu != 0x01000007: print("not-x86_64")
else: print({3: "x86_64", 8: "x86_64h"}.get(sub & 0xFFFFFF, "subtype-%d" % (sub & 0xFFFFFF)))
PY
}
snapshot() {
  if [ "$TEST" = 1 ]; then echo "(test mode: snapshot skipped)"; return; fi
  sync; bless --folder "$R/System/Library/CoreServices" --bootefi --create-snapshot; echo "bless exit: $?"
}

CUR=$(subtype "$F")
echo "Plugin: $F"
echo "CPU label now: $CUR"

case "$MODE" in
  check) echo "x86_64h = will be refused by the macOS 27 compiler service; x86_64 = already fixed."; echo "Nothing was changed." ;;
  apply)
    [ "$CUR" = x86_64 ] && { echo "Already x86_64. Nothing to do."; exit 0; }
    [ "$CUR" = x86_64h ] || { echo "Unexpected label '$CUR'; not touching it."; exit 2; }
    [ "$TEST" = 1 ] || mount -uw "$R"
    mkdir -p "$(dirname "$BACKUP")"; [ -f "$BACKUP" ] || cp -p "$F" "$BACKUP"
    echo "Original saved to $BACKUP"
    [ "$TEST" = 1 ] || chflags norestricted "$F" 2>/dev/null
    printf '\x03' | dd of="$F" bs=1 seek=8 count=1 conv=notrunc 2>/dev/null || { echo "Write failed (volume still read-only?)"; exit 1; }
    "$CS" -f -s - "$F" >/dev/null 2>&1 || echo "WARNING: ad-hoc signing failed"
    [ "$TEST" = 1 ] || chflags restricted "$F" 2>/dev/null
    NEW=$(subtype "$F"); echo "CPU label after: $NEW"
    [ "$NEW" = x86_64 ] || { echo "The change did not take effect."; exit 1; }
    snapshot
    echo "Done. After booting, MTLCompilerService should log 'Compilation SUCCESS' instead of 'Failed to dlopen compiler plugin'."
    ;;
  revert)
    [ -f "$BACKUP" ] || { echo "No backup at $BACKUP"; exit 1; }
    [ "$TEST" = 1 ] || mount -uw "$R"
    [ "$TEST" = 1 ] || chflags norestricted "$F" 2>/dev/null
    cp -p "$BACKUP" "$F"; [ "$TEST" = 1 ] || chflags restricted "$F" 2>/dev/null
    echo "Restored. CPU label: $(subtype "$F")"; snapshot ;;
  *) echo "Usage: sudo bash $0 check | apply | revert"; exit 1 ;;
esac
