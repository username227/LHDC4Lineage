#!/bin/sh
set -eu
bb=${BUSYBOX:-busybox}
root=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
zygote_proc_root=$(mktemp -d)
trap 'rm -rf "$zygote_proc_root"' EXIT
. "$root/module/zygote.sh"
pidof() { printf '%s\n' "$candidates"; }
make_process() {
  mkdir -p "$zygote_proc_root/$1/ns"
  # /proc/PID/stat: state (3), PPID (4), starttime (22).
  printf '%s (%s) %s %s' "$1" "$5" "$6" "$2" > "$zygote_proc_root/$1/stat"
  i=5; while [ "$i" -lt 22 ]; do printf ' 0' >> "$zygote_proc_root/$1/stat"; i=$((i+1)); done
  printf ' %s 0\n' "$3" >> "$zygote_proc_root/$1/stat"
  ln -snf "mnt:[$4]" "$zygote_proc_root/$1/ns/mnt"
}
expect_fail() { if "$@"; then echo "Unexpected success: $*" >&2; exit 1; fi; }
make_process 1790 1 100 4026534502 zygote64 S
make_process 6696 1790 200 4026534502 zygote64 R
candidates='1790 6696'
zyg_identity=$(find_zygote64)
[ "$zyg_identity" = '1790 100 mnt:[4026534502]' ]
zyg=1790
check_zygote
candidates='6696 1790 1790'
[ "$(find_zygote64)" = "$zyg_identity" ]; check_zygote
candidates='6696'; expect_fail find_zygote64
candidates='1790 6696'; make_process 6696 1 200 4026534503 zygote64 S
expect_fail find_zygote64
make_process 6696 1790 200 4026534502 zygote64 R
make_process 1790 1 101 4026534502 zygote64 S; expect_fail check_zygote
make_process 1790 1 100 4026534503 zygote64 S; expect_fail check_zygote
make_process 1790 1 100 4026534502 other S; expect_fail check_zygote
make_process 1790 1 100 4026534502 zygote64 Z; expect_fail check_zygote
make_process 1790 2 100 4026534502 zygote64 S; expect_fail check_zygote
make_process 1790 1 100 4026534502 zygote64 S
rm "$zygote_proc_root/1790/ns/mnt"; expect_fail check_zygote
rm -rf "$zygote_proc_root/1790"; expect_fail check_zygote
printf 'Zygote identity tests passed\n'
