# From "unproven generic image" to a usable desktop: how it was built up, one layer at a time

This is the story of getting macOS 27 ("Golden Gate"), assembled by the [HAO patcher](https://github.com/lythka/hao-patcher),
to run on an Intel Kaby Lake desktop. It is written in the order things were found, because the order is the
point: **every fix only became visible after the one before it worked.** Each layer below has the same shape:
*what we saw → what we looked at → what it turned out to be → what we did → what it showed afterwards.*

Two honesty notes up front.

* **We did not write a patcher.** HAO builds the image. This is the layer of fixes on top of it for one specific machine.
* **Several of our first guesses were wrong.** They are listed in [Mistakes and detours](#mistakes-and-detours) because
  they cost the most time and are the most reusable lesson.

---

## The starting point

| | |
|---|---|
| Machine | HP ProDesk, Core i5-7500T (Kaby Lake), Intel HD Graphics 630 `8086:5912`, 16 GB, 200-series chipset |
| Goal | macOS 27.2.1 (build 26B131) on a spare SSD, Intel iGPU driving a DisplayPort monitor |
| Donor / build host | the same PC, running macOS Tahoe 26.7.3 (25G342) under OpenCore |
| Tool | HAO patcher, **generic** target (the "any other Intel PC" profile) |

What the tooling itself told us before we began:

* The hardware profile said `no rule for gpu 8086:5912` and `packs not proven on iMac20,1`.
* The generic target's only proof was a **QEMU** boot. The generic pack has no GPU kexts, so graphics were expected to be software-only.
* The MacBookPro9,1 archive we were given was a *source snapshot* for another machine (Ivy Bridge + HD 4000), not an installer.
* The second archive (HacktinMac) had been proven on a Comet Lake board **with an RX 580 driving the displays**; its "UHD 630" was a different chip and was headless there.

So nothing documented our case. The image still got built and installed onto a spare SSD with the upstream tools (that part
is upstream's job and is not repeated here). Our work starts at the first boot.

### The one method that made everything possible

Attach the Golden Gate SSD to the *working* Mac and read what the dead system left behind: crash reports
(`/Library/Logs/DiagnosticReports`), the unified log archive, per-process CPU and hang reports. See
[LOG-WORKFLOW.md](LOG-WORKFLOW.md). A photo of a screen scrolling past is the worst data source; the SSD already
has better.

---

## Layer 0 — The first boot: black screen, frozen cursor

**Saw:** verbose text, then a black screen with a cursor that never moved.

**Looked at:** `Kernel-*.panic` on the SSD's Data volume.

**Cause:** `panic: CPU 3 has no HPET assigned to it`, raised inside `AppleIntelCPUPowerManagement`. The generic image
re-injects Apple's old Ivy Bridge CPU power-management kext (Apple removed it in macOS 13) through OpenCore. On a Kaby
Lake CPU, which uses macOS's built-in power management, that kext is wrong and panics.
`debug=0x100` keeps the machine halted after a panic, which is why the cursor sat there frozen.

**Fix:** set `Enabled = false` on `AppleIntelCPUPowerManagement.kext` and `...Client.kext` in `EFI/OC/config.plist`
([`gg-efi-kabylake.sh`](../scripts/gg-efi-kabylake.sh)).

**After:** the HPET panic never came back, and the system ran for minutes instead of seconds.

## Layer 1 — Second panic: the userspace watchdog

**Saw:** a new panic, `userspace watchdog timeout: no successful checkins from WindowServer ... in 120 seconds`.
The photo also showed a trace through `VirtualSMC`.

**Looked at:** the saved panic text and, now that the machine stayed up long enough to write them, the unified logs.

**Cause:** the watchdog was only the messenger. WindowServer was crashing and relaunching in a loop. The VirtualSMC frames
were a second fault *inside the panic handler*, not the cause.

**Fix for visibility:** boot-args `watchdog=0 wdt=-1` so the machine stays up instead of rebooting, which lets you keep
reading logs. (We confirmed the kernel logged "watchdog disabled by boot-arg"; these are useful while debugging and can be removed later.)

**A correction to an early assumption:** the logs showed `AppleIntelKBLGraphicsFramebuffer` loading and attaching to the
iGPU. Apple's Kaby Lake driver *was* present and working; the early assumption that the image had no driver for the
HD 630 was wrong.

## Layer 2 — Why WindowServer dies: `Metal failed to build render pipeline`

**Saw:** in the logs, `WindowServer exited ... OS_REASON_COREANIMATION | Metal failed to build render pipeline`, 14–15
times in a row, and `MTLCompilerService` aborting on every request.

**Looked at:** the compiler service's crash reports (`abort()` inside `MTLCompilerService<CompilerPluginInterface>::messageHandler`),
the unified log, the plugin file, its signature, sandbox/AMFI denials, library layout compared with the working Tahoe.

**What it was *not*** (each of these was a plausible hypothesis that the evidence ruled out):
a sandbox denial (none logged), AMFI refusing the file (only "non-fatal" notices), a broken or unsigned plugin (valid Apple signature),
a missing driver (the files were all there and identical to Tahoe's).

The log said only `Failed to dlopen compiler plugin at <private>, dlerror <private>`. The decisive step was making the
log tell the truth.

### The turning point: switch private log data on, offline

macOS redacts dynamic strings as `<private>`. On the SSD's Data volume, write
`Enable-Private-Data = true` into `/Library/Preferences/Logging/com.apple.system.logging.plist` (a root-owned
file; use `sudo`), boot once, and read the log again:

```
dlopen(.../libMTLIGCCompilerPlugin.dylib) ... mach-o file, but is an incompatible architecture
(have 'x86_64h', need 'x86_64')
```

macOS 27's compiler service runs as plain `x86_64`. Tahoe's Intel plugin is built for Haswell and later (`x86_64h`) and
the 27 loader refuses to put it in the plain-x86_64 process (Tahoe's own loader is more forgiving, which is why the same
file loads fine there).

**Fix** ([`gg-metal-plugin.sh`](../scripts/gg-metal-plugin.sh)): change one header field of that one file (Mach-O cpusubtype 8 → 3)
and ad-hoc re-sign it. A Haswell-or-newer CPU runs the code unchanged.

```sh
R=/Volumes/macOS                                    # the SSD's system volume, mounted on the host
sudo mount -uw "$R"                                 # trap 1: it mounts read-only
F=$R/System/Library/Extensions/AppleIntelGraphicsShared.bundle/Contents/MacOS/libMTLIGCCompilerPlugin.dylib
printf '\x03' | sudo dd of="$F" bs=1 seek=8 count=1 conv=notrunc
sudo codesign -f -s - "$F"
sudo bless --folder "$R/System/Library/CoreServices" --bootefi --create-snapshot   # trap 2: see below
```

### Two traps that each cost several reboots

1. **The system volume is read-only when attached to another Mac.** Our first "fix" never wrote anything, and the next boot
   looked exactly like "the fix didn't work". Always verify the change (`lipo -info`, hash) *before* rebooting.
2. **A change to the system volume is reverted at boot unless you bless a new snapshot.** After we made the edit stick on
   the live volume, the booted system still showed the old file. `bless ... --create-snapshot` (the same step the OpenCore Legacy Patcher uses)
   is what makes the edit survive. Every script in this repo that edits the system volume does it.

**After:** the next boot logged `Compilation SUCCESS` from the compiler service for WindowServer's shaders, there was no
`Metal failed` line, and WindowServer stayed up.

## Layer 3 — The OS is running but the monitor says "No signal"

**Saw:** WindowServer alive for minutes, `loginwindow` and the first-boot "Language Chooser" running — and a blank monitor.

**Looked at:** the Intel framebuffer lines in the log: `AGDC not registered. Unmanaged display`,
`path state is not active`, `Flip called without enabling VBL`.

**Cause:** the generic image gives the iGPU no framebuffer configuration (no `AAPL,ig-platform-id`, no WhateverGreen).
The driver was loaded but never switched a display output on.

**Fix:** copy the iGPU settings that already work on the same PC under Tahoe. On this machine that was `AAPL,ig-platform-id`
`00001259` (desktop Kaby Lake HD 630) plus the `framebuffer-patch-enable / fbmem / stolenmem` properties, and WhateverGreen.kext from the working EFI
([`gg-efi-kabylake.sh`](../scripts/gg-efi-kabylake.sh)). The values are read from *your* working Tahoe config when it has them.
The monitor was on **DisplayPort**.

**After:** a desktop.

## Layer 4 — A desktop that beachballs

**Saw:** `Finder` stuttering, a spinning cursor, blank Dock tiles, blank widgets, "About This Mac" showing an empty placeholder.

**Looked at:** jetsam reports (memory was fine: 16 GB, 9 GB free, no compression), a `mds_stores` report (Spotlight wrote
2.1 GB in 101 seconds right after boot), `Finder_*.cpu_resource.diag` (61–70% CPU for minutes), and the log volume per
process. The log volume was the giveaway: in 5.5 minutes there were **1.36 million** lines, 40% from `iconservicesagent`
and 30% from `Finder`. In a later session `iconservicesagent` wrote **4.5 million** lines, **4.33 million** of them
`Peer connection was rejected by the listener`, and Finder logged `Failed to open store index` 225,202 times.

Finder's heaviest stack was `-[ISConcreteIcon generateImageWithDescriptor:]` → `_ISRetryRequest`:
**Finder asked the icon service for an icon, was refused, and retried, thousands of times a second.**

**Prior art:** StefanAlMare's MacBook notes describe the same loop (about 14,000 listener rejections and failed image generations in 38 seconds),
and both his and the X299 project's fix was to replace Golden Gate's `iconservicesagent` with Apple's own Intel build from Tahoe.

**Fix** ([`gg-finder-agent.sh`](../scripts/gg-finder-agent.sh)): back up the 27 agent, install Tahoe's, move the SSD's icon caches aside,
bless a new snapshot. The verified donor in the other projects is from Tahoe 25G422; this machine's Tahoe is 25G342, so the
script stops and asks for `--force`. We forced it.

**After (the numbers):**

| | before | after |
|---|---|---|
| `iconservicesagent` log lines | 4,502,686 | 1,321 |
| "Peer connection was rejected" | 4,334,192 | 0 |
| Finder log lines | 436,662 | 1,925 |
| Finder "Failed to open store index" | 225,202 | 0 |

The owner's words: *"way more smooth, icons are back now, no beachball."*

**Alongside it** (reversible, [`gg-offline.sh tune`](../scripts/gg-offline.sh)): Spotlight indexing off, the Siri / Apple Intelligence / media-analysis
daemons disabled through launchd override files on the SSD, plus any launchd label found by program name for processes that showed up
in the CPU report (`Siri AI`, `visualintelligenced`, the widget host). We can't attribute the improvement between the agent swap and
these; the agent swap is what removed the loop.

## Layer 5 — The Dock

**Saw:** the Dock did not magnify on hover.

**Prior art, and why it happens:** the macOS 27 Dock is an arm64 program that HAO translates. It tests the whole return
register of SkyLight's `CGSInputButtonState`; Intel SkyLight only sets the low byte, so the Dock sees a phantom "mouse button pressed" and skips magnification.
The fix both projects describe is a tiny data file, an *HAO interface unit* bound to SkyLight's UUID, that tells HAO to
zero-extend that byte.

**Fix** ([`gg-dock-unit.sh`](../scripts/gg-dock-unit.sh)): we did not have the generator. The HacktinMac runtime has a closely related unit
writer; with HAO's file header and format version it reproduced a 155-byte file whose SHA-256 **exactly matches the value published by the
MBP91 and X299 projects**, and the 255-byte "Dock + Option key" variant matched its published hash too. The script embeds the bytes, re-checks
the hash, confirms the image's `libhao` knows the unit folder and format, installs, and blesses a snapshot.

**After:** applied; the outcome on the author's Dock had not been reported when this was written.

## Layer 6 — Peripherals: Wi-Fi, audio, Bluetooth

**The rule we followed:** OpenCore injects third-party kexts at boot from `Kernel > Add`. We did **not** relink BootKC/SystemKC/AuxKC.
macOS 27's `kmutil` can't build an x86_64 kernel collection (the image boots with `auxKCAtBoot=false`) and HAO's `HaoExec.kext` is
stamped against the boot collection, so rebuilding it would break more than it fixed.
[`gg-add-kexts.sh`](../scripts/gg-add-kexts.sh) copies kexts from your working EFI and adds the entries (clearing Tahoe-only kernel-version limits).

* **Wi-Fi.** `AirportItlwmTahoe` loaded and created `en1`, but showed no association (RSSI 0). Later reports showed it joined with an
  address. Swapping in laobamac's `AirportItlwm` v2.4.0 alpha build (`7204c69`) with `gg-add-kexts.sh airport` made it work.
* **Audio.** `SimpleHDA` loaded but its registry entry said `SimpleHDAHALMode = not-installed` and no sound device appeared.
  We first suspected a missing CoreAudio plug-in; comparing against the working Tahoe disproved that (Tahoe has no extra plug-in).
  The X299 project's *tested* configuration was the clue: **Lilu → AppleALC → SimpleHDA** in that order, `DisableLinkeditJettison = true`,
  boot-arg `shda-lang=en`, and a Darwin-27 range on the SimpleHDA entry. `gg-add-kexts.sh fix-audio` applies those. Audio then worked.
* **Bluetooth.** With `IntelBluetoothFirmware`, `IntelBTPatcher` and `BlueToolFixup` the controller shows **On** over USB (reporting Apple's vendor ID, which is what the patchers arrange).
  `bluetoothd` still restarts in a loop; real use is unconfirmed.

## Layer 7 — Polish and what the evidence says is left

* `sudo hao aot` inside Golden Gate once (first-boot translation caches): "3 built, 957 still valid, 0 failed".
* After 40 minutes of use the box is idle (load 1.8, ~70% idle CPU, 83% memory free). The one standout is `MenuBarAgent`
  at about 65% of a core on average. The upstream issue tracker lists exactly this ("slow menu bar, MenuBarAgent CPU") as caused by missing caching of Swift
  metadata in the HAO runtime, fixed in a newer `libhao`. Whether this image's runtime has the fix is **not yet determined**.
* **Terminal showed a blurred window with no visible text.** The offline log search (`gg-offline.sh dlerrors`) found that *seven* system processes
  (Finder, MenuBarAgent, loginwindow, ControlCenter, NotificationCenter, the Dock helper, TextInputMenuAgent; Terminal too) failed to load
  `AppleIntelKBLGraphicsMTLDriver` with:
  `code signature ... not valid for use in process: mapped file has no cdhash, completely unsigned? Code has to be at least ad-hoc signed.`
  The driver executable in the image was cut out of Tahoe's cache and carries no signature. WindowServer loads it fine; ordinary apps refuse it, so they have no Metal device of their own.
  [`gg-sign-drivers.sh`](../scripts/gg-sign-drivers.sh) signs the unsigned userspace driver binaries ad hoc. Applied; the result had not been reported when this was written.

---

## Mistakes and detours

Listed plainly, because each one is a thing you can avoid.

1. **"The image has no driver for the HD 630."** Wrong. Apple's KBL kexts were present and loaded. Check the log before assuming.
2. **Dismissing the architecture mismatch.** We saw that Tahoe's own service also had no `x86_64h` slice and wrongly concluded the architecture could not be the problem. Tahoe's loader is more permissive; macOS 27's is not. Comparing against a working system is useful, but it can mislead if the two OS versions behave differently.
3. **Guessing at `<private>` instead of unredacting it.** Several wrong theories (sandbox, AMFI, signature) before the log was made to show the real error.
4. **Editing a read-only volume without checking.** One whole round of "the fix didn't work" was "the fix was never written".
5. **Not knowing about snapshots.** Edits to the system volume vanish at boot without `bless --create-snapshot`.
6. **A wrong audio theory** (missing HAL plug-in) corrected by diffing against the working machine.
7. **Shell state.** A new Terminal tab had no `$D` variable, so a log-collection command silently read the *host's* logs and returned nothing.
8. **Old script copies.** Downloading a file with the same name twice gives `name (1).sh`; the old one keeps running.
9. **A wrongly attributed cause for a missing report** (blamed an old script; the real reason was different). Ask for the output of the exact command first.

## What generalises

* Make the *dead* system tell you what happened: panic files, crash reports, unified logs, from the host.
* Change one thing, verify the file on disk, then boot. Keep a backup and a revert for every edit.
* When a fix "works on other hardware" in somebody's notes, reproduce **their published hash** before trusting your copy of it.
* Count log lines per process. A process that writes a million lines a minute is the problem.
* Distinguish *the thing that crashed* from *the thing that reported it* (watchdog vs WindowServer; VirtualSMC frames inside a panic handler).

See [FIXES.md](FIXES.md) for the one-page reference and [KNOWN-ISSUES.md](KNOWN-ISSUES.md) for what is open.
