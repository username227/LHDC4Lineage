#!/system/bin/sh
# Verify the exact source build, then stage and bind the experimental binary.
# Exit 10 means not ready yet, 1 means fail closed, 0 means applied.
set -eu
bb=/data/adb/magisk/busybox
base=/apex/com.android.bt/lib64/libbluetooth_jni.so
alias=/apex/com.android.bt@370399999/lib64/libbluetooth_jni.so
orig=09a611a604769e60b4ae7f4b22c567b0d50098912d6594f15d311329599eae0c
prior=38b63421971f9ea8f920f65df7b7b203b1fdd156877130f80c96c51612e5d670
previous=84a99ed31c0c88d947dc8396f82c4d7582cf198ac891bcbd862d382158c7dcc3
test1=b4de8a9ca333ab66146343c582df4e2ed0fa2a4baa519bbe84e5705845a83ad8
test2=9a392a4362660d34c88e3e9cd015c2ca78bbf0920a03021d03627f45a03ad07c
test3=5898e829df342be567a9039581f83342c3cc2ade1310a338425b9b9c2410c1a0
final=cfdec62853fa825fb429a11c70f29fa104373a06f73c83ba379b6a00e27fc676
dir=/dev/lhdc-quality-persistent
file=$dir/patched.so
phase=${1:-late}
moddir=${0%/*}
payload=$moddir/payload/libbluetooth_jni.so
fail(){ echo "ERROR: $*" >&2; exit 1; }
[ ! -e "$moddir/disable" ] && [ ! -e "$moddir/remove" ] || exit 0
[ -x "$bb" ] || fail 'Magisk busybox missing'
[ -f "$base" ] && [ -f "$alias" ] || { echo 'APEX not ready'; exit 10; }
zyg=''
if [ "$phase" = late ]; then
  zyg=$(pidof zygote64 || true)
  case "$zyg" in ''|*[!0-9]*) echo 'zygote64 not ready'; exit 10;; esac
  # Check path availability in the actual Bluetooth app's parent namespace.
  "$bb" nsenter -t "$zyg" -m -- "$bb" test -f "$base" || exit 10
  "$bb" nsenter -t "$zyg" -m -- "$bb" test -f "$alias" || exit 10
fi
run(){ if [ "$scope" = global ]; then "$@"; else "$bb" nsenter -t "$zyg" -m -- "$@"; fi; }
scopes=global
[ -z "$zyg" ] || scopes='global zygote64'
# Preflight every target before changing any mount in this invocation.
for scope in $scopes; do
  for dst in "$base" "$alias"; do
    h=$(run "$bb" sha256sum "$dst") || fail "Cannot hash $scope $dst"
    echo "Preflight: $scope $dst ${h%% *}"
    case "${h%% *}" in "$orig"|"$prior"|"$previous"|"$test1"|"$test2"|"$test3"|"$final") ;; *) fail "Unsupported build at $scope $dst (${h%% *}); no new mounts applied";; esac
  done
done
# Never modify the original APEX library. Verify the packaged experimental payload.
printf '%s  %s\n' "$final" "$payload" | "$bb" sha256sum -c - || fail 'Packaged payload checksum mismatch'
if [ ! -f "$file" ]; then
  mkdir -p "$dir"
  chmod 0700 "$dir"
  tmp=$("$bb" mktemp "$dir/new.XXXXXX") || fail 'Cannot create staging file'
  trap 'rm -f "$tmp"' 0
  "$bb" dd if="$payload" of="$tmp" bs=1048576 || fail 'Cannot copy payload'
  printf '%s  %s\n' "$final" "$tmp" | "$bb" sha256sum -c - || fail 'Copied payload checksum mismatch'
  ctx=$(ls -Z "$base" | "$bb" awk '{print $1}')
  case "$ctx" in u:object_r:*:s0) ;; *) fail 'Missing library SELinux label';; esac
  chmod 0644 "$tmp"
  chcon "$ctx" "$tmp"
  "$bb" mv "$tmp" "$file"
  trap - 0
fi
printf '%s  %s\n' "$final" "$file" | "$bb" sha256sum -c - || fail 'Staging checksum mismatch'
for scope in $scopes; do
  for dst in "$base" "$alias"; do
    h=$(run "$bb" sha256sum "$dst") || fail "Cannot hash $scope $dst"
    case "${h%% *}" in
      "$orig"|"$prior"|"$previous"|"$test1"|"$test2"|"$test3") run "$bb" mount -o bind "$file" "$dst" || fail "Mount failed: $scope $dst";;
      "$final") ;;
      *) fail "Unexpected change at $scope $dst";;
    esac
    printf '%s  %s\n' "$final" "$dst" | run "$bb" sha256sum -c - || fail "Mount verification failed: $scope $dst"
    echo "OK: $scope $dst"
  done
done
echo "READY ($phase): $final; inode $(stat -Lc '%i' "$file")"
