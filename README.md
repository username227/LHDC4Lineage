# LHDC4Lineage

Experimental LHDCv5 bitrate control for LineageOS 24 (Android 17, ARM64). Development baseline: native Magisk module **0.3.4-test9** and LSPosed control app **v4.3**. Not a general-purpose release or an official LineageOS project.

## Current status

On Motorola Moto G84 (`bangkk`), LineageOS `24.0-20261211-NIGHTLY-bangkk`, the module generated the expected patched library on-device and Bluetooth loaded it after a manual off/on toggle. The native encoder reported successful changes to 500, 600, 700, 800 and 900 kbps on December 13, 2026. Full regression and adaptive retesting are pending. Other phones are untested.

The module patches a copy of the installed library after structural and byte validation. It supports two validated layouts; unknown or incompatible layouts are rejected. It does not ship a full replacement Bluetooth library or modify the APEX on disk. A stable boot-time mount and broader discovery are development goals, not completed features. Keep recovery access; disable the module and reboot if needed.

## Repository layout

- `module/`: unmodified test9 Magisk module, including both guarded profiles and generated patch chunks.
- `source/adaptive/`: native adaptive controller assembly and linker input.
- `source/lsposed-v43/`: exact v4.3 app and LSPosed sources, compile-only API stubs.
- `build-lhdc-control-v43.sh`: original v4.3 APK builder (requires Android SDK, JDK and local signing key; no key is included).
- `build_profiles.py`, `make-chunks.py`, `reconstruct-original.py`: historical profile generation utilities. The original profile generator needs local test5 reference artifacts, which are not redistributed here.
- `source/history/`, `source/lsposed/`, `source/magisk-template/`, `docs/historical-test5/`: previous implementation and review material; historical instructions are not current install guidance.

## Building the existing baseline

Run `python3 make-chunks.py .` to regenerate the binary patch chunks if necessary. From the repository root, package the module with `(cd module && zip -r ../LHDCv5-Quality-Adaptive-v0.3.4-test9.zip .)`.

Build the control app with `bash build-lhdc-control-v43.sh "$PWD/LHDC-Control-v43.apk"`. This uses the existing local test signing key; see the historical v4.3 documentation for details. Scope the LSPosed module to `com.android.bluetooth` only.

The separate LHDC audio-policy module is required on the tested phone but its source has not yet been imported. The signed v4.3 APK is not part of the source archives available for this import. Full original/patched Android Bluetooth libraries, historical binary packages, raw logs and signing keys are intentionally omitted. The repository includes the existing GNU GPL v3 license. Review third-party licensing and redistribution rights before release.

## Before a public beta

- Identify the primary zygote reliably and improve Bluetooth startup handling.
- Implement guarded dynamic discovery of patch locations; retain fail-closed behavior.
- Verify all fixed rates and adaptive behavior on the Moto G84.
- Add the audio-policy module, app icon, repeatable build/packaging and tester instructions.
- Invite other ARM64 LineageOS 24 devices for testing, without claiming universal compatibility.
