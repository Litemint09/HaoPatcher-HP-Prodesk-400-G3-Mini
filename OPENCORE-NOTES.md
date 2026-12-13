# OpenCore settings of the working setup (no serials, no SMBIOS)

Your own `config.plist` holds serial numbers and must never be committed. These are the settings that mattered, to compare against yours.

## Boot-args (Golden Gate EFI)

```
keepsyms=1 -no_compat_check -crypt_force_avx -lilubetaall amfi_get_out_of_my_way=1 amfi_force_policy=8 auxKCAtBoot=false -v debug=0x100
watchdog=0 wdt=-1          # added by gg-efi-kabylake.sh; handy while debugging
shda-lang=en               # added by gg-add-kexts.sh fix-audio
```

The first line is what the HAO generic image shipped with. Do not add `alcid=` unless your working macOS uses it; the audio layout here comes from a device property.

## Kernel > Add, in load order (as listed by `gg-add-kexts.sh list`)

```
Lilu, CryptexFixup, VirtualSMC, WhateverGreen, XHCI-unsupported,
AppleIntelCPUPowerManagement (DISABLED), AppleIntelCPUPowerManagementClient (DISABLED),
IntelCommpage, HaoExec,
RealtekRTL8111, AirportItlwmTahoe (v2.4.0 alpha 7204c69), AppleALC, SimpleHDA,
IntelBluetoothFirmware, IntelBTPatcher, BlueToolFixup
```

* `IntelCommpage` and `HaoExec` belong to HAO and are limited to Darwin 27.
* **AppleALC must come before SimpleHDA**, Lilu before both (the tested X299 configuration and the working Tahoe EFI agree).
* Third-party kexts are injected by OpenCore. Do not relink BootKC/SystemKC/AuxKC.

## Kernel > Quirks

`DisableLinkeditJettison = true` (needed for the Lilu plug-ins; set by `fix-audio`).

## DeviceProperties

| Path | Property | Bytes (this machine) |
|---|---|---|
| `PciRoot(0x0)/Pci(0x2,0x0)` | `AAPL,ig-platform-id` | `00001259` (desktop Kaby Lake HD 630) |
| | `framebuffer-patch-enable` | `01000000` |
| | `framebuffer-fbmem` | `00009000` |
| | `framebuffer-stolenmem` | `00003001` |
| `PciRoot(0x0)/Pci(0x1f,0x3)` | `layout-id` | codec-specific; copied from the working Tahoe config (do not reuse blindly) |

The iGPU values are the ones that worked on the same PC under Tahoe. `gg-efi-kabylake.sh` copies *yours* when it finds them.

## Not documented here

SMBIOS, serials, MLB, ROM, UUIDs: take them from your own working config; do not publish them.
