# Scripts

All scripts are plain `bash` (macOS bash 3.2 compatible) with embedded `python3`. They are written for **one machine**; read them before
running. Almost every script has a read-only `check` mode and a way back.

**Run on the working (host) macOS with the Golden Gate SSD attached** unless stated otherwise. Most need `sudo`.

| Script | Modes | Notes |
|---|---|---|
| `gg-efi-kabylake.sh` | `check` `apply` `restore` | CPU power-management kexts off, `watchdog=0 wdt=-1`, iGPU properties, WhateverGreen. Finds both EFI partitions itself. |
| `gg-metal-plugin.sh` | `check` `apply` `revert` | Relabels `libMTLIGCCompilerPlugin.dylib` `x86_64h`→`x86_64`, re-signs, blesses a snapshot. |
| `gg-finder-agent.sh` | `check` `apply [--force]` `revert` | Swaps `iconservicesagent`, clears icon caches. Stops unless the donor hash is the verified build; `--force` to try anyway. |
| `gg-dock-unit.sh` | `check` `apply [--with-option]` `revert` | Installs the SkyLight interface unit; verifies its SHA-256 and that `libhao` reads units. |
| `gg-sign-drivers.sh` | `check` `apply` `revert` | Ad-hoc signs unsigned Mach-O files in the Intel KBL / shared graphics bundles (not kexts). |
| `gg-add-kexts.sh` | `wifi audio bt eth`, `list`, `fix-audio`, `remove`, `simplehda PATH`, `airport PATH`, `airport-undo`, `restore` | Copies kexts from your working EFI into the Golden Gate EFI and edits `Kernel > Add`. |
| `gg-offline.sh` | `diag` `icons` `render` `dlerrors` `clearicons` `tune` `undo` | Offline diagnostics from the SSD's logs; `tune` switches off Spotlight/Siri/Intelligence daemons and widgets (reversible). |
| `gg-setup-user.sh` | (interactive) | Creates an admin user and marks Setup Assistant done, offline. Optional SSH + Ethernet kext. |
| `gg-audio-check.sh` | — | Read-only comparison of audio setup between the working macOS and Golden Gate. |
| `gg-compare-kbl.sh` | — | Read-only file comparison of the on-disk Intel graphics stack. |
| `Kabylake-Desktop.sh` | `diag` `net` `audio` `drag` `tune` `undo` | **Run inside Golden Gate.** CPU / network / sound reports; `drag` records GPU and CPU load and WindowServer's stack while you drag a window. |

## Before you run anything

* Disk identifiers hard-coded in some scripts (`disk3s1` Data, `disk3s2` System, `disk0s1` working EFI) are the author's. Check `diskutil list`.
* Scripts that edit the system volume remount it read-write and **bless a new snapshot** so the edit survives the next boot.
* Backups go to `~/gg-orig/` (and `config.plist.bak-*` on the EFI). Keep them until the system has been stable for a while.
* The scripts were tested against **made-up folders and stand-in tools**, not against every real configuration. A `check` run costs nothing.
