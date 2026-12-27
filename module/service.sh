#!/system/bin/sh
MODDIR=${0%/*}
# Magisk late-start scripts run in the global mount namespace.
# Verify and supplement zygote's namespace once it exists.
{
  echo "Late boot: $(date)"
  # Late-start is nonblocking. Wait for APEX and a stable init-managed
  # zygote, not the unrelated Android boot-complete notification.
  echo "Checking readiness immediately (sys.boot_completed=$(/system/bin/getprop sys.boot_completed))"
  uptime_seconds(){
    read -r up rest < /proc/uptime || return 1
    case "${up%%.*}" in ''|*[!0-9]*) return 1;; esac
    printf '%s\n' "${up%%.*}"
  }
  start=$(uptime_seconds) || { echo 'Cannot read boot uptime'; exit 1; }
  deadline=$((start+780))
  n=0
  rc=10
  # Preserve the old 780-second total polling allowance, but begin at once.
  # The deadline stops new attempts; never interrupt a mount transaction.
  while [ "$n" -lt 390 ]; do
    [ ! -e "$MODDIR/disable" ] && [ ! -e "$MODDIR/remove" ] || exit 0
    now=$(uptime_seconds) || { echo 'Cannot read boot uptime'; exit 1; }
    [ "$now" -lt "$deadline" ] || break
    "$MODDIR/apply.sh" late
    rc=$?
    case "$rc" in 0) break;; 10) echo 'Mount prerequisites not ready; retrying'; sleep 2;; *) echo "Failed: exit $rc. Disable module and reboot if needed."; exit "$rc";; esac
    n=$((n+1))
  done
  [ "$rc" = 0 ] || { echo 'APEX or zygote readiness timed out'; exit 1; }
  echo "Late mount verified at uptime $(cat /proc/uptime) (sys.boot_completed=$(/system/bin/getprop sys.boot_completed))"
  # If Bluetooth was launched early, a one-time manual off/on may be required.
  # Do not kill processes or change the user's Bluetooth preference automatically.
  file=/dev/lhdc-quality-persistent/patched.so
  [ -f "$file" ] || exit 1
  expected=$(stat -Lc '%i' "$file")
  p=$(pidof com.android.bluetooth || true)
  case "$p" in '') echo 'Bluetooth not running; patched mount verified, loaded inode not yet available';;
    *[!0-9]*) echo "Multiple or invalid Bluetooth PIDs ($p); loaded inode not verified";;
    *) actual=$(awk '/libbluetooth_jni\.so/ {print $5; exit}' "/proc/$p/maps" 2>/dev/null)
       if [ "$actual" = "$expected" ]; then echo "Bluetooth already loaded patched inode $expected";
       else echo "Bluetooth inode ${actual:-not loaded}; expected $expected. Toggle Bluetooth off/on once if verification after boot differs."; fi;;
  esac
} >> "$MODDIR/boot.log" 2>&1
