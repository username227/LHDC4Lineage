# Verification and submission gate

**HOLD: HCI capture of adaptive test5 and extended regression/thread-safety review remain pending.** Do not represent this bundle as a stable public release. Tests were conducted on one phone/headphone combination. No claim of lossless LHDC encoding, zero receiver-side loss, or stability on other devices is made.

## Confirmed so far

The test3 fixed encoder log shows fixed 256–900 at 44.1/48 and 1000 at 96 for tested combinations; test2 established all six 48 kHz fixed steps 400–900. Not every fixed bitrate/sample-rate/bit-depth combination has been retested on test5. Test5 retains the fixed tables; it passed persistent boot on the test device (expected/loaded inode 20022 for that boot and frozen payload SHA-256). The six adaptive configurations have logs of successful runtime increases and congestion-triggered decreases, preserving quality index 13. No TX overflow warnings appear in those particular captured adaptive logs; that is not evidence of zero packet loss. User reported no noticeable stutter during 44.1 adaptation and similar behavior at 48/96. Prior fixed 800 at 48 kHz capture reportedly measured ~803.28 kbps with zero RTP sequence gaps over ~63 s (capture not available in this bundle; do not present as fresh independent test5 verification).

| kHz | bits | attempted kbps | fallback kbps | queue at reduction | time at peak (s) |
|---|---:|---:|---:|---:|---:|
|44.1|16|800|700|17/28|3.018|
|44.1|24|800|700|17/28|4.100|
|48|16|900|800|16/28|1.501|
|48|24|900|800|21/28|0.980|
|96|16|900|800|18/28|1.560|
|96|24|900|800|19/28|1.344|

Source: `evidence/test5-adaptive-six-configurations.log`. Extracts in adjacent CSVs. Adaptive 1000 is not reached on this connection, though fixed 1000 at 96 kHz was accepted in test3. No over-air guarantee at 900/1000.

## Independent HCI check (next)

1. Enable full Bluetooth HCI snoop logging on the device, if available; start clean capture before connecting/playing. Preserve a synchronized logcat of `Init Encoder`, `set target bitrate succeed`, `set target quality succeed`, `LHDC ABR`, and TX queue messages. Test 48 kHz / 24-bit / option 1 continuously for at least two minutes including the first 900 attempt and retry; optional longer test to observe 120/300-second backoff. Include fixed 800 control on test5. Repeat at other sample rates as feasible. Obtain the capture via the device's root/bugreport workflow; disable snoop logging after testing.
2. Identify outgoing A2DP media channel using L2CAP signaling, reassemble fragmented HCI ACL/L2CAP SDUs, parse actual RTP and LHDC payload layout. Exclude HCI/L2CAP/RTP/codec headers appropriately; account for frame headers explicitly. Do not count all ACL traffic or retransmissions as encoded audio. Report wall-clock throughput and media-time throughput separately, count sequence discontinuities (including wraparound), timestamp anomalies, packet sizes, and frame counts. Exclude transition/mixed-rate windows from plateau measurements and note capture truncation.
3. Correlate each plateau and transition with encoder logs. Verify actual payload bitrates (allow for framing/rounding), sequence continuity, and recovery to 800. Check if new frame sizes/packet grouping take effect immediately after native setter. Sender HCI shows host-to-controller traffic, not over-the-air delivery or remote decoding; note this limitation.
4. Write findings into `evidence/HCI-RESULTS.md` (not yet supplied); attach sanitized summaries and a capture only if privacy permits. Raw Bluetooth snoops may contain device addresses, names, unrelated traffic, audio, or other sensitive information. Inspect before sharing; prefer relevant derived statistics.

## Remaining checks

- [ ] Capture and independently verify adaptive test5 bitrates and packet continuity.
- [ ] Confirm fixed 400 and 800 remain fixed under test5, then sweep other fixed options across supported rates as feasible.
- [ ] Pause/resume, disconnect/reconnect, repeated switching, other codecs, and reboot with Bluetooth enabled/disabled.
- [ ] Confirm actual stock ROM fingerprint/build and Bluetooth APEX version (`adb shell getprop ro.build.fingerprint`, `adb shell getprop ro.build.version.incremental`, `adb shell getprop ro.build.version.release`); remove identifiers as appropriate.
- [ ] Review native thread-safety / lifetime and setter failure behavior; request maintainer source review if not resolved.
- [ ] Obtain the installed LSPosed APK if submitting binaries; check redistribution rights and remove any sensitive captures.
- [ ] Update issue draft to reflect the actual HCI findings and outstanding limitations. Do not claim checks that were not performed.

## Retrieve the exact installed LSPosed v3 APK

The actual signed APK was not available in this workspace. From the laptop with ADB connected, run:

```sh
adb shell pm path org.lhdc.qualitytest
adb pull "$(adb shell pm path org.lhdc.qualitytest | tr -d '\r' | sed -n 's/^package://p' | head -n1)" LHDC-Quality-Test-v3.apk
sha256sum LHDC-Quality-Test-v3.apk
```

If multiple APK paths are shown, preserve all relevant split APKs. Alternatively build locally from `source/lsposed/lhdc-quality-hook-v3-build.sh` with JDK and Android SDK platform/build tools. This generates a new local signature; it is not a byte-for-byte reproduction of the installed signed APK. Enable only for the Bluetooth process/package as appropriate.

## Safety and update behavior

Experimental, exact-build only. Test5 ZIP replaces the prior module with ID `lhdc_quality_800`. Retain test3 fallback, root access and Magisk recovery. Do not install on a different build. The module requires existing working LHDC audio policy and LSPosed v3 for quality switching. Its startup mechanism includes an existing **bounded** readiness loop (90 checks, 2 s apart, late-start only); no new adaptive startup loop, daemon or forced Bluetooth restart. Early/late preflight checks all relevant target hashes before mounting in each invocation; unknown hashes cause a fail-closed exit, missing APEX paths cause bounded retry. This reduces update risk but cannot guarantee a clean boot in every configuration. Disable/uninstall both Magisk and LSPosed modules before an OTA incorporating the fix, then reboot. Stock APEX files are not rewritten. For unexpected behavior, disable the Magisk module using Magisk Manager or, where ADB root is accessible, `adb shell 'su -c "touch /data/adb/modules/lhdc_quality_800/disable"'`, disable LSPosed hook if necessary, and reboot. Do not bypass checksum guards. Do not change the frozen code absent evidence of a defect.
