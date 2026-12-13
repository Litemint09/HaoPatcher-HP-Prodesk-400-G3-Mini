# Known issues and ideas

1. **`MenuBarAgent` CPU.** The upstream registry (GG-ISS-018, "slow menu bar") attributes it to missing Swift metadata caching in the HAO runtime, fixed in a newer
   `libhao`. Which `libhao` your image has is shown in `sudo hao aot --status` ("libhao <hash>") and on disk at `/usr/lib/hao/libhao.dylib`.
   Update the runtime through upstream's release process rather than patching it by hand.
2. **Terminal draws no text.** Suspected cause: the unsigned `AppleIntelKBLGraphicsMTLDriver`. After `gg-sign-drivers.sh apply`, run
   `gg-offline.sh dlerrors`; the `mapped file has no cdhash` lines should be gone. If Terminal still fails, try Reduce Transparency and a
   100%-opaque Terminal profile, or reach the machine over SSH (Remote Login) meanwhile.
3. **Apps that are arm64-only inside x86 processes** (`MCXToolsInterface`, `MacAudio.driver`) log `missing compatible architecture`. Expected on Intel and harmless.
4. **Contacts plug-ins** (`imagent`): `file system sandbox blocked mmap()`. Probably the same unsigned-file class as the driver; not investigated.
5. **Bluetooth daemon restart loop.** Disabling `com.apple.bluetoothd` would quiet it at the cost of Bluetooth; not done.
6. **Intel GPU power management** logs `Invalid fRingTables, check if AGPM driver is loaded`. Whether it affects speed is unknown.
7. **Shaders compile on first use** (`unable to find intelgpu_kbl_gt... slice in binary archive`); the system caches the result, so the first minutes of a new effect are slower. Compare compile counts in `gg-offline.sh icons` across sessions.
8. **`AirportItlwm` is a Tahoe build.** It works here; there is no guarantee for other Wi-Fi cards or later macOS 27 builds.
9. **The icon agent swap uses a different Tahoe build** than the one the other projects verified (25G342 vs 25G422). It worked here.

## Ideas, not done
* A proper Metal ABI adapter for HAO guest processes on Intel GPUs (the project has one for older GPUs; not for Kaby Lake).
* Pre-building Kaby Lake slices for the system's Metal binary archives so first-use compiles disappear.
* A real fix for the translucent windows in terms of RenderBox if it turns out the unsigned driver is not the (only) cause.
