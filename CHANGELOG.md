# Changelog

## v0.5.3
- Fixed LHDC compatibility with newer LineageOS Bluetooth libraries that lack sufficient executable padding.
- Added dedicated executable segment allocation while retaining guarded dynamic patching.
- Improved early boot patching and reduced the likelihood of Bluetooth initialization races.
- Improved boot diagnostics and mount rollback safety.
- Added regression tests for native patching and boot timing.
- No functional changes to LHDC Control.

## v0.5.2
- Added automatic update mechanism to the Magisk module.

## v0.5.1
- Fixed intermittent loss of live bitrate reporting in LHDC Control.
- Improved retention of native encoder telemetry across app restarts and Bluetooth log expiration.
- Magisk module functionality unchanged.

## v0.5.0
- Initial public release.
- Added LHDCv5 support for compatible ARM64 LineageOS 24 builds.
- Added adaptive and fixed bitrate controls up to 1000 kbps, subject to codec capabilities.
- Added sample rate and bit depth controls with live bitrate reporting.
- Implemented compatibility checks and guarded Bluetooth library patching.
