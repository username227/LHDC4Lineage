#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export TESTROOT="$work" REALBB=$(command -v "${BUSYBOX:-busybox}")
mkdir -p "$work/bin" "$work/module" "$work/apex/com.android.bt/lib64" "$work/apex/com.android.bt@123/lib64" "$work/proc" "$work/dev"
# Execute the production transaction with only platform paths substituted.
# Fake mount/nsenter model per-namespace file views; no real mounts or root.
sed -e "s|/data/adb/magisk/busybox|$work/bin/bb|g" -e "s|/apex/|$work/apex/|g" -e "s|/dev/lhdc-|$work/dev/lhdc-|g" -e "s|/proc/|$work/proc/|g" -e "s|=/proc$|=$work/proc|g" -e "s|/system/bin/getprop|$work/bin/getprop|g" -e 's|/system/bin/sha256sum|/nonexistent-sha256sum|g' -e 's|/system/bin/sh|/bin/sh|g' -e 's|sleep 5|:|g' "$root/module/apply.sh" > "$work/module/apply.sh"
cp "$root/module/zygote.sh" "$work/module/zygote.sh"
cat > "$work/bin/getprop" <<'EOF'
#!/bin/sh
case "$1" in apexd.status) cat "$TESTROOT/apexstatus";; init.svc.zygote) cat "$TESTROOT/zygstate";; esac
EOF
cat > "$work/bin/pidof" <<'EOF'
#!/bin/sh
[ "$1" = zygote64 ] && [ "$(cat "$TESTROOT/zygstate")" = running ] && echo 1790
EOF
cat > "$work/bin/ls" <<'EOF'
#!/bin/sh
printf 'u:object_r:system_file:s0 fake\n'
EOF
cat > "$work/bin/chcon" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$work/bin/bb" <<'EOF'
#!/bin/sh
set -eu
r=$TESTROOT
cmd=$1; shift
case "$cmd" in
 readlink)
  case "$1" in "$r/proc/self/ns/mnt") cat "$r/selfns";; "$r/proc/1/ns/mnt") echo 'mnt:[123]';; *) exec "$REALBB" readlink "$@";; esac;;
 nsenter) shift 4; export MOCK_NS=zygote; exec "$@";;
 sleep)
  echo "sleep $*" >> "$r/retries"
  if [ -e "$r/apex-becomes-ready" ]; then echo ready > "$r/apexstatus"; fi
  if [ -e "$r/base-becomes-ready" ]; then ln "$r/stock" "$r/apex/com.android.bt/lib64/libbluetooth_jni.so"; fi
  if [ -e "$r/expire-on-sleep" ]; then echo '19.01 31.25' > "$r/proc/uptime"; fi
  if [ -e "$r/zyg-on-sleep" ]; then echo running > "$r/zygstate"; fi;;
 timeout) echo "$3" > "$r/patch-budget"; shift 3; [ ! -e "$r/timeout" ] || exit 143; exec "$@";;
 mount)
  dest=$4; [ "$1" = -o ] && [ "$2" = bind ]
  echo "mount ${MOCK_NS:-global} $dest" >> "$r/events"
  [ ! -e "$r/failmount" ] || [ "$dest" != "$r/apex/com.android.bt@123/lib64/libbluetooth_jni.so" ] || exit 1
  if [ "${MOCK_NS:-global}" = zygote ]; then dest=$dest.zyg; fi
  rm -f "$dest"; ln "$3" "$dest"
  if [ -e "$r/race" ]; then echo running > "$r/zygstate"; fi
  if [ -e "$r/expire-on-mount" ]; then echo '20.01 31.25' > "$r/proc/uptime"; fi;;
 umount)
  echo "umount ${MOCK_NS:-global} $1" >> "$r/events"
  dest=$1; if [ "${MOCK_NS:-global}" = zygote ]; then dest=$dest.zyg; fi
  rm -f "$dest"; ln "$r/stock" "$dest";;
 sha256sum|stat|test)
  # Namespace-specific paths if zygote did not inherit the early mount.
  last=''; for x do last=$x; done
  if [ "${MOCK_NS:-global}" = zygote ] && [ -e "$last.zyg" ]; then
    case "$cmd" in sha256sum) set -- "$last.zyg";; stat) set -- "$1" "$2" "$last.zyg";; test) set -- "$1" "$last.zyg";; esac
  fi
  exec "$REALBB" "$cmd" "$@";;
 *) exec "$REALBB" "$cmd" "$@";;
