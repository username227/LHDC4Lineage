# Source integration notes for Bluetooth maintainers

## Scope and provenance

This is an exact-build binary prototype with Java hooks. The source-tree locations below are integration targets to inspect, not a claim that a ready-to-merge Rust/C++/Java diff has been produced or compiled. The exact source revision and all negotiated capability paths need review. No change to the frozen implementation is proposed here.

## 1. Fixed quality selection and negotiation

| UI option | low byte of codecSpecific1 (with 0x8000 tag) | Native quality | 44.1/48 kHz (kbps) | 96 kHz (kbps) |
|---:|---:|---:|---:|---:|
| 1 | 0 | 13 (AUTO) | adaptive 400–900 | adaptive 400–1000 |
| 2 | 1 | 1 | 256 | 256 |
| 3 | 2 | 2 | 320 | 320 |
| 4 | 3 | 3 | 400 | 400 |
| 5 | 4 | 4 | 500 | 500 |
| 6 | 5 | 5 | 600 | 600 |
| 7 | 6 | 6 | 700 | 700 |
| 8 | 7 | 7 | 800 | 800 |
| 9 | 8 | 8 | 900 | 900 |
| 10 | 9 | 9 | 900 | 1000 |

Option numbering is Bluetooth Codec Changer's test UI, not a prescribed upstream public API. Codec type 7 was observed on this framework; use the source codec constant rather than a magic number in a native port. A literal zero codecSpecific1 (untagged preliminary request) is different from tagged 0x8000 (explicit adaptive). Preserve unspecified/default semantics. No separate bit-depth patch; 16 and 24 bit tested. 88.2 kHz is not enabled by this encoder build; 192 kHz is outside this prototype's supported scope. Do not claim a universal quality range; honor peer capabilities and valid configurations.

Relevant binary locations (file offsets for this exact library only): encoder tables `0x109644` (44.1), `0x109680` (48), `0x1096bc` (96); table entries 0..9 become 64,256,320,400,500,600,700,800,900,900/1000. 64 is an internal table entry, not an exposed option. 192 table was left unchanged. Quality mapping `0x16095c`, `0x160980`; separate min/max extraction `0x922d50`, `0x922d74`. Sample-rate-dependent maximum negotiation `0x92146c` onward; max flag 0x30 at low rates, 0x00 at 96 in this build. Native negotiation/encoder limit edits are in the test1–3 generators and exact delta; do not blindly port the forced flags or index clamps to other devices. In particular, audit peer-advertised ceiling and floor, capability intersection, and high-rate negotiation; the experimental controller itself selects its ceiling by sample rate rather than rechecking the negotiated peer ceiling on every adjustment. Keep other codecs unchanged.

## 2. Quality-only configuration changes

The v3 LSPosed hook is scoped to the Bluetooth package/process. It demonstrates two targeted changes:

1. In the `A2dpCodecConfig.setCodecConfigPreference` request path, `BluetoothCodecConfig.sameCodecSpecificParameters` must not treat two explicit tagged LHDC configurations with different low-byte quality indices as equivalent. The hook preserves equality for the app's untagged zero preliminary request and for identical indices.
2. In `A2dpStateMachine.processCodecConfigEvent`, the `sameAudioFeedingParameters` comparison is overridden for different explicit tagged LHDC indices, so the state machine notifies the audio path after the native restart. Prefer a source-level quality-change/reconfiguration decision rather than globally redefining PCM equality. Do not restart the audio path for every internal ABR step: the selected quality remains AUTO and only the runtime rate changes.

Exact Java is in `source/lsposed/Hook.java`. Native restart-related edits are present in the exact delta (including the historical site `0x801ad4`); use source-level restart/notification behavior consistent with the HAL lifecycle. Verify no silent playback or route-to-speaker regression for SBC, AAC, LDAC, LHDC. Device audio policy had previously been configured to advertise `AUDIO_FORMAT_LHDC` for BT A2DP output routes. The original XML and full diff are not included; confirm the appropriate device/vendor policy rather than indiscriminately altering unrelated routes. The module assumes the working policy already exists.

