#!/system/bin/sh
# Select the guarded native generator; never bypass a rejection implicitly.
set -eu
moddir=${0%/*}
bb=${3:-/data/adb/magisk/busybox}
if [ -e "$moddir/legacy-patcher" ]; then
  echo 'Explicit legacy-patcher recovery mode' >&2
  exec /system/bin/sh "$moddir/patch-library.sh" "$1" "$2" "$bb"
fi
[ -x "$moddir/native-patcher" ] || { echo 'ERROR: missing native-patcher executable; reinstall module or select legacy-patcher' >&2; exit 1; }
# Test12's apply.sh verifies the source and mounted copies independently.
exec "$moddir/native-patcher" "$1" "$2" "$bb"
