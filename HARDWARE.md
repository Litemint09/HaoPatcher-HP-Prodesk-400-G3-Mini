# Hardware and host

| Part | Detail |
|---|---|
| PC | HP ProDesk (exact model not recorded here), UEFI firmware, Secure Boot off |
| CPU | Intel Core i5-7500T (Kaby Lake, 4 cores/4 threads). Has AVX2, BMI1/2, FMA: everything the Haswell-and-later binaries need |
| GPU | Intel HD Graphics 630, PCI `8086:5912` (desktop Kaby Lake). **Not** the Comet Lake "UHD 630" (`8086:9BC5`) other projects mention |
| Memory | 16 GB DDR4-2400 |
| Chipset audio | `8086:A2F0` (200-series PCH). Layout comes from your own working macOS config |
| Network | Realtek Gigabit Ethernet (a RealtekRTL8111 kext is used on the working macOS); Intel Wi-Fi + Bluetooth card |
| Display | One monitor on **DisplayPort** (other outputs untested) |
| Test disk | 512 GB SSD, internal, used only for Golden Gate; erased by the install |

## The donor / build host

The same PC booted into **macOS Tahoe 26.7.3 (25G342)** through OpenCore with an iMac SMBIOS. That working install is what you copy from:
the iGPU properties, WhateverGreen, the Wi-Fi/audio/Bluetooth/Ethernet kexts, the audio layout, and the Intel icon agent.
If your donor is a different Tahoe build, `gg-finder-agent.sh check` will say so.

## Why Kaby Lake is a special case for HAO

* The macOS 27 Intel images HAO builds target older machines by default. A Haswell-or-newer CPU does not need most of the instruction translation,
  but several shipped files are labelled for a different CPU subtype than macOS 27's own system processes (see FIXES #3).
* macOS 27 dropped every Intel graphics driver from its own caches. The Kaby Lake kexts and driver binaries in the image come from Tahoe; some of them
  were cut out of Tahoe's cache **unsigned** (FIXES #11).
* Apple's own Intel Metal stack is Tahoe's (Metal 373.7.1) running under macOS 27's newer Metal (383.1). It works here, but it is a version mismatch you should expect to matter.
