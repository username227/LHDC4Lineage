# LHDC4Lineage

Experimental LHDCv5 bitrate control for LineageOS 24 (Android 17, ARM64). Development baseline: native Magisk module **0.3.9-test14** and LSPosed control app **0.4.4-test1** (verified). Not a general-purpose release or an official LineageOS project.

## Current status

On Motorola Moto G84 (`bangkk`), LineageOS `24.0-20261211-NIGHTLY-bangkk`, the dynamic native patcher generated the expected patched library during early boot, and the Bluetooth process inherited the patched mount. Fixed and adaptive bitrate operation and native software A2DP routing were confirmed on December 13, 2026. Full regression testing is pending. Other phones are untested.

The module patches a copy of the installed library after structural and byte validation. It supports two validated layouts; unknown or incompatible layouts are rejected. It does not ship a full replacement Bluetooth library or modify the APEX on disk. The early mount is verified on the tested phone; a late verification path remains available. Keep recovery access; disable the module and reboot if needed.

## Repository layout

- `module/`: test14 Magisk module, including both guarded profiles and generated patch chunks.
- `source/adaptive/`: native adaptive controller assembly and linker input.
- `source/lsposed-v43/`: control app and LSPosed sources (v4.3 baseline with development refinements), compile-only API stubs.
- `tools/build-native-module.sh`: builds the dynamic Android patcher and packages the Magisk module.
- `tools/build-control-app.sh`: builds the APK directly from the checked-in sources (requires Android SDK, JDK and local signing key; no key is included).
- `build-lhdc-control-v43.sh`: historical self-contained v4.3 APK builder.
- `build_profiles.py`, `make-chunks.py`, `reconstruct-original.py`: historical profile generation utilities. The original profile generator needs local test5 reference artifacts, which are not redistributed here.
- `source/history/`, `source/lsposed/`, `source/magisk-template/`, `docs/historical-test5/`: previous implementation and review material; historical instructions are not current install guidance.

## Build and distribution

GitHub Actions builds the Magisk ZIP and APK as separate release assets. Both are required for installation. See [build, signing and installation instructions](docs/phase5-packaging.md). The workflow does not publish releases automatically.

## Building locally

From the repository root, build and package the module with `tools/build-native-module.sh "$PWD/LHDCv5-Quality-Adaptive-v0.3.9-test14.zip"`. This requires Go and zip.

Build the control app with `bash tools/build-control-app.sh "$PWD/LHDC-Control-v44-test1.apk"`. This uses the existing local test signing key; see the historical v4.3 documentation for details. Scope the LSPosed module to `com.android.bluetooth` only. See [Phase 4 test instructions](docs/phase4-control-app.md).

The separate LHDC audio-policy module is no longer required on the tested phone. The beta targets up-to-date ARM64 LineageOS 24 builds with functioning native software A2DP routing; no audio-policy overlay or HAL modification is planned. See [Phase 3 findings](docs/phase3-audio-routing.md). The signed v4.3 APK is not part of the source archives available for this import. Full original/patched Android Bluetooth libraries, historical binary packages, raw logs and signing keys are intentionally omitted. The repository includes the existing GNU GPL v3 license. Review third-party licensing and redistribution rights before release.

## Before a public beta

- Verify all fixed rates and adaptive behavior on the Moto G84.
- Verify the CI build and prepare persistent APK signing for public distribution.
- Invite other ARM64 LineageOS 24 devices for testing, without claiming universal compatibility.
