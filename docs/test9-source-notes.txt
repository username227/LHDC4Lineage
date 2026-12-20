Historical test9 source notes (not current installation/build instructions).
For current installation, see README.md. For building, see docs/phase5-packaging.md.

Source for test9

The Magisk module is contained in module/. The profiles are fixed structural
compatibility signatures, not full source hashes. No complete Bluetooth
library is shipped. To reproduce the profile calculation, extract the original
FULL-Control-v43 archive into a work directory and copy build_profiles.py
there. Reconstruct original.so by reversing the supplied stock-to-test5 delta
against the test5 module payload (see reconstruct-original.py). Run:
  python3 build_profiles.py WORKDIR libbluetooth_jni-20261211.so
Requires Python 3, clang, ld.lld, llvm-objcopy and nm. The generator emits
guards, reference hashes and a human-readable edits file. The binary chunks
in the source kit are generated from those edits by make-chunks.py.
The script is an exact rebase generator for these two known layouts, not a
general signature locator.

Test7 uses portable BusyBox block reads instead of optional dd byte flags.

Test8: Android shell-safe lhdc_sha256 helper, native sha256sum preferred, digest validation. Profiles unchanged.

Test9: boot-completion gate and zygote PID/namespace stability checks.
