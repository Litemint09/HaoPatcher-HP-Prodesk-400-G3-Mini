#!/bin/bash
# Kabylake-Desktop.sh - run INSIDE the Golden Gate desktop (Terminal), not on the Tahoe host.
#
#   bash Kabylake-Desktop.sh diag        collect a report on Desktop (what is using the CPU?)
#   bash Kabylake-Desktop.sh net         collect a Wi-Fi / Bluetooth / kext report on Desktop
#   bash Kabylake-Desktop.sh audio       collect a sound report on Desktop (SimpleHDA / AppleALC / CoreAudio)
#   sudo bash Kabylake-Desktop.sh tune   stop Spotlight indexing + Siri / Apple Intelligence / analysis daemons
#   sudo bash Kabylake-Desktop.sh undo   put those back (the three daemons the image itself disables stay off)
#
# Everything "tune" does is reversible with "undo". It is a best effort: launchctl accepts labels that
# do not exist, so a label that is wrong on this build is harmless.

CMD="${1:-}"
CON_UID=$(stat -f %u /dev/console 2>/dev/null)
[ -n "$CON_UID" ] || CON_UID=$(id -u)
CON_USER=$(id -un "$CON_UID" 2>/dev/null)

# Daemons the image already disables for Intel (kept off by "undo").
PROJECT_OFF="com.apple.modelmanagerd com.apple.modelcatalogd com.apple.prngseedd"

# Extra daemons/agents "tune" switches off. Each is disabled in both the system and the user domain.
EXTRA_OFF="com.apple.assistantd com.apple.Siri.agent com.apple.siriknowledged com.apple.siriinferenced \
com.apple.siriactionsd com.apple.assistant_service com.apple.intelligenceplatformd \
com.apple.intelligencecontextd com.apple.generativeexperiencesd com.apple.knowledgeconstructiond \
com.apple.photoanalysisd com.apple.mediaanalysisd com.apple.suggestd com.apple.parsecd com.apple.triald \
com.apple.findmy.findmylocateagent com.apple.findmylocateagent com.apple.icloud.findmydeviced com.apple.findmymacmessenger"

diag() {
  OUT="$HOME/Desktop/gg-diag.txt"
  : > "$OUT"
  section() { printf '\n===== %s =====\n' "$1" >> "$OUT"; }
  run() { section "$1"; shift; ( "$@" ) >> "$OUT" 2>&1; }

  run "system" sh -c 'sw_vers; sysctl -n machdep.cpu.brand_string; sysctl -n hw.memsize hw.ncpu; uptime; date'
  run "memory" sh -c 'sysctl vm.swapusage; memory_pressure 2>&1 | tail -4; vm_stat | head -12'
  run "top by cpu (2 samples, second is the real one)" top -l 2 -s 3 -n 20 -o cpu -stats pid,command,cpu,mem,state,threads
  run "ps by cpu" sh -c 'ps -axo pid,pcpu,pmem,etime,comm -r | head -30'
  run "key processes" sh -c 'ps -axo pid,pcpu,pmem,etime,comm | grep -E "iconservicesagent|/Dock|Finder|WindowServer|mds|mdworker|corespotlight|hao|photoanalysisd|mediaanalysisd|softwareupdated|assistantd|Siri|modelmanagerd|MTLCompilerService" | grep -v grep'
  run "hao aot status (first-boot cache builder)" sh -c 'hao aot --status 2>&1 || /usr/libexec/hao --status 2>&1; ls -la /private/var/log/hao 2>&1; tail -20 /private/var/log/hao/aot-auto.log 2>&1'
  run "spotlight" sh -c 'mdutil -s / 2>&1; mdutil -a -s 2>&1 | head'
  run "disabled daemons (system)" sh -c 'launchctl print-disabled system 2>&1 | grep -E "modelmanagerd|modelcatalogd|prngseedd|assistantd|siri|photoanalysisd|mediaanalysisd"'
  run "daemons restarting in last 3 minutes" sh -c "log show --last 3m --style compact --predicate 'process == \"launchd\" AND eventMessage CONTAINS \"exited\"' 2>/dev/null | grep -oE '(system|gui/[0-9]+|pid/[0-9]+)/[A-Za-z0-9_.-]+' | sort | uniq -c | sort -rn | head -15"
  run "crash reports of the last hour" sh -c 'find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -mmin -60 -type f 2>/dev/null | sed "s#.*/##" | sort | uniq -c | sort -rn | head -15'
  run "graphics" sh -c 'ioreg -r -n IGPU -w0 | grep -E "ig-platform-id|model|AGDC|MetalPluginName" | cut -c1-160; ioreg -r -c IOAccelerator -w0 | grep -E "Device Utilization|GPU Activity|PerformanceStatistics" | cut -c1-200 | head -3'
  run "network (for SSH)" sh -c 'ifconfig | grep -E "^[a-z0-9]+:|inet " | head -12; systemsetup -getremotelogin 2>&1'
  echo "Report written to: $OUT"
  echo "Upload that file in the chat."
}


