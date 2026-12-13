# Phase 2A: native layout investigation

Test12 (4691016) remains the device-verified runtime baseline. This is research
only; no change to the installed patcher or binary payload.

## Inputs

* Reconstructed November stock ELF SHA-256:
  `09a611a604769e60b4ae7f4b22c567b0d50098912d6594f15d311329599eae0c`
* December 11 stock ELF SHA-256:
  `1d10e5d43cda3231e1b2eb67284e367b3d2898ee63f9f4e46e590b4d3697621b`

Both files are AArch64 ELF64 little-endian shared libraries. Both retain an
XZ-compressed mini ELF in .gnu_debugdata, with a .symtab and .strtab containing
LHDC and C++ function names, values and sizes. Extracting this section using
Python lzma and inspecting it using nm -n -S -C confirms:

| Function | November | December | Size |
| --- | ---: | ---: | ---: |
| A2dpCodecConfig::setCodecUserConfig | 0x801744 | 0x8fa004 | 0x418 |
| A2dpCodecConfigLhdcV5Base::setCodecConfig | 0x920780 | 0x9207e0 | 0x185c |
| A2DP_VendorGetMaxBitRateLhdcV5 | 0x92226c | 0x9222cc | 0x184 |
| A2DP_VendorGetMinBitRateLhdcV5 | 0x9223f0 | 0x922450 | 0x188 |
| a2dp_vendor_lhdcv5_encoder_init | 0x922af8 | 0x922b58 | 0x804 |
| a2dp_vendor_lhdcv5_send_frames | 0x92379c | 0x9237fc | 0xbd8 |
| lhdcv5_enc_ffi_set_bitrate_index | 0x39433c | 0x39433c | 0x94 |

All twenty instruction patch chunks (08–27) have identical original bytes
and function-relative offsets in the two inputs. The replacement bytes for
chunks 08–24 also match; chunks 25–27 branch to the relocated controller.
These are observations, not permission to patch an arbitrary function with
the same name or size.

## Other targets

* All four contiguous Rust bitrate tables (240 bytes from 0x109644) match
  uniquely in each complete ELF. Preserve the fourth (192 kHz) table.
* The four additional read-only data edits (chunks 04–07) have unique identical
  32-byte contexts in both ELFs. Their positions shift by four bytes.
* The executable PT_LOAD ends at 0xdaa010 / 0xdaa080. The next PT_LOAD begins
  at 0xdab000. The 4080 / 3968 byte gaps are all zero in these inputs. The
  existing controller chunk is 747 bytes. Do not assume any gap is usable:
  inspect segments, section ranges, virtual/file mapping, alignment, and
  overlap before extending p_filesz/p_memsz.
* The controller's native setter is symbol-resolvable; its log_print target is
  the __android_log_print PLT entry (0xda8770 / 0xda87e0). Resolve PLT via
  dynamic relocation and validate the actual stub.
* The send_frames hook's preceding ADRP x20 points at globals page 0xe2f000
  in both samples. The controller also depends on fixed field offsets, register
  liveness, state storage, and exact return paths. Those require explicit
  validation before any relocation. Chunk17 also references a replacement
  diagnostic string through ADRP/ADD and must be relocated correctly.

## Source correspondence

Official LineageOS lineage-24.0 (current branch, not the exact nightly source):

- [a2dp_codec_config.cc](https://github.com/LineageOS/android_packages_modules_Bluetooth/blob/lineage-24.0/system/stack/a2dp/a2dp_codec_config.cc#L384)
- [a2dp_vendor_lhdcv5.cc](https://github.com/LineageOS/android_packages_modules_Bluetooth/blob/lineage-24.0/system/stack/a2dp/a2dp_vendor_lhdcv5.cc#L1402)
- [a2dp_vendor_lhdcv5_encoder.cc](https://github.com/LineageOS/android_packages_modules_Bluetooth/blob/lineage-24.0/system/stack/a2dp/a2dp_vendor_lhdcv5_encoder.cc#L602)
- [Rust bitrate table selection](https://github.com/LineageOS/android_packages_modules_Bluetooth/blob/lineage-24.0/system/audio/codecs/lhdcv5/src/lhdc_api/lhdc_api_internal.rs#L356)

## Proposed implementation order

1. Build a read-only ELF locator with strict bounds checks, symbol uniqueness,
   executable segment checks, and signature validation. Test without selecting
   by date or whole-file hash.
2. Validate data anchors and their code references; verify control flow,
   PC-relative references, ABI, field layouts and dependencies. Do not treat
   matching patch bytes alone as sufficient compatibility proof.
3. Generate branches, ADRP/ADD instructions and controller relocations from
   discovered addresses; validate branch range, segment extension and padding.
4. Reproduce both baseline patched SHA-256 values byte for byte and test
   malformed, ambiguous and altered binaries. Test a genuinely unseen ROM
   before claiming general compatibility.
5. Integrate a bounded on-device locator only after these checks. Keep test12
   boot/mount logic and known guarded profiles intact initially. Unknown or
   unsupported layouts must fail closed.

Mini debugging symbols may be missing on other ROMs. Symbol discovery is a
candidate strategy, not a universal compatibility guarantee. If symbols are
absent, reject or use an independently validated signature locator in a later
iteration. The two samples are from the same device and are not sufficient
cross-device evidence.

## Cross-device ROM validation (2026-12-13)

Two additional targets were randomly selected from the official lineage-24.0
build roster, excluding bangkk. Stock lib64/libbluetooth_jni.so was extracted
from the Bluetooth APEX in each official signed ROM:

| Device | ROM nightly | Platform |
| --- | --- | --- |
| Xiaomi Redmi Note 10S (rosemary) | 20261209 | MediaTek MT6785 |
| Samsung Galaxy Tab S7 LTE (gts7l) | 20261208 | Qualcomm SM8250 |
| Motorola Moto G84 (bangkk) | 20261211 | Qualcomm SM6375 |

All three libraries are 15,053,000 bytes, ELF64 AArch64, Android API 37,
Build ID 6df74c7adf8a9195a1e0aa7e3ab3c879. SHA-256 matches the December
stock input above. Direct cmp against the Motorola file confirmed exact
byte-for-byte equality for each of the two new inputs.

The unmodified test12 patch-library.sh was executed separately against each
new input using BusyBox ash on Linux. Both selected profile 20261211,
completed all guards and reverse-delta verification, and generated identical
outputs with SHA-256:
`a9e49c56b41c87f0a79912695df4e3546302c267aa33f655ccd37b878a2bc5e4`.

This demonstrates cross-device file transformation compatibility for these
specific builds, including the MediaTek target. It does not establish
successful on-device mounting, HAL routing, LSPosed hooks, or playback on
either additional device. There are still only two distinct baseline native
layouts; these new samples do not independently test a third layout. Dynamic
discovery remains useful for future common Bluetooth builds and variants.

The device trees differ in vendor audio policy, including offload settings,
absolute versus relative includes, and MediaTek legacy HAL configurations.
Soong cc/strip.go retains mini debug information by default unless stripping
options override it. Neither finding guarantees every future ROM will
include identical native libraries or mini debug symbols.
