# v4.3 packaging verification

- Original archive: ZIP CRC verified; all 28 entries in its original SHA256SUMS passed.
- Test5 Magisk ZIP is byte-identical to the separately supplied test5 ZIP. Native payload and installation scripts are untouched.
- v4.3 builder copied byte-for-byte from the exact supplied script. Standalone sources extracted directly from its heredocs. Original v3 hook differs only by installation of the controller bridge and error reporting for that installation.
- Shell syntax checked (`bash -n`). No new Android compilation performed here.
- User reported successful on-device build and v4.3 encoder rate changes (600/700/800 kbps). No new independent packet capture or comprehensive regression sweep was performed for this packaging update.
- Signed v4.3 APK must be obtained from the user's laptop or phone. The original v3 signed APK is preserved.
- Historical verification and source-review documents remain as originally supplied; their status should not be mistaken for a new test report.
