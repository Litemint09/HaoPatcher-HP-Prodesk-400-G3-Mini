![HP Prodesk Image](Prodesk.png)

![HP Prodesk Screenshot](Screenshot.jpeg)

# Golden Gate (macOS 27) on a Kaby Lake HP ProDesk with the HAO patcher

Notes, fixes and helper scripts from my attempt to make the [HAO patcher](https://github.com/lythka/hao-patcher)'s
**generic** Golden Gate image usable on an **HP ProDesk (Core i5-7500T, Intel HD Graphics 630)**.

> **Read this first.** This is experimental, unsupported, and was tested on **one machine**. It lowers system security
> (SIP/AMFI relaxed, unsigned and re-signed system files, edited boot snapshots). Work on a **spare SSD**, back up your
> data, and expect to lose that disk. Nothing here is official, nothing is guaranteed, and you use it at your own risk.
> No Apple software is included. See [NOTICE.md](NOTICE.md).

## What this is, and what it is not

* HAO already builds the Golden Gate image. **I did not write a patcher.** The upstream "generic" target was only ever
  proven in a QEMU virtual machine, and nobody had shown it on a Kaby Lake desktop with the Intel GPU driving the display. I mainly use KGP (HAO-X299) Project and feed it to Claude AI (free account).
* What this repo documents is the **layer of post-install fixes** that took that unproven image from "kernel panic" to
  "a desktop you can use": each fix found by reading the machine's own logs, with the evidence and the reasoning kept.
* Start with the story: **[WRITEUP.md](WRITEUP.md)**.

## Status at a glance

| Area | State | Notes |
|---|---|---|
| Boots to a desktop on the Intel iGPU (DisplayPort) | Works | After the EFI basics and the Metal compiler fix |
| Finder, icons, Dock icons | Works | After swapping the icon agent; the beachball loop is gone |
| Wi-Fi (Intel) | Works | With laobamac's AirportItlwm 2.4.0 alpha build from [minhnhan-tran](https://github.com/minhnhan-tran/AirportItlwm/releases)|
| Audio | Works | [Laobamac] (https://github.com/laobamac/SimpleHDA/releases/tag/v1.0.3) SimpleHDA + AppleALC, in that tested order |
| Bluetooth | Controller is detected "On" | Daily use not confirmed; the daemon still restarts in a loop |
| Dock magnification | Fix applied, result not yet reported | An HAO interface unit; see [FIXES](FIXES.md) |
| Terminal text invisible (translucent window) | Cause found, fix applied, result not yet reported | Unsigned Intel Metal driver |
| Overall smoothness vs. macOS 26 on the same box | Better, not equal | Apps run through HAO's translator; `MenuBarAgent` is CPU-hungry |

Details and caveats: [STATUS.md](STATUS.md). Open problems: [KNOWN-ISSUES.md](KNOWN-ISSUES.md).

## Hardware and host

HP ProDesk, Core i5-7500T, Intel HD Graphics 630 (`8086:5912`), 16 GB, Intel Wi-Fi/Bluetooth card, Realtek Ethernet,
a 200-series chipset audio controller, a spare 512 GB SSD for Golden Gate. The same PC runs macOS Tahoe 26.7.3 under
OpenCore and serves as the **donor and build machine**. See [HARDWARE.md](HARDWARE.md).

## How it fits together

```
 Apple macOS 27 installer  ──►  HAO patcher (upstream)  ──►  Golden Gate image on a spare SSD
                                                                     │
        a working macOS (here: Tahoe) with the SSD attached          │  boots? no → read its logs from the host
        ┌────────────────────────────────────────────────────────────┘
        ▼
   scripts/ here: edit the SSD's OpenCore EFI, its launchd overrides, a few system files, make a boot snapshot
        │
        └──► boot the SSD → collect logs → analyse → next fix
```

The most useful habit in this repo is the loop in [LOG-WORKFLOW.md](LOG-WORKFLOW.md): attach the SSD to the
working Mac, pull the unified logs and crash reports of the last boot, and read the real error before changing anything.

## Suggested order

1. Build the image with KGP (HAO-X299) (follow *its* instructions; use the generic profile). Install onto a spare SSD. I made a video guide [here](https://youtu.be/fYDLg3hQpcs)
2. [`gg-efi-kabylake.sh`](scripts/gg-efi-kabylake.sh): legacy CPU power-management kexts off, watchdog args, iGPU
   properties, WhateverGreen.
3. [`gg-metal-plugin.sh`](scripts/gg-metal-plugin.sh): let macOS 27's Metal compiler service load Intel's compiler plugin (this is
   what stops the WindowServer crash loop).
4. [`gg-finder-agent.sh`](scripts/gg-finder-agent.sh): the icon-agent swap.
5. [`gg-add-kexts.sh`](scripts/gg-add-kexts.sh): Wi-Fi, audio, Bluetooth, Ethernet.
6. [`gg-dock-unit.sh`](scripts/gg-dock-unit.sh), [`gg-sign-drivers.sh`](scripts/gg-sign-drivers.sh).
7. [`gg-offline.sh`](scripts/gg-offline.sh) `tune`, then `sudo hao aot` once inside Golden Gate.

Every script has `check` (read-only) and a way back. **Run `check` first** and read what it prints.

## Scripts

See [scripts/README.md](scripts/README.md). Short version:

| Script | Runs on | Purpose |
|---|---|---|
| `gg-efi-kabylake.sh` | host macOS | Kaby Lake EFI basics |
| `gg-metal-plugin.sh` | host macOS | Relabel Intel's Metal compiler plugin `x86_64h` → `x86_64`, re-sign, snapshot |
| `gg-add-kexts.sh` | host macOS | Add or swap Wi-Fi/audio/Bluetooth/Ethernet kexts, fix load order |
| `gg-finder-agent.sh` | host macOS | Replace the icon agent with Tahoe's Apple-signed Intel build |
| `gg-dock-unit.sh` | host macOS | Install the SkyLight "button state" interface unit for the Dock |
| `gg-sign-drivers.sh` | host macOS | Ad-hoc sign the unsigned Intel userspace driver binaries |
| `gg-offline.sh` | host macOS | Offline diagnostics from the SSD's logs, and the reversible `tune` |
| `gg-setup-user.sh` | host macOS | Create an admin user and skip Setup Assistant offline |
| `gg-audio-check.sh`, `gg-compare-kbl.sh` | host macOS | Read-only comparisons against your working macOS |
| `Kabylake-Desktop.sh` | inside Golden Gate | CPU / network / audio reports |

## Things that will bite you

* Disk identifiers (`disk3s1`, `disk3s2`, `disk0s1`) in some scripts are **the author's**. Check `diskutil list` and adjust.
* A system-volume edit made from another Mac is **reverted at boot unless you also create a new boot snapshot**
  (`bless --create-snapshot`). The scripts do this; hand edits must too.
* The host mounts the SSD's system volume **read-only**; `mount -uw` first.
* Copy a script download twice and macOS names it `name (1).sh`; you may be running the old one.

## Credits and license

Everything here stands on the work of lythka (HAO), StefanAlMare (GoldenGate-MBP91), KGP (HAO-X299), minhnhan-tran
(macOS27-HacktinMac), laobamac (SimpleHDA, itlwm), Acidanthera and the OpenCore Legacy Patcher team. Full list and terms:
[NOTICE.md](NOTICE.md). Original text and scripts here: MIT, see [LICENSE](LICENSE).
