LHDC4Lineage 0.5.2 — guarded LHDCv5 patcher

Replaces lhdc_quality_800. Install the LHDC Control APK separately and scope
it to com.android.bluetooth in LSPosed. Requires current ARM64 LineageOS 24
with native software A2DP routing. Disable or remove other LHDC modification
modules. Install the Magisk ZIP and LHDC Control APK, enable the recommended
Bluetooth scope in LSPosed, and reboot after installation or updates. Toggle Bluetooth off/on if
boot.log indicates the loaded inode is still the original. If needed disable
lhdc_quality_800 and reboot; no APEX files are modified on disk.

No complete prepatched library is packaged. On boot a copy of the
active Bluetooth APEX library is discovered using ELF symbols and signatures.
Its dependencies and geometry must match one of two reviewed layouts. The code, data, ELF load layout, linkage, and cave
ranges required by the frozen test5 patch must match. Unrelated differences
outside guarded ranges do not require an approved full-library hash. A new
layout, changed guarded region, occupied cave, or failed verification rejects
before mounting. This is conservative, not a universal automatic relocator.

The patcher uses the same ten quality options and the same adaptive assembly
as test5, re-linked for the December build. It verifies original bytes,
replacement bytes, output length and a full reverse-delta checksum. For the
two known stock inputs it also checks the known output digest. Dynamic APEX
alias discovery is by backing device and inode. Mount rollback is attempted
if any mount fails. No automatic Bluetooth process kill or preference change.

Static/offline tests: November reconstructed original produces the exact
previous test5 payload; December produces a relocated payload. Modified
build-ID is accepted, changes to guarded instruction/table/cave/ELF rejected.
Early mount inheritance, native software A2DP, fixed and adaptive operation
verified on G84, including all ten bitrate modes, all six advertised PCM
formats, reconnects, reboot persistence, and disable/reenable recovery.
Other devices remain untested.
No guarantee of future compatibility or absence of crashes. 192 kHz support
is deferred. Fixed 900/1000 may stutter depending on the Bluetooth link.
Disable both this module and LHDC Control in LSPosed, then reboot if needed.

Historical development notes (test7–test14):

Test7: portable BusyBox block extraction; logs input digest and distinguishes
read errors from actual guard mismatches. Patch profiles unchanged.

Test8: renamed digest helper to avoid Android shell builtin collisions;
uses Android native sha256sum where available, validates every digest format,
and fails on empty output. No changes to patch profiles.

Test9: wait for Android boot completion; require a stable zygote PID and mount
namespace before patching and again before mounting. Retry readiness changes
before any mount; fail closed and attempt rollback if a race occurs after
mounting begins. Log old/current PID and namespace. If rollback is incomplete,
retain staging until reboot. No patch profile or digest guard changes.

Test10: distinguish the init-managed zygote64 from transient forked children.
Validate parent PID, process start time and mount namespace; reject ambiguity
and identity changes. Boot timing and all native patch bytes are unchanged.

Test11: check argv[0] in /proc/PID/cmdline instead of kernel comm; parse
stat independently for PPID, state and start time. Regression fixture uses
the observed Android stat layout with comm=main. No patch or timing changes.

Test12: try guarded early mount only with ready APEX, init namespace, no
zygote/Bluetooth, and conservative uptime bounds (start <12s, commit <20s).
Pure patch timeout 10s. Late service verifies inherited mounts and can fill
missing known-stock views with the same verified payload; otherwise uses
test11 fallback. No automatic Bluetooth restart. Uncertain rollback requires
reboot. Early boot timing and mount inheritance require on-device testing.
To opt out of early mounting while retaining late fallback, create a file
named late-only in the installed module directory, then reboot.

Test13: use a native ARM64 Android Go executable for symbol-guided discovery
and dynamic instruction generation. It retains the two reviewed dependency
and geometry guards. It does not approve new layouts solely on symbol matches.
The boot transaction and deadlines remain unchanged. The helper uses Magisk
BusyBox xz with bounded decompression and no additional installed runtime.
The original test12 shell patcher is retained unchanged; to select it for
recovery, create /data/adb/modules/lhdc_quality_800/legacy-patcher and reboot.
Remove that marker and reboot to reselect the dynamic generator. A dynamic
rejection never silently selects the legacy patcher. If installation or
boot fails, disable the module and reboot as before.

Test14: remove the process-wide virtual memory cap that caused BusyBox to
abort on Android. Validate every indexed XZ block header and LZMA2 dictionary
(up to 64 MiB); reject other filter chains. Keep the four-second timeout and
64 MiB output bound, and invoke BusyBox directly. No native patch, profile,
boot deadline or mount changes.

Segment test3 (boot timing): retain the 20-second early mount deadline,
replace the fixed 12-second start limit with a remaining-time budget for
patching (up to 10s plus 1s kill grace, with a verification reserve), and
retry transient APEX readiness at most twice, 200ms apart. Do not wait for
zygote in post-fs-data. The nonblocking late service checks APEX readiness
and stable zygote identity immediately rather than waiting for boot completion.
All original digest, namespace, mount ownership and rollback checks remain.
After a late rollback with any mounts, retain staging until reboot because
a child might have inherited a mount. Bluetooth settings and processes are
never changed automatically. Actual boot races still require device testing.
