#!/system/bin/sh
# Late-start only: inspect, patch and mount the current APEX, never a stale copy.
# Exit 10 = readiness retry, 1 = fail closed, 0 = mounted.
set -eu
umask 077
bb=/data/adb/magisk/busybox
moddir=${0%/*}
base=/apex/com.android.bt/lib64/libbluetooth_jni.so
dir=/dev/lhdc-quality-persistent
file=$dir/patched.so
[ ! -e "$moddir/disable" ] && [ ! -e "$moddir/remove" ] || exit 1
fail(){ echo "ERROR: $*" >&2; exit 1; }
[ -x "$bb" ] || fail 'Missing Magisk BusyBox'
[ -f "$base" ] || exit 10
zyg=$(pidof zygote64 || true)
case "$zyg" in ''|*[!0-9]*) echo 'zygote64 not ready'; exit 10;; esac
zyg_ns=$("$bb" readlink "/proc/$zyg/ns/mnt") || exit 10
[ -n "$zyg_ns" ] || exit 10
check_zygote(){
  current_zyg=$(pidof zygote64 || true)
  current_ns=''
  if [ "$current_zyg" = "$zyg" ]; then
    current_ns=$("$bb" readlink "/proc/$zyg/ns/mnt" 2>/dev/null || true)
  fi
  if [ "$current_zyg" != "$zyg" ] || [ "$current_ns" != "$zyg_ns" ]; then
    echo "Zygote changed: expected PID=$zyg namespace=$zyg_ns; current PID=${current_zyg:-none} namespace=${current_ns:-unknown}" >&2
    return 1
  fi
}
echo "Zygote candidate: PID=$zyg namespace=$zyg_ns"
sleep 5
check_zygote || exit 10
scope=global
run(){ if [ "$scope" = global ]; then "$@"; else "$bb" nsenter -t "$zyg" -m -- "$@"; fi; }
# Avoid the shell's built-in hash command; never accept an empty digest.
lhdc_sha256(){
  if [ -x /system/bin/sha256sum ]; then
    digest_line=$(run /system/bin/sha256sum "$1") || return 1
  else
    digest_line=$(run "$bb" sha256sum "$1") || return 1
  fi
  # read skips leading whitespace, unlike ${digest_line%% *}.
  read -r digest unused <<EOF
$digest_line
EOF
  case "$digest" in
    ''|*[!0123456789abcdef]*) echo "Invalid SHA-256 output for $1" >&2; return 1;;
  esac
  [ "${#digest}" = 64 ] || { echo "Invalid SHA-256 length for $1" >&2; return 1; }
  printf '%s\n' "$digest"
}
identity(){ run "$bb" stat -Lc '%d:%i' "$1"; }
# Resolve the active versioned alias by its backing device and inode.
original_id=$(identity "$base") || exit 10
alias=''
for candidate in /apex/com.android.bt@*/lib64/libbluetooth_jni.so; do
  [ -f "$candidate" ] || continue
  if [ "$(identity "$candidate")" = "$original_id" ]; then
    [ -z "$alias" ] || fail 'Ambiguous active Bluetooth APEX alias'
    alias=$candidate
  fi
done
[ -n "$alias" ] || { echo 'Versioned APEX not ready'; exit 10; }
original=$(lhdc_sha256 "$base") || fail 'Cannot hash active library'
# Both namespaces must see the same unmodified input before any mount.
for scope in global zygote64; do
  for dst in "$base" "$alias"; do
    check_zygote || exit 10
    run "$bb" test -f "$dst" || exit 10
    [ "$(lhdc_sha256 "$dst")" = "$original" ] || fail "Different source at $scope $dst"
  done
done
scope=global
[ ! -e "$dir" ] || fail 'Staging already exists; reboot before retrying'
"$bb" mkdir -m 0700 "$dir" || fail 'Cannot create staging directory'
mounts=''
committed=0
cleanup(){
  [ "$committed" = 1 ] && return 0
  rollback_ok=1
  for item in $mounts; do
    scope=${item%%:*}; dst=${item#*:}
    # Never enter an unrelated process if the original zygote has exited.
    if [ "$scope" != global ] && ! check_zygote; then
      echo "WARNING: old zygote namespace cannot be safely entered for rollback; reboot required" >&2
      rollback_ok=0
      continue
    fi
    if run "$bb" umount "$dst"; then
      echo "Rolled back $scope $dst"
    else
      echo "WARNING: rollback failed at $scope $dst; disable module and reboot" >&2
      rollback_ok=0
    fi
  done
  if [ "$rollback_ok" = 1 ]; then
    "$bb" rm -rf "$dir"
  else
    echo 'Preserving staging file until reboot because rollback was incomplete' >&2
  fi
}
trap cleanup 0
trap 'exit 1' HUP INT TERM
/system/bin/sh "$moddir/patch-library.sh" "$base" "$file" "$bb" || fail 'Library compatibility verification failed; no new mounts applied'
patched=$(lhdc_sha256 "$file") || fail 'Cannot hash generated payload'
[ "$patched" != "$original" ] || fail 'Patcher produced unchanged library'
ctx=$(ls -Z "$base" | "$bb" awk '{print $1}')
case "$ctx" in u:object_r:*:s0) ;; *) fail 'Missing library SELinux label';; esac
chmod 0644 "$file"; chcon "$ctx" "$file" || fail 'Cannot set SELinux label'
# Patching takes time. Recheck the original zygote before touching mounts.
check_zygote || exit 10
# Ensure every namespace can access the staging file and source before mounting.
for scope in global zygote64; do
  check_zygote || exit 10
  [ "$(lhdc_sha256 "$file")" = "$patched" ] || fail "Staged file inaccessible in $scope"
  for dst in "$base" "$alias"; do
    [ "$(lhdc_sha256 "$dst")" = "$original" ] || fail "Source changed at $scope $dst"
  done
done
check_zygote || exit 10
[ ! -e "$moddir/disable" ] && [ ! -e "$moddir/remove" ] || exit 1
for scope in global zygote64; do
  for dst in "$base" "$alias"; do
    if ! check_zygote; then
      [ -n "$mounts" ] && fail 'Zygote changed after mounting began; rolling back'
      exit 10
    fi
    h=$(lhdc_sha256 "$dst") || fail "Cannot hash $scope $dst"
    if [ "$h" = "$patched" ]; then continue; fi
    [ "$h" = "$original" ] || fail "Unexpected change at $scope $dst"
    run "$bb" mount -o bind "$file" "$dst" || fail "Mount failed at $scope $dst"
    mounts="$scope:$dst $mounts"
    [ "$(lhdc_sha256 "$dst")" = "$patched" ] || fail "Mount verification failed at $scope $dst"
  done
done
check_zygote || fail 'Zygote changed during mount; rolling back'
for scope in global zygote64; do
  for dst in "$base" "$alias"; do
    [ "$(lhdc_sha256 "$dst")" = "$patched" ] || fail "Final verification failed at $scope $dst"
  done
done
check_zygote || fail 'Zygote changed during final verification; rolling back'
scope=global
committed=1
echo "READY (late): $patched; inode $(stat -Lc '%i' "$file")"