esac
EOF
cat > "$work/module/patch-dispatch.sh" <<'EOF'
#!/bin/sh
set -eu
echo patch >> "$TESTROOT/events"
[ ! -e "$TESTROOT/failpatch" ] || exit 1
printf patched > "$2"
if [ -e "$TESTROOT/expire-on-patch" ]; then echo '20.01 31.25' > "$TESTROOT/proc/uptime"; fi
EOF
chmod +x "$work/bin/"* "$work/module/"*.sh
export PATH="$work/bin:$PATH"
base=$work/apex/com.android.bt/lib64/libbluetooth_jni.so
alias=$work/apex/com.android.bt@123/lib64/libbluetooth_jni.so
stage=$work/dev/lhdc-quality-persistent
reset(){
 rm -rf "$stage" "$work/dev/lhdc-quality-lock"; rm -f "$base" "$alias" "$base.zyg" "$alias.zyg" "$work/failmount" "$work/failpatch" "$work/timeout" "$work/race" "$work/apex-becomes-ready" "$work/base-becomes-ready" "$work/expire-on-sleep" "$work/zyg-on-sleep" "$work/expire-on-patch" "$work/expire-on-mount" "$work/patch-budget"
 : > "$work/retries"
 printf stock > "$work/stock"; ln "$work/stock" "$base"; ln "$work/stock" "$alias"
 echo ready > "$work/apexstatus"; echo stopped > "$work/zygstate"; echo 'mnt:[123]' > "$work/selfns"; echo '5.38 31.25' > "$work/proc/uptime"; : > "$work/events"
}
zygote(){
 echo running > "$work/zygstate"
 mkdir -p "$work/proc/1790/ns"; ln -snf 'mnt:[456]' "$work/proc/1790/ns/mnt"
 printf 'zygote64\000' > "$work/proc/1790/cmdline"
 printf '1790 (main) S 1' > "$work/proc/1790/stat"
 i=5; while [ "$i" -lt 22 ]; do printf ' 0' >> "$work/proc/1790/stat"; i=$((i+1)); done
 printf ' 705 0\n' >> "$work/proc/1790/stat"
}
apply(){ rc=0; sh "$work/module/apply.sh" "$1" > "$work/log" 2>&1 || rc=$?; [ "$rc" = "$2" ] || { echo "Unexpected exit $rc expected $2" >&2; cat "$work/log" >&2; exit 1; }; }
reset; apply early 0; [ -f "$stage/early.ready" ]; [ "$(cat "$base")" = patched ]; [ "$(cat "$alias")" = patched ]; zygote; apply late 0; [ "$(grep -c '^patch$' "$work/events")" = 1 ]; [ "$(grep -c '^mount ' "$work/events")" = 2 ]
reset; echo activated > "$work/apexstatus"; apply early 10; [ ! -s "$work/events" ]; [ "$(wc -l < "$work/retries")" -eq 2 ]; zygote; apply late 10; echo ready > "$work/apexstatus"; apply late 0; [ "$(cat "$base")" = patched ]
reset; echo 'mnt:[999]' > "$work/selfns"; apply early 10; [ ! -s "$work/events" ]
reset; echo '12.00 31.25' > "$work/proc/uptime"; apply early 0; [ "$(cat "$work/patch-budget")" = 5 ]
reset; echo '16.59 109.36' > "$work/proc/uptime"; apply early 0; [ "$(cat "$work/patch-budget")" = 1 ]; [ -f "$stage/early.ready" ]
reset; echo '17.00 31.25' > "$work/proc/uptime"; apply early 10; [ ! -s "$work/events" ]; grep -q 'Insufficient early patch time' "$work/log"; zygote; apply late 0
reset; echo activated > "$work/apexstatus"; touch "$work/apex-becomes-ready"; apply early 0; [ "$(wc -l < "$work/retries")" -eq 1 ]
reset; rm "$base"; touch "$work/base-becomes-ready"; apply early 0; [ "$(wc -l < "$work/retries")" -eq 1 ]
reset; echo activated > "$work/apexstatus"; touch "$work/expire-on-sleep"; apply early 10; [ ! -s "$work/events" ]; [ "$(wc -l < "$work/retries")" -eq 1 ]
reset; echo activated > "$work/apexstatus"; touch "$work/zyg-on-sleep"; apply early 10; [ ! -s "$work/events" ]; [ "$(wc -l < "$work/retries")" -eq 1 ]
reset; touch "$work/expire-on-patch"; apply early 10; [ ! -d "$stage" ]; [ "$(grep -c '^mount ' "$work/events" || true)" -eq 0 ]; zygote; apply late 0
reset; touch "$work/expire-on-mount"; apply early 1; [ "$(cat "$base")" = stock ]; [ "$(cat "$alias")" = stock ]; [ ! -d "$stage" ]
reset; touch "$work/failpatch"; apply early 10; [ ! -d "$stage" ]; zygote; apply late 1; [ ! -d "$stage" ]
reset; zygote; touch "$work/failmount"; apply late 1; [ -d "$stage" ]; [ "$(cat "$base")" = stock ]; apply late 1
reset; zygote; apply early 10; [ ! -s "$work/events" ]
reset; touch "$work/timeout"; apply early 10; [ ! -e "$stage" ]; zygote; apply late 0
reset; touch "$work/failmount"; apply early 1; [ ! -e "$stage" ]; [ "$(cat "$base")" = stock ]; [ "$(cat "$alias")" = stock ]; rm "$work/failmount"; zygote; apply late 0
reset; touch "$work/race"; apply early 1; [ -d "$stage" ]; [ ! -e "$stage/early.ready" ]; zygote; apply late 1
reset; touch "$work/module/late-only"; apply early 10; [ ! -s "$work/events" ]; rm "$work/module/late-only"
reset; mkdir "$work/dev/lhdc-quality-lock"; apply early 10; [ ! -s "$work/events" ]
reset; apply early 0; zygote; ln "$work/stock" "$base.zyg"; ln "$work/stock" "$alias.zyg"; apply late 0; [ "$(cat "$base.zyg")" = patched ]; [ "$(grep -c '^patch$' "$work/events")" = 1 ]
reset; apply early 0; zygote; printf unknown > "$base.zyg"; apply late 1; [ "$(cat "$base.zyg")" = unknown ]
reset; apply early 0; zygote; printf corrupt > "$stage/patched.so"; apply late 1
printf 'Early/late transaction tests passed\n'
