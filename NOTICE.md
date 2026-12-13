# Notices and credits

This repository contains **only** original notes and shell/Python scripts written during one person's attempt to run
macOS 27 ("Golden Gate") on an Intel Kaby Lake PC with the HAO patcher. It contains **no Apple software, no installers,
no kernel collections, no drivers and no source code from the projects below.** Everything here is meant to be run on
your own machine, on your own copy of the inputs.

The MIT license in [LICENSE](LICENSE) covers the original text and scripts in this repository. It does not relicense
anything from the projects below, Apple software, or any file you supply. Those keep their own terms.

Apple, macOS, Metal, Finder and Dock are trademarks of Apple Inc. This project is not affiliated with or endorsed by Apple.

## The work this builds on

| Project | What we used from it |
|---|---|
| [lythka/hao-patcher](https://github.com/lythka/hao-patcher) and [lythka/hao-runtime](https://github.com/lythka/hao-runtime) (MIT) | The patcher, the Golden Gate image pipeline, `hao create-installer`, `hao aot`, the HAO runtime itself. All of this repo sits on top of it. |
| [StefanAlMare/GoldenGate-MBP91](https://github.com/StefanAlMare/GoldenGate-MBP91) | The MacBookPro9,1 port, its notes on Finder/IconServices failures (the icon-agent swap), the SkyLight "button state" Dock finding, documentation of the HAO interface units, the issue registry that led us to the `MenuBarAgent` explanation. |
| [kgp-macPro/HAO-X299](https://github.com/kgp-macPro/HAO-X299) | The tested SimpleHDA / AppleALC load order and options, the desktop-recovery notes, published SHA-256 values for the SkyLight units. |
| [minhnhan-tran/macOS27-HacktinMac](https://github.com/minhnhan-tran/macOS27-HacktinMac) | A PC (non-Apple firmware) target; its `m27_ifunit` tool whose file format we used to regenerate the Dock unit; the Polaris "driver code missing from the cache" analysis. |
| [laobamac/SimpleHDA](https://github.com/laobamac/SimpleHDA), [laobamac/itlwm](https://github.com/laobamac/itlwm) | SimpleHDA audio; the AirportItlwm Tahoe build (v2.4.0 alpha) that worked for Wi-Fi here. |
| [Acidanthera](https://github.com/acidanthera) (OpenCorePkg, Lilu, WhateverGreen, AppleALC, VirtualSMC, CryptexFixup) | The boot loader and the kexts the EFI uses. |
| [OpenIntelWireless itlwm / IntelBluetoothFirmware](https://github.com/OpenIntelWireless) | Intel Wi-Fi and Bluetooth drivers. |
| [Dortania OpenCore-Legacy-Patcher](https://github.com/dortania/OpenCore-Legacy-Patcher) | Prior art for patching unsupported Macs; the `bless --create-snapshot` step is the same one OCLP relies on. |

## A note on the Dock interface unit

`scripts/gg-dock-unit.sh` embeds two tiny data files (155 and 255 bytes). They were regenerated with a compatible writer
and the result matches the SHA-256 values that the MBP91 and X299 projects publish for their units; the script checks that
hash before installing. If you want to rely on them, regenerate or obtain them from those projects and verify yourself.
