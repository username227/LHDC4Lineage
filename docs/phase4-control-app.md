# Control app 0.4.4-test1

Test candidate for use with the unchanged native Magisk module 0.3.9-test14. Package org.lhdc.qualitytest, version code 8. Keep the existing signing certificate for an in-place upgrade. Bluetooth-only LSPosed scope and CONTROL_V4 request protocol are unchanged.

Changes: original adaptive headphones launcher icon, direct source build, lifecycle-aware native encoder telemetry, mode and PCM validation, and status recheck after log collection. Unknown telemetry is displayed as unavailable instead of substituting a requested rate. These are log-derived encoder targets, not independently measured transport bitrates.

## Build and install

From the repository root, with a JDK, Android SDK platform 34 or newer, build tools, and the existing local signing key:

```sh
tests/test-control-telemetry.sh
bash tools/build-control-app.sh "$PWD/LHDC-Control-v44-test1.apk"
adb install -r LHDC-Control-v44-test1.apk
```

Set ANDROID_SDK_ROOT and LHDC_SIGNING_KEY if needed. The latter must refer to the key used for the installed APK; do not uninstall the working app to bypass a signing mismatch. Reboot after installation to reload the LSPosed code. Retain test14 and keep the separate audio-policy module disabled on the tested G84.

## Smoke test

1. Confirm launcher icon and app opening, root access, and LSPosed scope.
2. With LHDC playing at 48 kHz/16 bit, check a fixed mode (800), adaptive, and return to fixed. Confirm native readout and audio continuity.
3. Switch to LDAC, then back to LHDC; disconnect and reconnect the headphones. Old bitrate values must disappear while inactive, and return only with current reports.
4. Pause/resume and reopen the app. If native logs cannot establish the rate, unknown is acceptable; note persistent blank readouts during ordinary playback.
5. Check 96 kHz and 1000 kbps if convenient. Full mode/format regression belongs to Phase 6.

Offline Java telemetry checks including the G84 adaptive replay passed (19). The user successfully compiled and installed v4.4-test1, passed the eight smoke checks on the G84 (static at fixed 900 kbps, consistent with prior link behavior), and subsequently built and visually verified the refined layout. No cause of the 900 kbps static has been proven. No native code, quality hooks, HAL, or audio policy changes are included in this candidate.
