# Phase 3: audio routing and sample-rate scope

## Beta decision

Require an up-to-date ARM64 LineageOS 24 build with working native Bluetooth audio routing. Do not install an audio-policy overlay, change offload properties, modify AML, or restart audioserver. Unofficial builds missing upstream routing support are outside the beta scope.

## Evidence

- Motorola sm6375-common commit [7a3abf0](https://github.com/LineageOS/android_device_motorola_sm6375-common/commit/7a3abf0c7f7620b6735dfce0ac381e840bebd088), 2026-10-30, adds fallback software A2DP routes while preserving the configured hardware offload formats.
- On the Moto G84, native module 0.3.9-test14 and control app v4.3 worked with the separate android17-lhdc-a2dp-universal module disabled. The user confirmed two successful reboots, including with headphones available throughout boot. The intermittent routing failure is not conclusively resolved.
- Runtime capture on 2026-12-13 confirmed A2DP_SOFTWARE_ENCODING_DATAPATH at 48 kHz/16-bit, an 800 kbps fixed target and adaptive targets 400, 500, 600, 700, 800, 900, then 800 kbps. These are encoder-reported targets, not independent packet measurements.
- The active vendor audio service loads /vendor/lib/libbluetooth_audio_session_aidl.so (32-bit); the Bluetooth JNI process is 64-bit.
- Upstream rosemary and gts7l device trees already include software A2DP routes; gts7l also preserves a spatializer route. These are source-level checks, not runtime tests. Not every official device has been audited.

## Deferred: 192 kHz

The AIDL software PCM capability list in android_hardware_interfaces/bluetooth/audio/utils/aidl_session/BluetoothAudioCodecs.cpp contains eight rates through 96000 Hz. Both GetSoftwarePcmCapabilities and IsSoftwarePcmConfigurationValid use the shared capability object. The adjacent LDAC offload table also contains 44100, 48000, 88200, 96000; indiscriminate pattern replacement is unsafe.

A proper extension must retain all existing rates (including 88200), validate capability enumeration and acceptance, investigate A2DP software provider queue sizing and policy/HAL constraints, and verify negotiated receiver and encoder operation. The tested headset does not expose 192 kHz. No HAL binary patch is included for beta; defer until suitable testing hardware is available.
