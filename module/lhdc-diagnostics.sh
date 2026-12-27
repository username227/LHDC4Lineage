#!/system/bin/sh
# Read-only diagnostic collector for existing and future LHDC4Lineage installs.
# Run as root with sh. All report content goes to stdout (errors to stderr).
# Intentionally continue after missing files/commands so partial reports help.

mod=/data/adb/modules/lhdc_quality_800
lib=/apex/com.android.bt/lib64/libbluetooth_jni.so
patched=/dev/lhdc-quality-persistent/patched.so
lspd_logs=/data/adb/lspd/log

section() {
    printf '\n=== %s ===\n' "$1"
}

show_lines() {
    if [ -n "$1" ]; then
        printf '%s\n' "$1"
    else
        echo 'No matching entries (or collection failed; see errors).'
    fi
}

echo 'LHDC4Lineage diagnostic report (format 1)'
date
if [ "$(id -u)" != 0 ]; then
    echo 'WARNING: Not running as root. Rerun with su if possible.'
fi

section 'Device and ROM'
for prop in ro.product.model ro.product.device ro.product.cpu.abi \
    ro.lineage.version ro.build.version.release ro.build.fingerprint \
    ro.build.version.security_patch; do
    printf '%s: %s\n' "$prop" "$(getprop "$prop")"
done

section 'Installed versions'
echo 'Magisk:'
magisk -v
magisk -V
echo 'LHDC4Lineage:'
grep -E '^version(Code)?=' "$mod/module.prop"
echo 'LHDC Control:'
show_lines "$(dumpsys package org.lhdc.qualitytest | grep -E 'versionName=|versionCode=')"
echo 'LSPosed:'
found=0
for dir in /data/adb/modules/zygisk_lsposed /data/adb/modules/riru_lsposed; do
    if [ -f "$dir/module.prop" ]; then
        grep -E '^version(Code)?=' "$dir/module.prop"
        found=1
    fi
done
[ "$found" = 1 ] || echo 'Version unavailable; please report it manually.'

section 'Module status and boot log'
if [ -d "$mod" ]; then
    found=0
    for flag in disable remove late-only legacy-patcher; do
        if [ -e "$mod/$flag" ]; then
            echo "Present: $flag"
            found=1
        fi
    done
    [ "$found" = 1 ] || echo 'No disable, remove, late-only or legacy-patcher markers.'
fi
cat "$mod/boot.log"

section 'Bluetooth library'
# Namespace-visible hashes can differ from the library already mapped by
# Bluetooth. Report both the staged/visible files and actual mapped inodes.
echo 'Global library and staged patched library (SHA-256):'
sha256sum "$lib" "$patched"
echo 'Global library and staged patched library (inode/path):'
stat -Lc '%i %n' "$lib" "$patched"
pids=$(pidof com.android.bluetooth)
if [ -z "$pids" ]; then
    echo 'Bluetooth process not running (or PID lookup failed).'
else
    for p in $pids; do
        case "$p" in *[!0-9]*) continue;; esac
        echo "Bluetooth PID: $p"
        echo 'Bluetooth namespace-visible library (SHA-256):'
        sha256sum "/proc/$p/root$lib"
        echo 'Bluetooth mapped library (device/inode/path):'
        show_lines "$(awk '/libbluetooth_jni\.so/ {print $4, $5, $6, $7}' "/proc/$p/maps" | sort -u)"
    done
fi

section 'LHDC Control and native encoder logs'
# Match the app's native telemetry and connection markers, plus hook messages.
# Limit collection to relevant tags and lines instead of exposing all logcat.
show_lines "$(logcat -b all -d -v threadtime \
    'bluetooth:V' 'bluetooth-a2dp:V' \
    'LHDCControl:V' 'LHDCQualityTest:V' '*:S' |
    grep -E 'lhdcv5_encoder|LHDCControl[[:space:]]*:|LHDCQualityTest[[:space:]]*:|btif_a2dp_source_cleanup_codec_delayed:|bta_av_co.cc:.*SetActivePeer:' |
    tail -n 150)"

section 'LSPosed module logs'
# A different LSPosed version/fork may store its logs somewhere else.
if [ -d "$lspd_logs" ]; then
    show_lines "$(grep -hE 'LHDCControl:|LHDCQualityTest:' "$lspd_logs"/modules_*.log | tail -n 100)"
else
    echo 'LSPosed log directory unavailable; use LSPosed Manager if possible.'
fi

section 'End of report'
