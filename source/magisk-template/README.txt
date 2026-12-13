LHDCv5 Quality + Adaptive v0.3.0-test5 (EXPERIMENTAL, exact Moto G84 build)
Requires the existing LHDC audio policy configuration and LSPosed Quality Test v3.
Option 1: adaptive 400–900 kbps at 44.1/48 kHz, 400–1000 at 96 kHz.
Options 2–10: identical to test3; 256, 320, 400, 500, 600, 700, 800, 900, 900/1000.
88.2 and 192 kHz are not supported by this patch. 16/24-bit selection unchanged.
Adaptive controller is test4e with rate-specific ceiling and a sixth per-rate timer.
Queue checks ~100 ms active transmission; <=4 for 50 checks increases one step;
16–19 twice or >=20 once reduces; >=24 outside grace reduces two steps.
Recovery grace 5 checks, emergency reduction at >=26. Per-rate retry 600/1200/3000
active ticks; native reset clears state. LHDC ABR logs decisions; native success
logs confirm setter result. Grace field is the pre-decision value.
No new boot hooks, loops, daemons or automatic Bluetooth restarts. Persistent ZIP
retains test3's bounded early/late mount mechanism, including existing readiness
retry (maximum 90 checks, 2 seconds apart). Exact checksum guards remain in place.
Manual ZIP: do NOT flash; use only over active test3 after reboot. Reboot discards it.
Magisk ZIP: same module ID as test3, install over it and reboot. If necessary,
toggle Bluetooth off/on and verify mapped inode against boot.log. If unstable,
disable lhdc_quality_800 and reboot; reinstall the saved test3 ZIP to roll back.
Unverified: 44.1/96 adaptive on device, native thread safety, actual transmitted
bitrate after dynamic adjustments, extended reconnect/codec switching regressions.
900/1000 fixed modes can stutter on this hardware. No promise against boot loops.
