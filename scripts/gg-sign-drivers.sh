#!/bin/bash
# gg-sign-drivers.sh - give the Intel KBL userspace driver binaries on the Golden Gate SSD an ad-hoc signature.
# Run on your TAHOE with the SSD attached.
#
#   sudo bash gg-sign-drivers.sh check      read-only: which driver binaries are unsigned?
#   sudo bash gg-sign-drivers.sh apply      back them up, sign the unsigned ones (ad hoc), make a boot snapshot
#   sudo bash gg-sign-drivers.sh revert     put the original (unsigned) files back
#
# Why: Finder, MenuBarAgent, loginwindow, ControlCenter, NotificationCenter, the Dock helper, TextInputMenuAgent
# (and Terminal) all failed to load /System/Library/Extensions/AppleIntelKBLGraphicsMTLDriver.bundle with:
#   "code signature ... not valid for use in process: mapped file has no cdhash, completely unsigned?
#    Code has to be at least ad-hoc signed."
# The driver executables in the image were cut out of Tahoe's cache and carry no signature. Without the driver
# an app has no Metal device of its own, so anything it draws with Metal (Terminal's text) does not appear.
# Only files under the KBL / shared graphics *.bundle folders are touched; kext executables are not.

MODE="${1:-}"
R="${GG_SYS:-/Volumes/macOS}"
EXT="$R/System/Library/Extensions"
BACKUP="${GG_BACKUP:-$HOME/gg-orig/drivers}"
CS="${GG_CODESIGN:-codesign}"
TEST="${GG_TEST:-0}"

if [ "$TEST" != 1 ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $MODE"; exit 1; }
  diskutil mount disk3s2 >/dev/null 2>&1
fi
[ -d "$EXT" ] || { echo "Golden Gate Extensions folder not found at $EXT. Mount the SSD's system volume first."; exit 1; }

is_macho() { case "$(od -An -tx1 -N4 "$1" 2>/dev/null | tr -d ' \n')" in cffaedfe|cafebabe|feedfacf|bebafeca) return 0 ;; *) return 1 ;; esac; }
is_unsigned() { "$CS" -dv "$1" 2>&1 | grep -q "not signed at all"; }

FILES=()
while IFS= read -r f; do
  [ -f "$f" ] && [ ! -L "$f" ] && is_macho "$f" && FILES+=("$f")
done < <(find "$EXT"/AppleIntelKBL*.bundle "$EXT"/AppleIntelGraphicsShared.bundle -type f \( -path "*/Contents/MacOS/*" -o -name "*.dylib" \) 2>/dev/null | sort)

UNSIGNED=()
echo "Mach-O files found in the Intel KBL / shared graphics bundles: ${#FILES[@]}"
for f in "${FILES[@]}"; do
  rel="${f#"$EXT"/}"
  if is_unsigned "$f"; then echo "  UNSIGNED  $rel"; UNSIGNED+=("$f"); else echo "  signed    $rel"; fi
done
echo "Unsigned: ${#UNSIGNED[@]}"

snapshot() {
  if [ "$TEST" = 1 ]; then echo "(test mode: snapshot skipped)"; return; fi
  sync; bless --folder "$R/System/Library/CoreServices" --bootefi --create-snapshot; echo "bless exit: $?"
}

case "$MODE" in
  check) echo; echo "Nothing was changed." ;;
  apply)
    [ "${#UNSIGNED[@]}" -gt 0 ] || { echo "Nothing to sign."; exit 0; }
    [ "$TEST" = 1 ] || mount -uw "$R"
    mkdir -p "$BACKUP"
    for f in "${UNSIGNED[@]}"; do
      rel="${f#"$EXT"/}"; dst="$BACKUP/$rel"
      mkdir -p "$(dirname "$dst")"; [ -f "$dst" ] || cp -p "$f" "$dst"
      [ "$TEST" = 1 ] || chflags norestricted "$f" 2>/dev/null
      if "$CS" -f -s - "$f" >/dev/null 2>&1 && ! is_unsigned "$f"; then echo "  signed now  $rel"; else echo "  FAILED      $rel"; fi
      [ "$TEST" = 1 ] || chflags restricted "$f" 2>/dev/null
    done
    echo "Originals saved under $BACKUP"
    snapshot
    echo "Done. Boot Golden Gate, then check that the driver errors are gone (gg-offline.sh dlerrors) and try Terminal."
    echo "Undo with: sudo bash $0 revert"
    ;;
  revert)
    [ -d "$BACKUP" ] || { echo "No backup folder at $BACKUP."; exit 1; }
    [ "$TEST" = 1 ] || mount -uw "$R"
    n=0
    while IFS= read -r b; do
      rel="${b#"$BACKUP"/}"; t="$EXT/$rel"
      [ "$TEST" = 1 ] || chflags norestricted "$t" 2>/dev/null
      cp -p "$b" "$t" && n=$((n+1))
      [ "$TEST" = 1 ] || chflags restricted "$t" 2>/dev/null
    done < <(find "$BACKUP" -type f | sort)
    echo "Restored $n original file(s)."
    snapshot
    ;;
  *) echo "Usage: sudo bash $0 check | apply | revert"; exit 1 ;;
esac
