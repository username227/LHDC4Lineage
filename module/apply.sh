#!/system/bin/sh
# Inspect, patch and mount the current APEX, never a stale copy.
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
mode=${1:-late}
case "$mode" in early|late) ;; *) fail 'Invalid mode';; esac
# Serialize early and late attempts, including an early script that outlives
# Magisk's shared blocking budget. A stale lock is not broken until reboot.
lock=/dev/lhdc-quality-lock
"$bb" mkdir -m 0700 "$lock" 2>/dev/null || exit 10
trap '"$bb" rmdir "$lock"' 0
trap 'exit 1' HUP INT TERM
zygote_proc_root=/proc
. "$moddir/zygote.sh"
early_ready(){
  [ "$(/system/bin/getprop apexd.status)" = ready ] || return 1
  case "$(/system/bin/getprop init.svc.zygote)" in ''|stopped) ;; *) return 1;; esac
  case "$(/system/bin/getprop init.svc.zygote_secondary)" in ''|stopped) ;; *) return 1;; esac
  for name in zygote64 zygote com.android.bluetooth; do
    [ -z "$(pidof "$name" || true)" ] || return 1
  done
  ns=$("$bb" readlink /proc/self/ns/mnt) || return 1
  [ "$ns" = "$("$bb" readlink /proc/1/ns/mnt)" ] || return 1
  # Conservative absolute uptime cap, not a claim about Magisk's remaining
  # shared budget. No waiting for APEX/zygote in the blocking hook.
  read -r up rest < /proc/uptime || return 1
  case "${up%%.*}" in ''|*[!0-9]*) return 1;; esac
  [ "${up%%.*}" -lt "$1" ]
}
if [ "$mode" = early ]; then
  [ ! -e "$moddir/late-only" ] || { echo 'Early mount disabled by late-only marker'; exit 10; }
  early_ready 12 || { echo 'Early prerequisites not met; deferring'; exit 10; }
  scopes=global
else
  zyg_identity=$(find_zygote64) || { echo 'Init-managed zygote64 not ready'; exit 10; }
  read -r zyg zyg_start zyg_ns <<EOF_ZYGOTE
$zyg_identity
EOF_ZYGOTE
  echo "Zygote candidate: PID=$zyg start=$zyg_start namespace=$zyg_ns"
  sleep 5
  check_zygote || exit 10
  scopes='global zygote64'
fi
check_window(){
  if [ "$mode" = early ]; then early_ready 20 || { echo 'Early mount window closed' >&2; return 1; }; else check_zygote; fi
}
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
# Early success is a handoff, not permission to patch the patched library.
# Validate the staged file and both alias views against the recorded digests.
reuse=0
if [ "$mode" = late ] && [ -f "$dir/early.ready" ]; then
  read -r original patched alias extra < "$dir/early.ready" || fail 'Invalid early handoff'
  case "$alias" in /apex/com.android.bt@*/lib64/libbluetooth_jni.so) ;; *) fail 'Invalid early alias';; esac
  [ -z "$extra" ] || fail 'Invalid early handoff fields'
  for digest in "$original" "$patched"; do
    case "$digest" in ''|*[!0123456789abcdef]*) fail 'Invalid early digest';; esac
    [ "${#digest}" = 64 ] || fail 'Invalid early digest length'
  done
  [ "$original" != "$patched" ] || fail 'Invalid early payload'
  [ "$(lhdc_sha256 "$file")" = "$patched" ] || fail 'Early payload changed'
  reuse=1
  echo 'Verifying early mount inheritance'
else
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
fi
# Both namespace views must be known before any new mount.
for scope in $scopes; do
  for dst in "$base" "$alias"; do
    check_window || exit 10
    run "$bb" test -f "$dst" || exit 10
    h=$(lhdc_sha256 "$dst") || fail 'Cannot hash source'
    if [ "$reuse" = 1 ] && [ "$h" = "$patched" ]; then continue; fi
    [ "$h" = "$original" ] || fail "Different source at $scope $dst"
  done
done
scope=global
if [ "$reuse" = 0 ]; then
  [ ! -e "$dir" ] || fail 'Staging already exists; reboot before retrying'
  "$bb" mkdir -m 0700 "$dir" || fail 'Cannot create staging directory'
