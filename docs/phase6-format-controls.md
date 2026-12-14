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

Offline format-pair unit tests are included in the existing telemetry test runner. Device validation pending.
