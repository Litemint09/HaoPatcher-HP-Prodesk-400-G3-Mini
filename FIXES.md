# Fix reference

One row per problem. "Status" says how sure we are: **confirmed** means the owner reported it working, **logs** means the logs
showed the symptom gone, **applied** means installed but the result had not been reported, **diagnosed** means cause found, no fix applied.

| # | Symptom | Cause | Fix | Script | Status |
|---|---|---|---|---|---|
| 1 | Black screen, frozen cursor; panic `CPU 3 has no HPET assigned to it` | Generic image injects Apple's old Ivy Bridge `AppleIntelCPUPowerManagement` kext; wrong for Kaby Lake | `Enabled=false` for it and its `Client` in `Kernel > Add` | `gg-efi-kabylake.sh` | logs |
| 2 | Panic `userspace watchdog timeout ... WindowServer` | WindowServer crash-looping (see 3); watchdog only reports it | boot-args `watchdog=0 wdt=-1` (a debugging aid, not a cure) | `gg-efi-kabylake.sh` | logs |
| 3 | WindowServer exits 14–15× with `Metal failed to build render pipeline` | macOS 27's compiler service is plain `x86_64` and refuses Tahoe's `x86_64h`-only Intel plugin | Relabel the plugin's cpusubtype 8→3, ad-hoc sign, **bless a new snapshot** | `gg-metal-plugin.sh` | logs |
| 4 | OS running (Language Chooser up) but monitor "No signal"; `AGDC not registered. Unmanaged display` | No iGPU framebuffer configuration in the generic EFI | Copy `AAPL,ig-platform-id` + framebuffer properties and WhateverGreen from the working Tahoe EFI | `gg-efi-kabylake.sh` | confirmed |
| 5 | Beachball, blank icons; Finder 60–70% CPU; millions of `Peer connection was rejected` log lines | Finder ↔ `iconservicesagent` retry loop | Replace `iconservicesagent` with Tahoe's Apple-signed Intel build, clear icon caches, new snapshot | `gg-finder-agent.sh` | confirmed |
| 6 | Heavy disk writes after boot; Siri/Intelligence daemons using CPU | Spotlight indexing and Apple Intelligence daemons on an unsupported GPU path | Spotlight marker + launchd override plists (reversible) | `gg-offline.sh tune` | applied (effect not isolated) |
| 7 | Dock does not magnify | Arm64 Dock tests the whole return register of `CGSInputButtonState`; Intel SkyLight sets only the low byte | HAO interface unit `/usr/lib/hao/if/<SkyLight UUID>` (data file, hash-verified) | `gg-dock-unit.sh` | applied |
| 8 | No Wi-Fi association | AirportItlwm build / integration | Inject kext from `Kernel > Add`; swap to laobamac AirportItlwm 2.4.0 alpha `7204c69` | `gg-add-kexts.sh wifi`, `airport` | confirmed |
| 9 | No audio; `SimpleHDAHALMode = not-installed` | Load order / options differ from the tested X299 config | Order **Lilu → AppleALC → SimpleHDA**, `DisableLinkeditJettison`, `shda-lang=en`, Darwin-27 range | `gg-add-kexts.sh audio`, `fix-audio` | confirmed |
| 10 | Bluetooth missing | Intel BT kexts not loaded | `IntelBluetoothFirmware`, `IntelBTPatcher`, `BlueToolFixup` | `gg-add-kexts.sh bt` | controller On; use unconfirmed |
| 11 | Terminal draws a blurred window with no text; seven system processes log `mapped file has no cdhash, completely unsigned?` | The Intel KBL Metal **driver executable in the image is unsigned**, so ordinary apps refuse to load it | Ad-hoc sign the unsigned userspace driver binaries | `gg-sign-drivers.sh` | applied |
| 12 | Translation caches `1 missing, 1 stale` | First-boot HAO AOT job incomplete after the agent swap | `sudo hao aot` inside Golden Gate | (upstream `hao`) | confirmed |
| 13 | `MenuBarAgent` ≈65% of a core | Upstream issue: missing Swift-metadata caching in the HAO runtime (fixed in a newer `libhao`) | Needs a newer runtime | — | diagnosed |

## Why edits to the system volume need a snapshot

The image boots from a snapshot of the system volume. Files you change on the live volume from another Mac are not what the booted system
sees until you create a new snapshot:

```sh
sudo bless --folder /Volumes/macOS/System/Library/CoreServices --bootefi --create-snapshot
```

The same step is used by OCLP. Without it, a verified edit "disappears" after the next boot.