fi
mounts=''
committed=0
cleanup(){
  [ "$committed" = 1 ] && { "$bb" rmdir "$lock"; return 0; }
  [ "$mode" != early ] || "$bb" rm -f "$dir/early.ready" "$dir/early.ready.tmp"
  rollback_ok=1
  for item in $mounts; do
    scope=${item%%:*}; dst=${item#*:}
    # Never enter an unrelated process if the original zygote has exited.
    if [ "$scope" != global ] && ! check_zygote; then
      echo "WARNING: old zygote namespace cannot be safely entered for rollback; reboot required" >&2
      rollback_ok=0
      continue
    fi
    if [ "$(identity "$dst" 2>/dev/null || true)" != "$(identity "$file" 2>/dev/null || true)" ] || [ -z "$(identity "$file" 2>/dev/null || true)" ]; then
      echo "WARNING: mount ownership uncertain at $scope $dst; reboot required" >&2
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
  if [ "$mode" = early ] && [ -n "$mounts" ] && ! early_ready 999999; then
    # A new zygote could have inherited a mount before rollback.
    rollback_ok=0
  fi
  if [ "$rollback_ok" = 1 ] && [ "$reuse" = 0 ]; then
    "$bb" rm -rf "$dir"
  elif [ "$rollback_ok" != 1 ]; then
    echo 'Preserving staging file until reboot because rollback was incomplete or inheritance is uncertain' >&2
  fi
  "$bb" rmdir "$lock" 2>/dev/null || true
}
trap cleanup 0
trap 'exit 1' HUP INT TERM
if [ "$reuse" = 0 ]; then
  if [ "$mode" = early ]; then
    # Timeout only the pure file transformation, never a mount transaction.
    "$bb" timeout -k 1 10 /system/bin/sh "$moddir/patch-dispatch.sh" "$base" "$file" "$bb" || { echo 'Early patch not completed; deferring'; exit 10; }
  else
    /system/bin/sh "$moddir/patch-dispatch.sh" "$base" "$file" "$bb" || fail 'Library compatibility verification failed; no new mounts applied'
  fi
  patched=$(lhdc_sha256 "$file") || fail 'Cannot hash generated payload'
  [ "$patched" != "$original" ] || fail 'Patcher produced unchanged library'
  ctx=$(ls -Z "$base" | "$bb" awk '{print $1}')
  case "$ctx" in u:object_r:*:s0) ;; *) fail 'Missing library SELinux label';; esac
  chmod 0644 "$file"; chcon "$ctx" "$file" || fail 'Cannot set SELinux label'
fi
# Patching takes time. Recheck the original zygote before touching mounts.
check_window || exit 10
# Ensure every namespace can access the staging file and source before mounting.
for scope in $scopes; do
  check_window || exit 10
  [ "$(lhdc_sha256 "$file")" = "$patched" ] || fail "Staged file inaccessible in $scope"
  for dst in "$base" "$alias"; do
    h=$(lhdc_sha256 "$dst") || fail "Cannot hash $scope $dst"
    if [ "$reuse" = 1 ] && [ "$h" = "$patched" ]; then continue; fi
    [ "$h" = "$original" ] || fail "Source changed at $scope $dst"
  done
done
check_window || exit 10
[ ! -e "$moddir/disable" ] && [ ! -e "$moddir/remove" ] || exit 1
for scope in $scopes; do
  for dst in "$base" "$alias"; do
    if ! check_window; then
      [ -n "$mounts" ] && fail 'Mount window changed after mounting began; rolling back'
      exit 10
    fi
    h=$(lhdc_sha256 "$dst") || fail "Cannot hash $scope $dst"
    if [ "$h" = "$patched" ]; then
      [ "$(identity "$dst")" = "$(identity "$file")" ] || fail "Patched hash but unexpected inode at $scope $dst"
      continue
    fi
    [ "$h" = "$original" ] || fail "Unexpected change at $scope $dst"
    check_window || { [ -z "$mounts" ] && exit 10; fail 'Mount window changed after mounting began; rolling back'; }
    [ ! -e "$moddir/disable" ] && [ ! -e "$moddir/remove" ] || exit 1
    run "$bb" mount -o bind "$file" "$dst" || fail "Mount failed at $scope $dst"
    mounts="$scope:$dst $mounts"
    [ "$(lhdc_sha256 "$dst")" = "$patched" ] || fail "Mount verification failed at $scope $dst"
  done
done
check_window || fail 'Mount window changed during mount; rolling back'
for scope in $scopes; do
  for dst in "$base" "$alias"; do
    [ "$(lhdc_sha256 "$dst")" = "$patched" ] || fail "Final verification failed at $scope $dst"
    [ "$(identity "$dst")" = "$(identity "$file")" ] || fail "Final inode verification failed at $scope $dst"
  done
done
check_window || fail 'Mount window changed during final verification; rolling back'
scope=global
if [ "$mode" = early ]; then
  printf '%s %s %s\n' "$original" "$patched" "$alias" > "$dir/early.ready.tmp"
  "$bb" mv "$dir/early.ready.tmp" "$dir/early.ready" || fail 'Cannot publish early handoff'
  check_window || fail 'Early window changed before commit'
fi
committed=1
echo "READY ($mode): $patched; inode $(stat -Lc '%i' "$file")"
[ "$mode" != early ] || echo "Early mount completed at uptime $(cat /proc/uptime)"
