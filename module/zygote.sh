# Identify an init-managed 64-bit zygote, not its transient forked children.
# Caller sets bb and zygote_proc_root (/proc on Android).
# Output: PID starttime mount-namespace. All failures are nonzero.
# The kernel comm may be "main" even when Android argv[0] is zygote64.
# Read the first NUL-delimited argument, not the kernel task name.
zygote_name_matches() {
  # Match exactly eight ASCII bytes plus the NUL terminator.
  argv0_hex=$("$bb" od -An -tx1 -N 9 "$zygote_proc_root/$1/cmdline" 2>/dev/null) || return 1
  set -- $argv0_hex
  [ "$*" = "7a 79 67 6f 74 65 36 34 00" ]
}
zygote_stat_start() {
  "$bb" awk -v pid="$1" '
    $1 == pid && sub(/^[0-9]+ \(/, "") && sub(/^.*\) /, "") &&
    $2 == 1 && $1 ~ /^[A-Za-z]$/ && $1 !~ /^[ZXx]$/ &&
    $20 ~ /^[0-9]+$/ { print $20; found=1 }
    END { if (!found) exit 1 }
  ' "$zygote_proc_root/$1/stat" 2>/dev/null
}
zygote_identity() (
  case "$1" in ''|*[!0-9]*) exit 1;; esac
  [ "$1" -gt 1 ] 2>/dev/null || exit 1
  zygote_name_matches "$1" || exit 1
  first=$(zygote_stat_start "$1") || exit 1
  ns=$("$bb" readlink "$zygote_proc_root/$1/ns/mnt" 2>/dev/null) || exit 1
  case "$ns" in 'mnt:['*']') ;; *) exit 1;; esac
  number=${ns#mnt:\[}; number=${number%\]}
  case "$number" in ''|*[!0-9]*) exit 1;; esac
  second=$(zygote_stat_start "$1") || exit 1
  [ "$first" = "$second" ] || exit 1
  zygote_name_matches "$1" || exit 1
  printf '%s %s %s\n' "$1" "$first" "$ns"
)
find_zygote64() (
  found=''
  # pidof provides candidates only; /proc establishes process identity.
  for candidate in $(pidof zygote64 || true); do
    snapshot=$(zygote_identity "$candidate") || continue
    [ "$snapshot" = "$found" ] && continue
    if [ -n "$found" ]; then
      echo 'Ambiguous init-managed zygote64 processes' >&2
      exit 1
    fi
    found=$snapshot
  done
  [ -n "$found" ] || exit 1
  printf '%s\n' "$found"
)
check_zygote() {
  current_identity=$(zygote_identity "$zyg" || true)
  if [ "$current_identity" != "$zyg_identity" ]; then
    echo "Zygote changed: expected $zyg_identity; current ${current_identity:-unavailable}" >&2
    return 1
  fi
  return 0
}
