#!/bin/bash
# gg-dock-unit.sh - install the SkyLight "Dock button state" interface unit on the Golden Gate SSD (run on TAHOE).
#
#   sudo bash gg-dock-unit.sh check                   read-only: is the runtime there, and what would change?
#   sudo bash gg-dock-unit.sh apply                   install the Dock unit (fixes Dock magnification / edge reveal)
#   sudo bash gg-dock-unit.sh apply --with-option     the larger unit that also fixes the Option key in WindowManager
#   sudo bash gg-dock-unit.sh revert                  remove it again
#
# What it is: the macOS 27 Dock is an arm64 program that HAO translates. It tests the whole return register of
# CGSInputButtonState, but Intel SkyLight only sets the low byte, so the Dock sees phantom "mouse button pressed"
# and skips magnification. The fix is a 155-byte data file (an HAO interface unit bound to SkyLight's UUID
# 21acabfa-b6cc-3ec9-a3cf-6d4d6b637f5a) that tells HAO to zero-extend that byte. It contains no Apple code.
# Found by StefanAlMare (GoldenGate-MBP91) and reused by KGP (HAO-X299). The bytes below were regenerated here
# and checked against their published SHA-256 values.
# A unit only applies to a library with that exact UUID. If your SkyLight has another UUID it is simply unused.

MODE="${1:-}"; OPT="${2:-}"
R="${GG_SYS:-/Volumes/macOS}"
UUID="21acabfab6cc3ec9a3cf6d4d6b637f5a"
DIR="$R/usr/lib/hao/if"
TARGET="$DIR/$UUID"
BACKUP_DIR="${GG_BACKUP:-$HOME/gg-orig}"
TEST="${GG_TEST:-0}"
DOCK_SHA="a0bb9d28b8c3b030cbebd2b995d4470269e7c3955ff208b2f7fc5a1ded520a1f"
OPT_SHA="cd2a77b0e61af60abd4c23e860809aad0af4837dc81886a600831379c2546b3f"
DOCK_B64="SEFPSUYwMQACAAAAQAAAACGsq/q2zD7Jo89tTWtjf1oCAAAAGAAAAHAAAAArAAAAmwAAAAAAAACDElIPutPlSwEAAAAAAAAAAAAAAAAAAAAAAAJDAAAAABYAAAAAAAAAAAAAAAAAAAAAAAJDAAAAAABfQ0dTSW5wdXRCdXR0b25TdGF0ZQBfU0xTSW5wdXRCdXR0b25TdGF0ZQA="
OPT_B64="SEFPSUYwMQACAAAAQAAAACGsq/q2zD7Jo89tTWtjf1oEAAAAGAAAAKAAAABfAAAA/wAAAAAAAADWMjNJW9zVmQEAAAAAAAAAAAAAAAAAAAAAAAJDAAAAABYAAAAAAAAAAAAAAAAAAAAAAAJDAAAAADAAAAAAAAAAAAAAAAAAAAAAAAJDAAAAAEUAAAAAAAAAAAAAAAAAAAAAAAJDAAAAAABfQ0dTSW5wdXRCdXR0b25TdGF0ZQBfQ0dTSW5wdXRNb2RpZmllcktleVN0YXRlAF9TTFNJbnB1dEJ1dHRvblN0YXRlAF9TTFNJbnB1dE1vZGlmaWVyS2V5U3RhdGUA"

sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