## 3. Adaptive bitrate controller

The actual controller is in `source/adaptive/test5.S`; build command and linker addresses are provided. It runs in the existing active transmission path, not in a daemon or a startup polling loop. It only acts when quality 13 is selected, an active initialized encoder handle is available, and sample rate is 44100, 48000 or 96000. It reads the existing TX queue feedback (global `0xe2f000 + 0xbd4`; queue update routine observed at `0x924374`) and invokes the native setter at `0x39433c` with target bitrate index while preserving AUTO. Hook location `0x924128`; cave begins `0xdaa010`; existing RX segment extent is adjusted. Two diagnostic-only branch hooks (`0x923fc0`, `0x9240ac`) suppress some repetitive logging in adaptive mode; fixed paths retain original diagnostic instructions. Source port should not require any code cave or ELF edits.

Frozen parameters and behavior:

| Condition | Decision |
|---|---|
| Native adaptive reset | 400 kbps; clear controller state on next applicable callback |
| Check cadence | approximately 100 ms of active transmission |
| Queue 0–4 for 50 eligible checks | increase one step if target's retry timer is clear |
| Queue 5–15 | hold; clear low/congestion streak |
| Queue 16–19 | reduce one step after two consecutive congested checks |
| Queue 20–23 | reduce one step |
| Queue 24+ outside grace | reduce two steps, floor at 400 |
| After a reduction | five checks of recovery grace; do not increase during grace |
| Queue 26+ during grace | emergency one-step reduction; do not mark intermediate rate as failed |
| Retry of a failed rate | 600, 1200, 3000 active ticks, then 3000 on subsequent failures |

Retry timers are per target rate (500, 600, 700, 800, 900, 1000). The timer and backoff tier are set on the rate being left due to normal congestion, not all upward transitions. The low-queue streak may saturate while waiting for a timer, so upward adjustment is possible as soon as the timer expires and stability permits. Timer durations are approximate active checks, not wall-clock deadlines. Runtime bitrate range is 400–900 (44.1/48), 400–1000 (96). The state is six unsigned 16-bit retry timers, packed 2-bit retry tiers, signed 8-bit streak and unsigned 8-bit grace counter (16 bytes total). Native reset marker observed at global offset `0xc7c`; controller state at `0xc80..0xc8f`. For a source port, use named per-session state, explicit lifetime ownership and synchronization. The `LHDC ABR` log reports the old/new index, queue, **pre-decision** grace, and newly assigned retry ticks (or zero); `grace=0` on a downshift does not mean no recovery grace was set. Native setter success messages are authoritative for whether the change was accepted; the assembly does not branch on setter result before logging its decision.

## 4. Open upstream review items

- Concurrency: runtime adjustment logs use a different thread from initialization/reset. Review handle lifetime, codec/session locks and ordering of reset/teardown, reconfiguration and encode callbacks. No race-free guarantee follows from the short device tests. Prefer executing setter on the owning encoder thread or using proper synchronization.
- Verify setter errors, negotiated peer caps, queue validity, and whether the encoder/packetizer updates its actual frame sizes and framing without restart. Verify sequence/timestamp continuity and bitrate independently with snoop capture. Honor negotiated min/max in a native implementation rather than force an unsupported bitrate.
- Investigate fixed 900/1000 stutter separately (TX queue capacity 28; previous tests observed max occupancy and zero controller credits). Queue and credit observations suggest transport congestion, but root cause is not established. Compare 44.1 vs 48 kHz scheduling; 44.1 uses 240-sample frames and larger payloads at equal bitrate. Do not conflate encoder support with sustainable wireless throughput.
- Settings UI (optional upstream follow-up): implement a native LHDC quality preference in the Developer options Bluetooth codec section using the actual codec constant, selected sample rate and peer capabilities. This prototype uses Bluetooth Codec Changer; a Settings UI hook is not part of test5.
- Do not merge device offsets, APEX bind mounts, hardcoded code caves or LSPosed requirements into ROM source. Those are experimental techniques used to validate behavior without rebuilding the OS.
