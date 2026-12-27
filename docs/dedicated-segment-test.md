# Experimental dedicated executable segment (December 18)
 
The old tail placement remains unchanged for existing authorized layouts. For
insufficient RX tail space, a 4 KiB aligned dedicated RX PT_LOAD is appended
after both the original file and virtual memory extents. The expanded PHDR
table is placed in verified all-zero padding after the first read-only LOAD,
and only that LOAD's length is extended. Original LOAD addresses,
permissions, writable sizes, section headers and original PHDR bytes are
preserved. No writable executable mappings. Full reverse-delta checks and
existing instruction, table, PLT, globals and relocation checks remain.

December 18 input SHA-256:
cdfee746d73adbc50d38de18c28fe6a3202dabd83ff3f5a859df46bb6b46f07b

Expected output:
718dc638a60177bba118973889d7218d5c51867cee4ca4b9c7be0ead92c4e707

The actual tail is 128 bytes; the controller is 748 bytes. The new PHDR
table is at 0x3142d0 (672 bytes); new LOAD offset 0xe5a000, VA 0xe63000.
Comparing the seven targets to the Dec 11 input, all sizes and patch-site
bytes match; changed instructions are PC-relative B/BL and ADRP only.
The globals candidate moves from 0xe2f000 to 0xe2e000. This is not a proof of
ABI compatibility for arbitrary builds. On Dec 18, test1 booted with the
expected patched inode and the native encoder confirmed 800 kbps; the user
confirmed working bitrate telemetry.

Test2 restores the original coherent region-digest and geometry authorization
for both placement paths. The two prior guard sets are unchanged. A third
reviewed set covers Dec 18: the original ten regions (including the short RX
tail), plus the verified padding containing the relocated PHDR table.
The dedicated geometry includes the controller VA and new PHDR placement;
the output-only appended file offset is excluded because nonallocated file
length may vary. It is recalculated and bounded when generating the output.
The full-file input SHA-256 above is only a regression identity with an
expected output assertion, not an authorization selector. A different build
ID or nonallocated file length can be accepted when all guarded dependencies
and runtime geometry still match. A change to guarded code/data or geometry
still requires review. Dec 25 remains unexamined and unapproved.
No stock or patched ROM bytes are distributed.

Local desktop regression:
```
python3 tests/test-native-dedicated.py NOVEMBER.so DEC11.so DEC18.so
python3 tests/test-native-android-port.py NOVEMBER.so DEC11.so DEC18.so
```
The first test checks exact historical outputs, mapping, hook branches,
acceptance of different build IDs and nonallocated file lengths, and fail-closed
rejection of guarded mutations. Set LHDC_NATIVE_PATCHER and BUSYBOX to absolute
paths to run the same fixtures and mutations against the compiled Go helper.
Go host structural tests also use a synthetic ELF. The test2 output for the
Dec 18 original matches the device-verified test1 output byte for byte.
Test2 still requires on-device boot verification before the Dec 25 OTA.
Keep a known recovery route to disable the module if Bluetooth fails.
