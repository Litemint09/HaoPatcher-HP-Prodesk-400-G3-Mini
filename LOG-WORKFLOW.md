# Reading the SSD's logs from a working Mac

This is the loop that found every fix. **Set shell variables inside the same block you paste.** A new Terminal tab has none of them, and a
command that silently reads the *host's* logs instead of the SSD's returns plausible-looking nothing.

## 0. Make the SSD's volumes available

```sh
diskutil list                         # find the Golden Gate container; here: disk3s1 = Data, disk3s2 = System
diskutil mount disk3s1; diskutil mount disk3s2
sudo mount -uw /Volumes/macOS         # only when you intend to EDIT the system volume
```

EFI partitions often refuse `diskutil mount`; mount them by hand:

```sh
sudo mkdir -p /tmp/gg-efi && sudo mount -t msdos -o rdonly /dev/disk2s1 /tmp/gg-efi      # drop -o rdonly to edit
```

## 1. Crash reports and panics

```sh
D="/Volumes/macOS - Data"
ls -lat "$D/Library/Logs/DiagnosticReports" | head -20     # Kernel-*.panic, *.ips, *.cpu_resource.diag, *.spin
head -c 6000 "$D/Library/Logs/DiagnosticReports/Kernel-<date>.panic"
```

A `.cpu_resource.diag` contains a "Heaviest stack" section: what the process was doing while it burned CPU.

## 2. Make the log say what it actually means (once)

Unified logging replaces dynamic strings with `<private>`. Turn that off for the SSD, boot it once, then read again:

```sh
D="/Volumes/macOS - Data"
sudo mkdir -p "$D/Library/Preferences/Logging"
sudo defaults write "$D/Library/Preferences/Logging/com.apple.system.logging" Enable-Private-Data -bool true
```

## 3. Read the unified log of the last boot

A macOS 26 host can read a macOS 27 log if you assemble the archive by hand:

```sh
D="/Volumes/macOS - Data"
A=~/gg.logarchive; rm -rf "$A"; mkdir -p "$A"
sudo cp -R "$D/private/var/db/diagnostics/." "$A/"
sudo cp -R "$D/private/var/db/uuidtext/." "$A/"
sudo chown -R "$(whoami)" "$A"
sudo log collect --last 1m --output /tmp/t.logarchive        # only to obtain a valid Info.plist
cp /tmp/t.logarchive/Info.plist "$A/Info.plist"
log show --archive "$A" --style compact > ~/gg-log.txt
grep -i "dlopen compiler plugin" ~/gg-log.txt | tail -3
```

## 4. Questions that paid off

| Question | How |
|---|---|
| Which process is chatty? | count lines per process name in the last boot; 1,000,000 lines in five minutes is a loop, not a workload |
| What failed to load? | search for `dlopen(` / `Error loading` / `incompatible architecture` / `no cdhash` and read the *whole* line |
| Did the watchdog or the thing it watches fail? | find the process that exits repeatedly (`launchd ... exited`) |
| What does the display driver think? | lines containing `[IGFB]` and `ERROR`; look for `Unmanaged display` and `path state is not active` |
| Is a fix really on disk? | `lipo -info`, `codesign -dv`, `shasum -a 256` on the file **before** rebooting |

`scripts/gg-offline.sh` wraps these into `diag`, `icons`, `render` and `dlerrors` reports.

## Traps

* The booted system uses a snapshot; edits to the live volume need `sudo bless --folder /Volumes/macOS/System/Library/CoreServices --bootefi --create-snapshot`.
* The system volume mounts read-only until `mount -uw`.
* `kmutil showloaded` printed nothing on macOS 27 in our tests; use `ioreg` and the log instead.
* A mistyped path under `sudo` creates a stray folder; check `ls` before and after.
