# LHDCv5 test5 + LHDC Control v4.3

Device-specific implementation for Moto g84 5G (bangkk), LineageOS 24 / Android 17. Native Magisk module v0.3.0-test5 is unchanged. The v4.3 LSPosed app replaces the original v3 controller, preserving its original quality hooks.

## Install or update

- Existing test5 installation: leave Magisk and the previously configured LHDC audio policy untouched.
- New installation on the exact supported ROM build: use `packages/LHDCv5-Quality-Adaptive-v0.3.0-test5.zip` and the required LHDC audio policy configuration. Do not bypass the native module's hash guards. Consult the original implementation notes.
- Install the v4.3 APK, enable LHDC Control in LSPosed with Bluetooth (`com.android.bluetooth`) as its only scope, and restart Bluetooth's process or reboot. Do not enable System Framework.
- Disable automatic codec/quality changes from competing apps while testing. Select LHDC, play audio, select a bitrate and tap Apply bitrate.

## Build the exact v4.3 APK on Arch

From the extracted directory:

```sh
bash build-lhdc-control-v43.sh "$PWD/LHDC-Control-v43.apk"
adb install -r "$PWD/LHDC-Control-v43.apk"
```

The builder uses the existing Arch key at `~/.local/share/lhdc-quality-test/test.jks`; it creates no new permanent key or build directory. Override with `LHDC_SIGNING_KEY` if needed. Android SDK platform/build-tools, JDK and zip are required. The signing key is intentionally not distributed.

**APK availability:** the distributed source bundle contains the exact tested build script, but the signed v4.3 APK was built on the user's laptop and is not available in this workspace. The original signed v3 APK is included for rollback only. To make a complete binary-and-source archive from the already installed v4.3 APK, connect the phone via ADB, extract this ZIP and run `python3 complete-bundle.py` from the extracted directory. Alternatively pass the local built APK path as the first argument. This produces a new ZIP alongside the extracted directory, including the APK and refreshed checksums.

## Bitrate modes

| Option | 44.1/48 kHz (kbps) | 96 kHz (kbps) |
|---:|---:|---:|
| 1 | Adaptive 400–900 | Adaptive 400–1000 |
| 2 | 256 | 256 |
| 3 | 320 | 320 |
| 4 | 400 | 400 |
| 5 | 500 | 500 |
| 6 | 600 | 600 |
| 7 | 700 | 700 |
| 8 | 800 | 800 |
| 9 | 900 | 900 |
| 10 | 900 | 1000 |

The readout is the native encoder-reported operating bitrate, including adaptive steps, not the requested setting or a continuously measured packet throughput. On December 2, 2026, the user reported that v4.3 displays 600, 700 and 800 kbps and changes appropriately; the user accepted encoder-reported bitrate for production use based on previous independent packet-capture verification. No new HCI measurements are included in this archive. Fixed high rates can stutter; 88.2/192 kHz are not supported by the native patch.

## Contents

- `build-lhdc-control-v43.sh`: exact tested desktop build script.
- `source/lsposed-v43/`: full Java, manifest, LSPosed entrypoint, compile-only stubs.
- `packages/`: original test5 and test3 fallback Magisk ZIPs, unmodified.
- `LHDC-Quality-Test-v3.apk`, `source/lsposed/`: original rollback APK and source.
- `source/adaptive/`, `source/history/`, `source/magisk-template/`, stock-to-test5 delta and reconstruction script: native source and patch history.
- `evidence/`: original fixed/adaptive logs and extracted CSVs.
- `IMPLEMENTATION.md`, `VERIFICATION.md`, `ISSUE-COMMENT.md`, `source/history/original-handoff/`: original November 30 upstream-review documents and historical status, retained unchanged; their pending items are not new results.
- `VERIFICATION-v43.md`: current packaging and user test status.
- `SHA256SUMS.txt`: contents integrity manifest.

The native library is exact-build-specific, not a general-purpose ROM patch. Keep recovery access, retain the original modules, and disable both modules before a ROM upgrade incorporating a fix. Review applicable redistribution rights before sharing binaries. No private key or raw Bluetooth capture is distributed.
