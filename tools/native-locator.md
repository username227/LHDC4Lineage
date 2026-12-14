# Phase 2B: read-only native candidate discovery

Run `python3 tools/locate-native.py /path/to/libbluetooth_jni.so` on a Linux
host. The only dependency is Python 3 with its standard-library XZ decoder.
The input is opened read-only. Output is JSON; exit 1 indicates rejection.
The tool is not part of the Magisk module and cannot authorize patching.

The recipe describes the existing test12 patch in terms of exact mangled
function names, known function sizes, function-relative original bytes, and
unique read-only data signatures. It contains no absolute patch addresses,
ROM dates or whole-library checksums. These are deliberately conservative
constraints: changed code generation or missing mini debug info can cause
rejection even when a layout could in principle be supported.

The locator parses the outer ELF and bounded XZ mini ELF, maps addresses via
PT_LOAD, finds 20 code and seven data edits, and identifies the executable
segment size fields and a 748-byte controller placement candidate. The
historical diff lists cover only 10 bytes of the size fields and 747 bytes of
the controller; the locator reports the full 16 and 748 byte regions.
It also resolves the setter symbol, log PLT entry (validating the GOT target),
and an ADRP-derived globals page candidate.

`candidate-only` is NOT a patch compatibility decision. The original-byte
checks do not validate full function control flow, data cross-references,
register liveness, ABI, field offsets or adaptive state ownership. The
controller placement is also only a candidate, not authorization to extend
the segment. These are prerequisites to dynamic generation in Phase 2C.
The verified test12 guarded profiles and boot logic remain unchanged.

## Regression tests

```
python3 tests/test-native-locator.py NOVEMBER_ORIGINAL DECEMBER_ORIGINAL \
    ROSEMARY_ORIGINAL GTS7L_ORIGINAL
```

The test harness (not the locator) uses the historical profiles as independent
expected locations. The last two inputs are optional, and are expected to
have the December layout. The stock binaries are not distributed in this
repository. The November stock input is the verified reconstructed original,
not the previously uploaded stripped library with SHA-256 737bfcb6....

Verified on the two distinct G84 layouts and the byte-identical December
rosemary and gts7l inputs. All 29 candidate offsets match. Corrupt/truncated
ELF, wrong machine, missing or damaged debug info, altered target bytes,
duplicate signatures, invalid PLT and nonzero cave padding reject. An unrelated
build-ID edit succeeds. This does not yet test a third independent layout,
Android integration, or actual playback on other devices.
