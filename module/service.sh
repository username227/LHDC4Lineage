#!/system/bin/sh
MODDIR=${0%/*}
# Magisk late-start scripts run in the global mount namespace.
# Verify and supplement zygote's namespace once it exists.
{
  echo "Late boot: $(date)"
  # Avoid racing zygote or Bluetooth startup during Android boot.
  n=0
  until [ "$(/system/bin/getprop sys.boot_completed)" = 1 ]; do
    [ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ] || exit 0
    [ "$n" -lt 300 ] || { echo 'Android boot completion timed out; no mounts applied'; exit 1; }
    [ "$n" -ne 0 ] || echo 'Waiting for sys.boot_completed=1'
    sleep 2
    n=$((n+1))
  done
  echo "Android boot complete: $(date)"
  n=0
  while [ "$n" -lt 90 ]; do
    [ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ] || exit 0
    "$MODDIR/apply.sh" late
    rc=$?
    case "$rc" in 0) break;; 10) echo 'Readiness changed before mounting; retrying'; sleep 2;; *) echo "Failed: exit $rc. Disable module and reboot if needed."; exit "$rc";; esac
    n=$((n+1))
  done
  [ "$rc" = 0 ] || { echo 'APEX or zygote readiness timed out'; exit 1; }
  # If Bluetooth was launched early, a one-time manual off/on may be required.
  # Do not kill processes or change the user's Bluetooth preference automatically.
  file=/dev/lhdc-quality-persistent/patched.so
  [ -f "$file" ] || exit 1
  expected=$(stat -Lc '%i' "$file")
  p=$(pidof com.android.bluetooth || true)
  case "$p" in ''|*[!0-9]*) echo 'Bluetooth not running; new process will load patched library';;
    *) actual=$(awk '/libbluetooth_jni\.so/ {print $5; exit}' "/proc/$p/maps" 2>/dev/null)
       if [ "$actual" = "$expected" ]; then echo "Bluetooth already loaded patched inode $expected";
       else echo "Bluetooth inode ${actual:-not loaded}; expected $expected. Toggle Bluetooth off/on once if verification after boot differs."; fi;;
  esac
} >> "$MODDIR/boot.log" 2>&1
