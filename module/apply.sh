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
mode=${1:-late}
case "$mode" in early|late) ;; *) fail 'Invalid mode';; esac
# Serialize early and late attempts, including an early script that outlives
# Magisk's shared blocking budget. A stale lock is not broken until reboot.
lock=/dev/lhdc-quality-lock
"$bb" mkdir -m 0700 "$lock" 2>/dev/null || { echo "Another mount attempt holds the lock; deferring"; exit 10; }
trap '"$bb" rmdir "$lock"' 0
trap 'exit 1' HUP INT TERM
zygote_proc_root=/proc
. "$moddir/zygote.sh"
# The absolute uptime deadline is deliberately unchanged. It is not a
# measurement of Magisk's remaining shared post-fs-data budget.
early_deadline=20
uptime_seconds(){
  read -r up rest < /proc/uptime || return 1
  case "${up%%.*}" in ''|*[!0-9]*) return 1;; esac
  printf '%s\n' "${up%%.*}"
}
early_budget(){
  # Round down the *remaining* time: reserve a whole second for timeout's
  # kill grace and another for verification/mounting. Never time out mounts.
  now=$(uptime_seconds) || return 1
  budget=$((early_deadline - now - 3))
  [ "$budget" -gt 0 ] || return 1
  [ "$budget" -le 10 ] || budget=10
  printf '%s\n' "$budget"
}
apex_ready(){
  apex_status=$(/system/bin/getprop apexd.status)
  [ "$apex_status" = ready ] || { echo "APEX not ready: apexd.status=${apex_status:-unset}" >&2; return 1; }
  [ -f "$base" ] || { echo "Active Bluetooth APEX library missing: $base" >&2; return 1; }
}
early_ready(){
  now=$(uptime_seconds) || { echo 'Cannot read boot uptime' >&2; return 1; }
  [ "$now" -lt "$1" ] || { echo "Early uptime deadline reached ($now >= $1 seconds)" >&2; return 1; }
  for svc in zygote zygote_secondary; do
    state=$(/system/bin/getprop "init.svc.$svc")
    case "$state" in ''|stopped) ;; *) echo "Early window closed: $svc state=$state" >&2; return 1;; esac
  done
  for name in zygote64 zygote com.android.bluetooth; do
    pids=$(pidof "$name" || true)
    [ -z "$pids" ] || { echo "Early window closed: $name PID(s) $pids" >&2; return 1; }
  done
  ns=$("$bb" readlink /proc/self/ns/mnt) || { echo 'Cannot read current mount namespace' >&2; return 1; }
  init_ns=$("$bb" readlink /proc/1/ns/mnt) || { echo 'Cannot read init mount namespace' >&2; return 1; }
  [ "$ns" = "$init_ns" ] || { echo "Early mount namespace mismatch: self=$ns init=$init_ns" >&2; return 1; }
  # Retry only potentially transient APEX readiness, not zygote or namespace
  # conditions. Do not wait indefinitely in Magisk's blocking hook.
  apex_ready || return 11
}
if [ "$mode" = early ]; then
  [ ! -e "$moddir/late-only" ] || { echo 'Early mount disabled by late-only marker'; exit 10; }
  attempts=0
  while :; do
    [ ! -e "$moddir/disable" ] && [ ! -e "$moddir/remove" ] || exit 1
    early_budget >/dev/null || { echo 'Insufficient early patch time remaining; deferring'; exit 10; }
    rc=0
    early_ready "$early_deadline" || rc=$?
    [ "$rc" -ne 0 ] || break
    [ "$rc" = 11 ] && [ "$attempts" -lt 2 ] || { echo 'Early prerequisites not met; deferring'; exit 10; }
    attempts=$((attempts+1))
    echo "Transient APEX readiness; short retry $attempts/2"
    "$bb" sleep 0.2
  done
  scopes=global
else
  apex_ready || exit 10
  zyg_identity=$(find_zygote64) || { echo 'Init-managed zygote64 not ready'; exit 10; }
  read -r zyg zyg_start zyg_ns <<EOF_ZYGOTE
$zyg_identity
EOF_ZYGOTE
  echo "Zygote candidate: PID=$zyg start=$zyg_start namespace=$zyg_ns"
  sleep 5
  check_zygote && apex_ready || exit 10
  scopes='global zygote64'
fi
check_window(){
  if [ "$mode" = early ]; then early_ready "$early_deadline" || { echo 'Early mount window closed' >&2; return 1; }; else check_zygote && apex_ready; fi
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
  original_id=$(identity "$base") || { echo "Active APEX identity unavailable"; exit 10; }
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
    run "$bb" test -f "$dst" || { echo "Source not ready at $scope $dst"; exit 10; }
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
  if [ "$mode" = late ] && [ -n "$mounts" ]; then
    # Children may have inherited a transient mount while zygote was active.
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
    check_window || exit 10
    budget=$(early_budget) || { echo 'Insufficient time after source verification; deferring'; exit 10; }
    echo "Early patch timeout: ${budget}s (+1s kill grace); mount deadline: ${early_deadline}s uptime"
    "$bb" timeout -k 1 "$budget" /system/bin/sh "$moddir/patch-dispatch.sh" "$base" "$file" "$bb" || { echo 'Early patch not completed; deferring'; exit 10; }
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
