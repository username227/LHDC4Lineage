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
  printf '%s\000\000' "${7:-zygote64}" > "$zygote_proc_root/$1/cmdline"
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
make_process 1790 1 100 4026534502 main S other; expect_fail check_zygote
make_process 1790 1 100 4026534502 zygote64 Z; expect_fail check_zygote
make_process 1790 2 100 4026534502 zygote64 S; expect_fail check_zygote
make_process 1790 1 100 4026534502 zygote64 S
rm "$zygote_proc_root/1790/ns/mnt"; expect_fail check_zygote
rm -rf "$zygote_proc_root/1790"; expect_fail check_zygote
# Real Android observation: kernel comm is main, argv0 is zygote64.
make_process 1786 1 709 4026534516 main S
cat > "$zygote_proc_root/1786/stat" <<'STAT'
1786 (main) S 1 1786 0 0 -1 4194560 46798 302517 1317 7466 114 167 3509 1179 20 0 1 0 709 0 0
STAT
candidates='6696 1786'
[ "$(find_zygote64)" = '1786 709 mnt:[4026534516]' ]
zyg=1786; zyg_identity=$(find_zygote64); check_zygote
make_process 1786 1 709 4026534516 'name ) with spaces' S; check_zygote
printf 'zygote64-helper\000zygote64\000' > "$zygote_proc_root/1786/cmdline"; expect_fail check_zygote
printf 'zygote64\nother\000' > "$zygote_proc_root/1786/cmdline"; expect_fail check_zygote
printf 'zygote64' > "$zygote_proc_root/1786/cmdline"; expect_fail check_zygote
: > "$zygote_proc_root/1786/cmdline"; expect_fail check_zygote
rm "$zygote_proc_root/1786/cmdline"; expect_fail check_zygote
printf 'Zygote identity tests passed\n' 