net() {
  OUT="$HOME/Desktop/gg-net.txt"; : > "$OUT"
  section() { printf '\n===== %s =====\n' "$1" >> "$OUT"; }
  run() { section "$1"; shift; ( "$@" ) >> "$OUT" 2>&1; }
  run "drivers present in the I/O registry (Wi-Fi / Bluetooth / audio)" sh -c 'ioreg -l -w0 2>/dev/null | grep -i -E "itlwm|AirportItlwm|IntelBluetooth|IntelBTPatcher|BlueToolFixup|SimpleHDA|AppleHDA|IO80211Interface" | cut -c1-170 | head -30'
  run "Wi-Fi state (en1)" sh -c 'networksetup -getairportpower en1; networksetup -getairportnetwork en1; networksetup -listpreferredwirelessnetworks en1 2>&1 | head -8'
  run "Wi-Fi details (wdutil, needs sudo -n; skipped if it asks for a password)" sh -c 'sudo -n wdutil info 2>&1 | head -50'
  run "USB devices that look like Bluetooth (8087 = Intel)" sh -c 'ioreg -p IOUSB -w0 2>/dev/null | grep -i -E "bluetooth|8087|intel|wireless" | head -10'
  run "network interfaces" sh -c 'networksetup -listallhardwareports; ifconfig -a | grep -E "^[a-z0-9]+:|status|ether|inet " | head -34'
  run "bluetooth controller and known devices" sh -c 'system_profiler SPBluetoothDataType 2>/dev/null | head -40'
  run "log: airportd / wifid / WiFiAgent / bluetoothd, last 10 minutes (newest 70, repeats collapsed)" sh -c "log show --last 10m --style compact --predicate 'process == \"airportd\" OR process == \"wifid\" OR process == \"WiFiAgent\" OR process == \"bluetoothd\" OR process == \"wifianalyticsd\"' 2>/dev/null | cut -c25-260 | sed -E 's/[0-9]+/N/g' | sort | uniq -c | sort -rn | head -45"
  run "log: Wi-Fi / Bluetooth driver lines, last 10 minutes (RSSI spam removed)" sh -c "log show --last 10m --style compact --predicate 'eventMessage CONTAINS[c] \"itlwm\" OR eventMessage CONTAINS[c] \"IntelBluetooth\" OR eventMessage CONTAINS[c] \"IO80211\" OR eventMessage CONTAINS[c] \"BluetoothHostController\"' 2>/dev/null | grep -v -E 'RSSI_CHANGED|checkForDPS' | tail -50 | cut -c1-260"
  echo "Report written to: $OUT"; echo "Upload that file in the chat."
}


