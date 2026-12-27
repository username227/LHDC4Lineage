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
ABI compatibility for arbitrary builds. Dedicated placement is generalized
within the checked geometry class but authorization is deliberately **exact
stock SHA-256** for the experimental Dec 18 path, stronger than the old
region guards. A new hash must not be admitted based solely on patch-site
matches. Dec 25 remains untested. No stock or patched ROM bytes are distributed.

Local desktop regression:
```
python3 tests/test-native-dedicated.py NOVEMBER.so DEC11.so DEC18.so
python3 tests/test-native-android-port.py NOVEMBER.so DEC11.so DEC18.so
```
The first test checks exact historical output hashes and the new output,
unchanged mapping, hook branches, and malformed input rejection. Go host
structural tests use a synthetic ELF. Test module is experimental; Android
dynamic linker acceptance and actual Bluetooth playback are not established
by static ELF parsing. Run the native helper read-only against the original
library before installing the module and check the expected output hash.
Device validation should start with the Dec 18 nightly and only then move to
Dec 25. Keep a known recovery route to disable the module if Bluetooth fails.
