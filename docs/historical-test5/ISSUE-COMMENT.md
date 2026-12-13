# Draft issue comment — HOLD until verification is complete

I have a working experimental prototype for LHDCv5 quality selection and adaptive bitrate on my Moto g84 5G (bangkk), running LineageOS 24 / Android 17 with EDIFIER NeoBuds Planar earbuds.

The prototype expands fixed quality selection to 256, 320, 400, 500, 600, 700, 800 and 900 kbps at 44.1/48 kHz, plus 1000 kbps at 96 kHz. It also corrects quality-only configuration changes and implements adaptive bitrate using the existing A2DP TX queue feedback and the native runtime bitrate setter, preserving AUTO quality index 13 without restarting the encoder on each adjustment.

The adaptive controller ramps up in 100 kbps steps, reduces when the queue becomes congested, allows a short recovery period and backs off retries independently for each failed bitrate. All six combinations of 44.1/48/96 kHz and 16/24-bit have been tested in adaptive mode. On my connection it settles at 700 kbps at 44.1 kHz and 800 kbps at 48/96 kHz. The attached encoder logs show that it reduces before the queue reaches its 28-packet limit. Fixed 900/1000 can still stutter on this hardware; I have intentionally retained those options because the transport limitation warrants separate investigation.

**Independent HCI verification:** [replace this placeholder with actual test5 packet analysis before posting; distinguish host-to-controller capture from receiver-side delivery].

I'm attaching the exact-build patch generator/delta, ARM64 adaptive code, Java LSPosed hook source and test logs, together with implementation notes. The experimental Magisk module is only a device-specific proof of concept, not a proposed production solution. The intent is to port the relevant changes into the native Bluetooth source, preserving peer capability negotiation and properly reviewing thread safety. No root or LSPosed should be required in a final ROM implementation. I would appreciate a review of the source-level quality-only restart handling, adaptive feedback integration, and high-bitrate transport congestion. A native Developer options LHDC quality selector would also remove the need for a third-party codec UI.

Outstanding limitations and reproduction instructions are included in the bundle. [Insert exact ROM build/fingerprint if appropriate and identify any uncompleted regression tests.]
