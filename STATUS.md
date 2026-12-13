# Status (as last reported by the owner)

Machine: HP ProDesk, i5-7500T, HD Graphics 630. Image: macOS 27.2.1 (26B131) via the HAO generic target.

## Works
* Boot to a desktop with the **Intel iGPU on DisplayPort**.
* Finder, app icons and the Dock icons; the beachball is gone. Owner: *"way more smooth, icons are back, no beachball"*.
* **Wi-Fi** with AirportItlwm 2.4.0 alpha (`7204c69`).
* **Audio** with SimpleHDA + AppleALC.
* `sudo hao aot` completes: 3 caches built, 957 already valid, 0 failed.

## Seen in the logs, not reported by the owner
* Ethernet kext listed and enabled in the EFI.
* Bluetooth controller listed as **On** (USB), reporting Apple's vendor ID.
* After 40 minutes: load average 1.8, about 70% idle CPU, 83% memory free, nothing swapped.

## Applied, result not reported
* Dock magnification (`gg-dock-unit.sh`).
* Signing the Intel userspace driver binaries (`gg-sign-drivers.sh`), the suspected cause of Terminal's invisible text.

## Not solved
* `MenuBarAgent` high CPU (~65% of a core averaged over 37 minutes).
* `bluetoothd` / `BlueTool` restart repeatedly (18 times in 3 minutes).
* Some frame stalls (`CoreAnimation timed out fence`, ~20 in 40 minutes) and the display link cycling offline/online.
* Overall feel is better than before but not the same as macOS 26 on the same hardware: HAO translates many macOS 27 programs.

## Not tested
Sleep/wake, cameras, Apple ID sign-in, DRM video, hardware video decode, App Store, FileVault, anything involving the T2-less Apple security chain.
