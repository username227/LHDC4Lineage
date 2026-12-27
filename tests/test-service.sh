#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export TESTROOT="$work"
mkdir "$work/bin" "$work/module" "$work/dev" "$work/proc"
sed -e "s|/system/bin/getprop|$work/bin/getprop|g" -e "s|/dev/lhdc-|$work/dev/lhdc-|g" -e "s|/proc/|$work/proc/|g" "$root/module/service.sh" > "$work/module/service.sh"
cat > "$work/bin/getprop" <<'STUB'
#!/bin/sh
echo 0
STUB
cat > "$work/bin/pidof" <<'STUB'
#!/bin/sh
cat "$TESTROOT/pids"
STUB
cat > "$work/bin/sleep" <<'STUB'
#!/bin/sh
echo sleep >> "$TESTROOT/events"
[ ! -f "$TESTROOT/expire-after-retry" ] || echo '805.00 100.00' > "$TESTROOT/proc/uptime"
[ ! -f "$TESTROOT/disable-after-retry" ] || touch "$TESTROOT/module/disable"
STUB
cat > "$work/module/apply.sh" <<'STUB'
#!/bin/sh
set -eu
[ "$1" = late ]
echo apply >> "$TESTROOT/events"
case "$(cat "$TESTROOT/result")" in
 retry) [ "$(grep -c '^apply$' "$TESTROOT/events")" -ge 2 ] || exit 10;;
 always-retry) exit 10;;
 fail) exit 1;;
esac
mkdir -p "$TESTROOT/dev/lhdc-quality-persistent"
printf patched > "$TESTROOT/dev/lhdc-quality-persistent/patched.so"
STUB
chmod +x "$work/bin/"* "$work/module/apply.sh"
export PATH="$work/bin:$PATH"
echo '24.50 100.00' > "$work/proc/uptime"
reset(){
  rm -f "$work/module/disable" "$work/disable-after-retry" "$work/module/boot.log" "$work/expire-after-retry"
  rm -rf "$work/dev/lhdc-quality-persistent"
  echo '24.50 100.00' > "$work/proc/uptime"
  : > "$work/events"; : > "$work/pids"
  echo "$1" > "$work/result"
}
service(){ rc=0; sh "$work/module/service.sh" || rc=$?; [ "$rc" = "$1" ] || { cat "$work/module/boot.log"; exit 1; }; }
reset success; service 0; [ "$(cat "$work/events")" = apply ]; grep -q 'sys.boot_completed=0' "$work/module/boot.log"; grep -q 'Bluetooth not running' "$work/module/boot.log"
reset retry; service 0; [ "$(grep -c '^apply$' "$work/events")" -eq 2 ]; [ "$(grep -c '^sleep$' "$work/events")" -eq 1 ]
reset fail; service 1; [ "$(cat "$work/events")" = apply ]
reset always-retry; touch "$work/disable-after-retry"; service 0; [ "$(grep -c '^apply$' "$work/events")" -eq 1 ]
reset always-retry; touch "$work/expire-after-retry"; service 1; [ "$(grep -c '^apply$' "$work/events")" -eq 1 ]; grep -q 'readiness timed out' "$work/module/boot.log"
reset always-retry; service 1; [ "$(grep -c '^apply$' "$work/events")" -eq 390 ]; grep -q 'readiness timed out' "$work/module/boot.log"
reset success; echo '123 456' > "$work/pids"; service 0; grep -q 'Multiple or invalid Bluetooth PIDs' "$work/module/boot.log"
reset success; echo 123 > "$work/pids"; mkdir -p "$work/proc/123"; echo 'a b c d 47 /apex/com.android.bt/lib64/libbluetooth_jni.so' > "$work/proc/123/maps"; service 0; grep -q 'Toggle Bluetooth off/on once' "$work/module/boot.log"
printf 'Late service readiness tests passed\n'