audio() {
  OUT="$HOME/Desktop/gg-audio.txt"; : > "$OUT"
  section() { printf '\n===== %s =====\n' "$1" >> "$OUT"; }
  run() { section "$1"; shift; ( "$@" ) >> "$OUT" 2>&1; }
  run "SimpleHDA properties" sh -c 'ioreg -l -w0 2>/dev/null | grep -i "SimpleHDA" | cut -c1-200 | head -20'
  run "HDA controller / codec / AppleHDA in the I/O registry" sh -c 'ioreg -l -w0 2>/dev/null | grep -i -E "AppleHDA|IOHDA|HDEF|HDACodec|AppleHDAController|layout-id|alc-delay" | cut -c1-200 | head -30'
  run "CoreAudio sees" sh -c 'system_profiler SPAudioDataType 2>&1 | head -40'
  run "audio devices via ioreg" sh -c 'ioreg -c IOAudioDevice -w0 2>/dev/null | head -20; ioreg -c IOAudioEngine -w0 2>/dev/null | head -10'
  run "kernel log: SimpleHDA / AppleALC / HDA / Lilu (newest 60)" sh -c "log show --last 20m --style compact --predicate 'process == \"kernel\" AND (eventMessage CONTAINS[c] \"SimpleHDA\" OR eventMessage CONTAINS[c] \"AppleALC\" OR eventMessage CONTAINS[c] \"HDA\" OR eventMessage CONTAINS[c] \"alc\")' 2>/dev/null | tail -60 | cut -c1-260"
  run "coreaudiod log (newest 25)" sh -c "log show --last 15m --style compact --predicate 'process == \"coreaudiod\"' 2>/dev/null | tail -25 | cut -c1-240"
  echo "Report written to: $OUT"; echo "Upload that file in the chat."
}

need_root() { [ "$(id -u)" = 0 ] || { echo "Run with sudo:  sudo bash $0 $CMD"; exit 1; }; }

tune() {
  need_root
  echo "Console user: $CON_USER (uid $CON_UID)"
  echo "== Spotlight indexing off"
  mdutil -a -i off 2>&1 | head -6
  echo "== switching daemons off"
  for L in $PROJECT_OFF $EXTRA_OFF; do
    launchctl disable "system/$L" 2>/dev/null
    launchctl disable "gui/$CON_UID/$L" 2>/dev/null
    launchctl bootout "system/$L" 2>/dev/null
    launchctl bootout "gui/$CON_UID/$L" 2>/dev/null
  done
  echo "== Siri off for $CON_USER"
  sudo -u "$CON_USER" defaults write com.apple.assistant.support "Assistant Enabled" -bool false 2>/dev/null
  sudo -u "$CON_USER" defaults write com.apple.Siri StatusMenuVisible -bool false 2>/dev/null
  echo
  echo "Done. Restart the Mac for it to fully apply."
  echo "Also try: System Settings > Accessibility > Display > Reduce Transparency and Reduce Motion."
  echo "(Liquid Glass is heavy on an Intel iGPU; I cannot set those two from a script on this build.)"
}

undo() {
  need_root
  echo "== Spotlight indexing on"
  mdutil -a -i on 2>&1 | head -6
  echo "== switching daemons back on (the image's own three stay off)"
  for L in $EXTRA_OFF; do
    launchctl enable "system/$L" 2>/dev/null
    launchctl enable "gui/$CON_UID/$L" 2>/dev/null
  done
  sudo -u "$CON_USER" defaults delete com.apple.assistant.support "Assistant Enabled" 2>/dev/null
  sudo -u "$CON_USER" defaults delete com.apple.Siri StatusMenuVisible 2>/dev/null
  echo "Done. Restart the Mac."
}

case "$CMD" in
  diag) diag ;;
  net) net ;;
  audio) audio ;;
  tune) tune ;;
  undo) undo ;;
  *) echo "Usage: bash $0 diag | bash $0 net | bash $0 audio | sudo bash $0 tune | sudo bash $0 undo"; exit 1 ;;
esac
