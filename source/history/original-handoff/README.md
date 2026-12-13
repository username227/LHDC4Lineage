# LHDCv5 quality selection and adaptive bitrate — LineageOS upstream review bundle

**Frozen implementation:** v0.3.0-test5, 2026-11-30. **Submission status: HOLD — independent HCI verification and remaining regression tests pending.** This archive is a technical handoff, not a portable ROM patch or a stable public release.

## What was tested

Moto g84 5G (`bangkk`), LineageOS 24 / Android 17, ARM64 Bluetooth APEX, EDIFIER NeoBuds Planar. The stock library SHA-256 is `09a611a604769e60b4ae7f4b22c567b0d50098912d6594f15d311329599eae0c`; the frozen test5 payload is `cfdec62853fa825fb429a11c70f29fa104373a06f73c83ba379b6a00e27fc676`. The exact ROM source commit was not established; developers must match their source revision before porting. Record the ROM fingerprint and build date before submission.

The original setup limited fixed operation to 500 kbps, had quality-only switching/restart issues, and adaptive operation reset to 400 kbps with no observed upward adjustment. The prototype enables fixed 256–900 kbps at 44.1/48 kHz and 256–1000 kbps at 96 kHz, and implements queue-driven adaptive operation. On this hardware, fixed 900/1000 can stutter; adaptive mode settles at 700 or 800 and reportedly avoids noticeable stutter. This is not proof of general Bluetooth link capacity or of receiver-side delivery.

## Start here

- `IMPLEMENTATION.md`: proposed source-level integration, exact behavior, offsets and open review questions.
- `ISSUE-COMMENT.md`: draft issue update; do not post before completing `VERIFICATION.md`.
- `VERIFICATION.md`: existing results, independent HCI plan, release gates and safety.
- `source/apply-stock-to-test5.py` + `source/stock-to-test5.json`: exact byte delta from the stock library; SHA-256 guarded, no phone access. Reconstructs the frozen payload without earlier module ZIPs.
- `source/adaptive/`: actual ARM64 controller assembly and build/link instructions.
- `source/lsposed/`: exact v3 Java hook, manifest and self-contained APK build script. **The installed signed APK itself was not available for inclusion**; see `VERIFICATION.md` for how to retrieve it. This script generates a locally signed test APK; do not assume its signature matches the installed APK.
- `source/history/`: earlier generators, including the original test5 generator (takes test3 ZIP as input). Direct stock delta is the recommended reproduction route.
- `source/magisk-template/`: unchanged scripts and metadata from the frozen test5 module; not a flashable module by itself.
- `evidence/`: test3 fixed encoder log, test5 adaptive log covering six configurations, extracted CSVs. These logs are host encoder evidence, not an HCI capture.
- `packages/` (full archive only): exact test5 and test3 fallback module ZIPs, unmodified. These include a device-specific Bluetooth binary. Prefer the source/delta-only archive for initial upstream review; distribute binary ZIPs only if permitted by the relevant licenses. No original stock binary, signing key, or raw Bluetooth snoop is included.

## Reconstruct the payload

From the archive root, with a clean copy of the exact stock library:

```sh
python3 source/apply-stock-to-test5.py /path/to/stock/libbluetooth_jni.so ./patched.so ./reconstructed-magisk.zip
sha256sum patched.so
```

The output library must have the frozen SHA-256 above. The reconstructed module ZIP may differ in archive metadata from the distributed original, but the files and payload are intended to match. This is a reproduction of the experimental binary, not a recommendation to flash unsupported hardware.

The module does not permanently replace the APEX library. Its existing early/late scripts perform guarded RAM staging and bind mounts. Disable both the Magisk and LSPosed modules before upgrading to a ROM containing a native fix.
