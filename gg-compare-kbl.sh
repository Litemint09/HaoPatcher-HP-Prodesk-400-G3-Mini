#!/bin/bash
# gg-compare-kbl.sh - READ-ONLY. Compares the on-disk graphics stack of your Tahoe with the Golden Gate image.
#
# Run on your Tahoe with the Golden Gate SSD attached and its system volume mounted (/Volumes/macOS):
#   bash gg-compare-kbl.sh
# It writes ~/Desktop/gg-kbl-compare.txt - upload that file.
#
# It changes nothing. Note: much of Metal lives in the dyld cache, which a file comparison cannot see.

TAHOE="${TAHOE_ROOT:-}"                 # normally empty = the running system
IMG="${IMG_ROOT:-/Volumes/macOS}"
OUT="${OUT_FILE:-$HOME/Desktop/gg-kbl-compare.txt}"

[ -d "$IMG/System/Library/Extensions" ] || { echo "Golden Gate system volume not found at $IMG. Mount it first (diskutil mount disk3s2)."; exit 1; }

if command -v shasum >/dev/null 2>&1; then HASH="shasum -a 256"; else HASH="sha256sum"; fi
h() { $HASH "$1" 2>/dev/null | awk '{print $1}'; }

: > "$OUT"
say() { printf '%s\n' "$*" >> "$OUT"; }

say "Golden Gate KBL stack comparison"
say "Tahoe:        ${TAHOE:-/} ($(sw_vers -productVersion 2>/dev/null) $(sw_vers -buildVersion 2>/dev/null))"
say "Golden Gate:  $IMG"
say ""

# Bundles to compare (on-disk copies only)
LIST=""
for p in "$TAHOE/System/Library/Extensions/"AppleIntelKBL*  \
         "$TAHOE/System/Library/Extensions/AppleIntelGraphicsShared.bundle" \
         "$TAHOE/System/Library/Extensions/IOAcceleratorFamily2.kext" \
         "$TAHOE/System/Library/Extensions/IOGraphicsFamily.kext" \
         "$TAHOE/System/Library/Extensions/AppleGraphicsControl.kext" \
         "$TAHOE/System/Library/Extensions/AppleGraphicsPowerManagement.kext" \
         "$TAHOE/System/Library/Extensions/AppleGPUWrangler.kext" \
         "$TAHOE/System/Library/PrivateFrameworks/MTLCompiler.framework"; do
  [ -e "$p" ] && LIST="$LIST
${p#"$TAHOE"}"
done

TOT_SAME=0; TOT_DIFF=0; TOT_ONLY_T=0; TOT_ONLY_I=0
for rel in $LIST; do
  T="$TAHOE$rel"; I="$IMG$rel"
  say "== $rel"
  if [ ! -e "$I" ]; then say "   MISSING in Golden Gate image"; TOT_ONLY_T=$((TOT_ONLY_T+1)); continue; fi
  same=0; diff=0; onlyt=0; onlyi=0
  while IFS= read -r f; do
    sub="${f#"$T"/}"
    if [ ! -e "$I/$sub" ]; then onlyt=$((onlyt+1)); say "   only in Tahoe : $sub"; continue; fi
    if [ "$(h "$f")" = "$(h "$I/$sub")" ]; then same=$((same+1))
    else diff=$((diff+1)); say "   DIFFERENT     : $sub  (Tahoe $(wc -c < "$f" | tr -d ' ') bytes, image $(wc -c < "$I/$sub" | tr -d ' ') bytes)"; fi
  done < <(find "$T" -type f ! -name ".DS_Store" 2>/dev/null | sort)
  while IFS= read -r f; do
    sub="${f#"$I"/}"
    [ -e "$T/$sub" ] || { onlyi=$((onlyi+1)); say "   only in image : $sub"; }
  done < <(find "$I" -type f ! -name ".DS_Store" 2>/dev/null | sort)
  say "   summary: identical=$same different=$diff only-in-Tahoe=$onlyt only-in-image=$onlyi"
  TOT_SAME=$((TOT_SAME+same)); TOT_DIFF=$((TOT_DIFF+diff)); TOT_ONLY_T=$((TOT_ONLY_T+onlyt)); TOT_ONLY_I=$((TOT_ONLY_I+onlyi))
done

say ""
say "== linkage of the KBL Metal driver (which Metal version it expects)"
for root in "$TAHOE" "$IMG"; do
  f="$root/System/Library/Extensions/AppleIntelKBLGraphicsMTLDriver.bundle/Contents/MacOS/AppleIntelKBLGraphicsMTLDriver"
  say "-- ${root:-Tahoe}"
  if [ -f "$f" ]; then
    otool -L "$f" 2>/dev/null | grep -E "Metal.framework|IOAccelerator|GPURawCounter" | sed 's/^/   /' >> "$OUT"
    lipo -info "$f" 2>/dev/null | sed 's/^/   /' >> "$OUT"
  else say "   (file not found)"; fi
done

say ""
say "== running Metal framework versions on each side (from Info.plist where on disk)"
for root in "$TAHOE" "$IMG"; do
  p="$root/System/Library/Frameworks/Metal.framework/Versions/A/Resources/Info.plist"
  [ -f "$p" ] && say "   ${root:-Tahoe}: Metal $(plutil -extract CFBundleVersion raw "$p" 2>/dev/null)" || say "   ${root:-Tahoe}: Metal framework Info.plist not on disk (it lives in the dyld cache)"
done

say ""
say "TOTAL: identical=$TOT_SAME different=$TOT_DIFF only-in-Tahoe=$TOT_ONLY_T only-in-image=$TOT_ONLY_I"
echo "Report written to: $OUT"
echo "Upload that file in the chat."
