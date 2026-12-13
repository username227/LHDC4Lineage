# Phase 2C: guarded desktop native patch generation

This prototype extends the read-only locator with dynamic generation of the
existing test12 edits. It is not part of the Magisk module, and test12's
verified boot logic and runtime patcher are unchanged.

```
python3 tools/generate-native.py STOCK.so OUTPUT.so
```

Only Python 3 and its standard library are needed. The generator finds the
locations using `locate-native.py`; it never selects replacement addresses
from historical profile offsets, build dates, or whole-library hashes. It
requires a new output path, and validates the complete output in memory
before writing it. Do not install the resulting file on an unverified device.

## Generation

* Reuse the reviewed fixed-rate replacements at their discovered locations.
* Generate the negotiation diagnostic ADRP/ADD pair using the unique
  `HIGH (900 Kbps)` string, checking the original target and both words.
* Relocate the 748-byte adaptive controller assembled from
  `source/adaptive/test5.S`. The JSON template is the original relocatable
  object's `.text`, with ten external relocations unfilled. The generator
  encodes and checks all ten B/BL/ADRP relocations with the discovered setter,
  log PLT, globals page and guarded send_frames-relative return sites.
* Generate the three hook branches and extend the executable segment's
  file and memory sizes. Preserve the original ELF sections, 192 kHz bitrate
  table, all bytes outside the intended edits, and total file length.
* Reparse the result, verify the controller executable mapping, verify the
  bitrate tables, and reverse the delta to reproduce the input exactly.

## Authorization limits (important)

Candidate discovery and generation are separate from compatibility approval.
This implementation retains all ten historical test12 guard regions, located
relative to ELF headers, sections, segment boundaries and discovered functions.
The Rust and codec guard regions use their reviewed function-relative spans.
One coherent set of original region digests must match, including the program
headers. An additional geometry fingerprint binds the guard content to the
reviewed mappings, discovered addresses and allocated sections. This prevents
identical PC-relative bytes at an unreviewed position from being treated as
proof of compatibility. Fingerprints never provide patch addresses.

Consequently, this is **dynamic generation for the two reviewed layouts**, not
an automatic compatibility decision for new layouts. It deliberately rejects
changed dependency regions and geometry, including otherwise plausible new
compiler layouts. It accepts an unrelated build-ID modification without a
whole-file hash allowlist. The conservative guards preserve the previously
reviewed register use, control flow, native field offsets and state access
assumptions; they are not a fresh proof of those properties for arbitrary
code or of receiver compatibility. Do not remove or weaken these guards just
to accept a third binary. Before Android integration, obtain an independent
layout and validate or generalize the dependency/geometry checks; maintain
fail-closed behavior when the ABI or state ownership cannot be established.

## Regression tests

```
python3 tests/test-native-generator.py NOVEMBER_ORIGINAL DECEMBER_ORIGINAL \
    ROSEMARY_ORIGINAL GTS7L_ORIGINAL
```

The last two files are optional and match the December fixture exactly. The
historical offsets, original bytes, output bytes and whole-file reference
hashes are used only in the regression oracle. The generator doesn't read
those profile files. Verified exact reproduction of both historical output
hashes on all four stock inputs, and exact preservation of original files.
Tested the rejection of changed prologues and setter code even when locator
signatures still match, changed read-only and writable data, PLT changes,
changed geometry, occupied padding, corrupted debug data, truncation,
already-patched input, and out-of-range or unaligned relocations. Existing
output files are not overwritten and rejected input creates no output.

Add `--toolchain` to independently compile and link the original controller
using clang, ld.lld and llvm-objcopy, comparing the complete output against
Python's relocation encoder at three different controller positions. This
passed at the November position and two synthetic positions, including a
page boundary crossing. Synthetic addresses test the encoder, not an actual
third ROM's ABI. No Android execution or new device playback was tested.
