# PCM format controls (0.4.4-test2)

The Bluetooth-only bridge now reports selectable LHDC PCM combinations with each status query. The app offers 44.1, 48, 88.2 and 96 kHz and 16/24 bit only where the active codec advertises the corresponding pair and current channel mode. 176.4/192 kHz and 32 bit are intentionally not offered. No HAL or native changes.

The separate Apply audio format action preserves all four negotiated codec-specific values, including quality mode, and channel mode. The bridge rechecks the active device and current configuration before calling the same Android setter used for bitrate requests. Android may renegotiate; the app only confirms a matching reported rate/depth and warns if the quality mode changes. Native target telemetry remains independent. A prior bridge without capability reporting leaves format controls disabled.

## Test on the G84
- Upgrade the production-signed APK and reboot; keep the test14 Magisk module.
- Check the recommended Bluetooth scope remains enabled.
- At 48/16 and a fixed rate, change to 44.1/16, 48/24 and 96/24 using only LHDC Control. Check negotiated format, encoder bitrate, playback and ViPER.
- Repeat with adaptive and with 1000 at 96 kHz, then lower the rate and confirm expected cap. Check supported choices match the active receiver, and controls disable on LDAC/disconnect.
- Test a format change while idle, followed by playback. No success is reported solely from setter return.
- Verify bitrate-only changes still work. 88.2 kHz is exposed only if advertised; its physical behavior is not yet verified.

Offline format-pair unit tests are included in the existing telemetry test runner. Device validation completed on the G84 on December 13, 2026. The final app is released as version 0.5.0; test2 is the tested implementation baseline.

## Regression results before v0.5.0

Device: Moto G84, LineageOS 24 nightly 20261211, EDIFIER NeoBuds Planar. Native module test14 and production-signed control APK test2. Clean installation without other LHDC modules, recommended LSPosed scope, and boot patching passed. Early mount completed at uptime 6.71 s, with expected December patched SHA-256 and Bluetooth inheriting the patched inode. All nine fixed modes passed on the tested phone; 1000 is capped at 900 below 96 kHz. Static at 900 and subjective lower sound quality at 96 kHz are observations, not established software defects. At fixed 600 kbps, HAL and native encoder logs agreed at 44.1/48/96 kHz and both 16/24 bit. Adaptive encoder reports showed 400 -> 500 -> 600 -> 700 -> 800 -> 700 -> 600 kbps. Codec switching, reconnects, pause/resume, reboot persistence (until an external codec controller changed the preference), and safe disable/reenable recovery passed. The intermittent routing issue did not recur during these tests; this is not proof it is permanently resolved. Other devices and 88.2 kHz remain unverified physically. The final versioned artifacts still require a brief installation smoke test.
