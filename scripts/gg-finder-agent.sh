#!/bin/bash
# gg-finder-agent.sh - swap the Golden Gate icon agent for your Tahoe's Apple-signed Intel one (run on TAHOE).
#
#   sudo bash gg-finder-agent.sh check            read-only: compare the two agents, change nothing
#   sudo bash gg-finder-agent.sh apply            do the swap, clear the SSD's icon caches, make a boot snapshot
#   sudo bash gg-finder-agent.sh apply --force    same, even if your Tahoe's agent is not the verified build
#   sudo bash gg-finder-agent.sh revert           put the original Golden Gate agent back
#
# Why: Finder's CPU reports show it looping in IconServices (_ISRetryRequest / generateImageWithDescriptor).
# The MacBook (StefanAlMare) and X299 (KGP) projects both restored icon rendering by replacing
# /System/Library/CoreServices/iconservicesagent with the Apple-signed Intel agent from Tahoe.
# Their verified agent comes from Tahoe 25G422 (SHA-256 below). Yours may be a different build.

MODE="${1:-}"; FORCE="${2:-}"
R="${GG_SYS:-/Volumes/macOS}"
D="${GG_DATA:-/Volumes/macOS - Data}"
REL="System/Library/CoreServices/iconservicesagent"
TAHOE_AGENT="${GG_TAHOE_AGENT:-/$REL}"
KNOWN_DONOR="0c34b609f914b0f1e1e263268528e04715ce59d4de34770cba3af1d40d752de8"   # verified Tahoe 25G422 agent
KNOWN_STOCK="ecc6bb528fe4d2f012130b0e9a830be35e87d2c117f995018772740226266c0c"   # stock 26B131 agent
BACKUP_DIR="${GG_BACKUP:-$HOME/gg-orig}"
TEST="${GG_TEST:-0}"

sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'; else sha256sum "$1" | awk '{print $1}'; fi; }

if [ "$TEST" != 1 ]; then
  [ "$(id -u)" = 0 ] || { echo "Please run with sudo:  sudo bash $0 $MODE"; exit 1; }
  diskutil mount disk3s2 >/dev/null 2>&1; diskutil mount disk3s1 >/dev/null 2>&1
fi
[ -f "$R/$REL" ] || { echo "Golden Gate agent not found at $R/$REL. Attach the SSD and mount its system volume."; exit 1; }
[ -f "$TAHOE_AGENT" ] || { echo "Your Tahoe agent is missing at $TAHOE_AGENT."; exit 1; }

GG_SHA=$(sha "$R/$REL"); TH_SHA=$(sha "$TAHOE_AGENT")

report() {
  echo "Golden Gate agent : $GG_SHA"
  [ "$GG_SHA" = "$KNOWN_STOCK" ] && echo "                    = stock macOS 27 (26B131) agent, as expected"
  [ "$GG_SHA" = "$TH_SHA" ] && echo "                    = already identical to your Tahoe's agent"
  echo "Your Tahoe agent  : $TH_SHA"
  if [ "$TH_SHA" = "$KNOWN_DONOR" ]; then
    echo "                    = the VERIFIED donor used by the MacBook and X299 projects"
  else
    echo "                    DIFFERS from the verified donor ($KNOWN_DONOR)."
    echo "                    Your Tahoe is a different build, so this exact file is untested for the swap."
  fi
  if [ "$TEST" != 1 ]; then
    echo "Architectures     : $(lipo -info "$TAHOE_AGENT" 2>&1 | sed 's/.*: //')"
    if codesign --verify --strict --architecture x86_64 -R '=anchor apple and identifier "com.apple.iconservicesagent"' "$TAHOE_AGENT" 2>/dev/null; then
      echo "Signature         : valid Apple signature, identifier com.apple.iconservicesagent (x86_64)"
    else
      echo "Signature         : did NOT verify as Apple's iconservicesagent for x86_64. Do not use it."
    fi
  fi
}

clear_caches() {
  GG_DATA_DIR="$D" python3 - <<'PY'
import os, glob, shutil, time
d = os.environ["GG_DATA_DIR"]
bak = os.path.join(d, "private/var/GG-IconCache-Backup", time.strftime("%Y%m%d-%H%M%S"))
moved = 0
for pat in ("private/var/folders/*/*/C/com.apple.iconservices*", "private/var/folders/*/*/C/com.apple.dock.iconcache"):
    for p in glob.glob(os.path.join(d, pat)):
        dst = os.path.join(bak, os.path.relpath(p, d))
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.move(p, dst); moved += 1
print("icon caches moved aside: %d%s" % (moved, " (backup: %s)" % bak if moved else ""))
PY
}

snapshot() {
  if [ "$TEST" = 1 ]; then echo "(test mode: snapshot skipped)"; return; fi
  sync
  bless --folder "$R/System/Library/CoreServices" --bootefi --create-snapshot; echo "bless exit: $?"
}

case "$MODE" in
  check)
    report
    echo; echo "Nothing was changed."
    ;;
  apply)
    report; echo
    if [ "$TH_SHA" != "$KNOWN_DONOR" ] && [ "$FORCE" != "--force" ]; then
      echo "Stopping: your Tahoe's agent is not the verified build. Run 'check' and send me the output,"
      echo "or add --force to try it anyway (it is reversible with 'revert')."
      exit 2
    fi
    if [ "$TEST" != 1 ] && ! codesign --verify --strict --architecture x86_64 -R '=anchor apple and identifier "com.apple.iconservicesagent"' "$TAHOE_AGENT" 2>/dev/null; then
      echo "Stopping: the Tahoe agent did not verify as Apple's."; exit 2
    fi
    [ "$TEST" = 1 ] || mount -uw "$R"
    mkdir -p "$BACKUP_DIR"
    [ -f "$BACKUP_DIR/iconservicesagent.orig" ] || cp -p "$R/$REL" "$BACKUP_DIR/iconservicesagent.orig"
    echo "Original agent saved to $BACKUP_DIR/iconservicesagent.orig"
    [ "$TEST" = 1 ] || chflags norestricted "$R/$REL" 2>/dev/null
    cp "$TAHOE_AGENT" "$R/$REL" || { echo "Copy failed (is the volume writable?)"; exit 1; }
    chmod 0755 "$R/$REL"; chown root:wheel "$R/$REL" 2>/dev/null
    [ "$TEST" = 1 ] || chflags restricted "$R/$REL" 2>/dev/null
    NEW=$(sha "$R/$REL")
    [ "$NEW" = "$TH_SHA" ] && echo "Swap verified: the SSD now has your Tahoe's agent ($NEW)." || { echo "Swap check FAILED (hash $NEW)."; exit 1; }
    clear_caches
    snapshot
    echo "Done. Boot Golden Gate and give it a few minutes. Undo with: sudo bash $0 revert"
    ;;
  revert)
    [ -f "$BACKUP_DIR/iconservicesagent.orig" ] || { echo "No backup at $BACKUP_DIR/iconservicesagent.orig"; exit 1; }
    [ "$TEST" = 1 ] || mount -uw "$R"
    [ "$TEST" = 1 ] || chflags norestricted "$R/$REL" 2>/dev/null
    cp -p "$BACKUP_DIR/iconservicesagent.orig" "$R/$REL"
    [ "$TEST" = 1 ] || chflags restricted "$R/$REL" 2>/dev/null
    echo "Original agent restored ($(sha "$R/$REL"))."
    clear_caches
    snapshot
    ;;
  *)
    echo "Usage: sudo bash $0 check | apply [--force] | revert"; exit 1 ;;
esac
