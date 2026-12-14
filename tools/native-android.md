# Phase 2D: native Android integration (test14)

`tools/native-patcher/main.go` ports the Python locator and generator to Go.
The build embeds the two existing JSON recipes directly, avoiding duplicate
recipe copies in the repository. Go 1.23.2, CGO_ENABLED=0, android/arm64,
trimpath and a stripped PIE executable were used for the initial test ZIP.
It requires Android's `/system/bin/linker64` but no additional shared
libraries or installed language runtime. No prepatched Bluetooth library
is distributed.

Build on a desktop with Go and zip installed:

```
tools/build-native-module.sh /absolute/path/to/LHDCv5-test14.zip
```

The helper invokes Magisk BusyBox xz. It validates XZ stream framing, index
CRC, sizes, every indexed block header CRC, and each LZMA2 dictionary size
(up to 64 MiB). Only single-filter LZMA2 blocks are accepted. LZMA2 chunk boundaries must
also agree with the index, so an unreviewed block cannot hide behind a forged
index. It invokes BusyBox
directly, bounds its runtime at four seconds and output at the indexed size
(up to 64 MiB), and retains
all ten dependency-region checks and canonical geometry fingerprints from
the Python generator. Known input hashes are used solely for output digest
assertions, never for choosing offsets or authorization. The helper verifies
reverse deltas, the generated ELF and bitrate tables, rereads the input,
and creates its output exclusively. It does not mount or modify the input.

`module/patch-dispatch.sh` selects the native helper by default. The unchanged
test12 shell patcher is an explicit recovery mode only: create
`/data/adb/modules/lhdc_quality_800/legacy-patcher` and reboot. Remove the
marker and reboot to use the native helper again. A rejection never silently
falls back to the old patcher. Missing executable or decompressor failure
also fails closed. All early/late deadlines, namespace checks, mount rollback,
APEX identity verification, and Bluetooth preference behavior are unchanged.
The existing `late-only` marker remains available. Do not remove dependency
guards to accept an unfamiliar layout.

## Validation

```
python3 tests/test-native-android-port.py NOVEMBER.so DECEMBER.so [OTHER.so ...]
sh tests/test-early.sh
sh tests/test-zygote.sh
```

Host Go executable reproduced the expected November and December binaries,
including the Samsung microG November sample and December G84, Xiaomi and
Samsung samples. Tested against the Python oracle with mutated guard regions,
invalid architecture, truncated/altered debugging data, occupied cave,
already-patched input, existing output and unrelated build-ID modification.
Dispatcher tests confirm that a rejection cannot select the legacy path
without an explicit recovery marker. Test14 also checks direct decoder
invocation, oversized and invalid dictionaries in the first and last blocks,
and premature LZMA2 end markers; all fail before invoking BusyBox where
applicable. Host early/late and zygote transaction tests pass.

The Android executable was cross-compiled and its ELF interpreter inspected;
test13 executed on the G84 but the decoder aborted because of the 128 MiB
virtual address-space limit (exit 134). The same BusyBox command without that
limit decoded 2,773,312 bytes in 0.07 seconds. Test14 removes that limit and
checks each block dictionary instead. Actual test14 boot timing and Bluetooth
playback still require device verification. Desktop runtime
was approximately 0.3–0.5 seconds for the known inputs and roughly 100 MiB RSS
on the host; that is not an Android performance guarantee. There are still
only two distinct reviewed native layouts, and device audio policy work is
unchanged. A third unseen layout can be evaluated when it becomes available;
it is not a release-development prerequisite.