if [ "$TEST" != 1 ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $MODE"; exit 1; }
  diskutil mount disk3s2 >/dev/null 2>&1
fi
[ -d "$R/usr/lib/hao" ] || { echo "No HAO runtime folder at $R/usr/lib/hao. Is the Golden Gate system volume mounted?"; exit 1; }

WANT_B64="$DOCK_B64"; WANT_SHA="$DOCK_SHA"; LABEL="Dock"
if [ "$OPT" = "--with-option" ]; then WANT_B64="$OPT_B64"; WANT_SHA="$OPT_SHA"; LABEL="Dock + Option key"; fi
TMPU="$(mktemp /tmp/gg-unit.XXXXXX)"
trap 'rm -f "$TMPU"' EXIT
printf '%s' "$WANT_B64" | base64 -d > "$TMPU" 2>/dev/null || printf '%s' "$WANT_B64" | base64 -D > "$TMPU"
[ "$(sha "$TMPU")" = "$WANT_SHA" ] || { echo "Internal check failed: the embedded unit does not match its reference hash."; exit 1; }

snapshot() {
  if [ "$TEST" = 1 ]; then echo "(test mode: snapshot skipped)"; return; fi
  sync; bless --folder "$R/System/Library/CoreServices" --bootefi --create-snapshot; echo "bless exit: $?"
}

report() {
  echo "Unit to install     : $LABEL ($(wc -c < "$TMPU" | tr -d ' ') bytes, sha256 ${WANT_SHA:0:16}... = published reference)"
  LH="$R/usr/lib/hao/libhao.dylib"
  if [ -f "$LH" ]; then
    if grep -a -q "usr/lib/hao/if" "$LH"; then echo "Runtime (libhao)    : reads interface units from /usr/lib/hao/if  [OK]"
    else echo "Runtime (libhao)    : no reference to /usr/lib/hao/if found. This image's runtime may not read units; the file could do nothing."; fi
    if grep -a -q "HAOIF01" "$LH"; then echo "Unit format         : HAOIF01 supported  [OK]"; else echo "Unit format         : HAOIF01 marker not found in libhao (uncertain)."; fi
  else
    echo "Runtime (libhao)    : $LH not found."
  fi
  if [ -d "$DIR" ]; then echo "Existing units      : $(ls "$DIR" 2>/dev/null | wc -l | tr -d ' ') file(s) in $DIR"; ls -la "$DIR" 2>/dev/null | tail -n +4 | sed 's/^/                      /'; else echo "Unit folder         : $DIR does not exist yet (apply will create it)"; fi
  if [ -f "$TARGET" ]; then
    echo "SkyLight unit now   : present, sha256 $(sha "$TARGET")"
  else
    echo "SkyLight unit now   : not installed"
  fi
}

case "$MODE" in
  check) report; echo; echo "Nothing was changed." ;;
  apply)
    report; echo
    if [ -f "$TARGET" ]; then
      CUR=$(sha "$TARGET")
      if [ "$CUR" = "$WANT_SHA" ]; then echo "Already installed. Nothing to do."; exit 0; fi
      if [ "$CUR" != "$DOCK_SHA" ] && [ "$CUR" != "$OPT_SHA" ]; then
        echo "A different unit already exists for this UUID. Keeping it. Run 'revert' first if you want to replace it."; exit 2
      fi
    fi
    [ "$TEST" = 1 ] || mount -uw "$R"
    mkdir -p "$BACKUP_DIR"
    if [ -f "$TARGET" ]; then cp -p "$TARGET" "$BACKUP_DIR/hao-if-$UUID.orig"; echo "Previous unit saved to $BACKUP_DIR/hao-if-$UUID.orig"; fi
    mkdir -p "$DIR"; chmod 755 "$DIR"; chown root:wheel "$DIR" 2>/dev/null
    cp "$TMPU" "$TARGET" || { echo "Copy failed (is the volume writable?)"; exit 1; }
    chmod 0644 "$TARGET"; chown root:wheel "$TARGET" 2>/dev/null
    [ "$(sha "$TARGET")" = "$WANT_SHA" ] && echo "Installed and verified: $TARGET" || { echo "Verification FAILED."; exit 1; }
    snapshot
    echo "Done. Boot Golden Gate, log in, and hover over the Dock. Undo with: sudo bash $0 revert"
    ;;
  revert)
    [ -f "$TARGET" ] || { echo "No unit installed at $TARGET. Nothing to revert."; exit 0; }
    [ "$TEST" = 1 ] || mount -uw "$R"
    if [ -f "$BACKUP_DIR/hao-if-$UUID.orig" ]; then cp -p "$BACKUP_DIR/hao-if-$UUID.orig" "$TARGET"; echo "Previous unit restored."; else rm -f "$TARGET"; echo "Unit removed."; fi
    snapshot
    ;;
  *) echo "Usage: sudo bash $0 check | apply [--with-option] | revert"; exit 1 ;;
esac
