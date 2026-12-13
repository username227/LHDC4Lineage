#!/system/bin/sh
# Pure file transformation. No mount, no ADB, no process changes.
# Usage: patch-library.sh INPUT OUTPUT [BUSYBOX] (OUTPUT must not exist).
set -eu
umask 077
bb=${3:-/data/adb/magisk/busybox}
moddir=${0%/*}
input=$1
output=$2
fail(){ echo "ERROR: $*" >&2; exit 1; }
[ -x "$bb" ] && [ -f "$input" ] || fail 'Missing BusyBox or input library'
[ ! -e "$output" ] && [ ! -L "$output" ] || fail 'Output already exists'
work=$("$bb" mktemp -d "${output%/*}/.lhdc-patch.XXXXXX") || fail 'Cannot create workspace'
trap '"$bb" rm -rf "$work"' 0
trap 'exit 1' HUP INT TERM
# Avoid the shell's built-in hash command; never accept an empty digest.
lhdc_sha256(){
  if [ -x /system/bin/sha256sum ]; then
    digest_line=$(/system/bin/sha256sum "$1") || return 1
  else
    digest_line=$("$bb" sha256sum "$1") || return 1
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
extract(){
  # Magisk BusyBox builds need not implement dd's skip_bytes/count_bytes.
  # Read whole 4 KiB blocks, then isolate the exact byte range.
  block=$(( $2 / 4096 ))
  start=$(( $2 % 4096 ))
  end=$((start + $3))
  blocks=$(((end + 4095) / 4096))
  "$bb" dd if="$1" of="$work/blocks" bs=4096 skip="$block" count="$blocks" 2>"$work/dd.log" || {
    cat "$work/dd.log" >&2; return 1;
  }
  [ "$("$bb" stat -c %s "$work/blocks")" -ge "$end" ] || {
    echo "Short block read at $2 (need $end bytes)" >&2; return 1;
  }
  "$bb" head -c "$end" "$work/blocks" > "$work/prefix" || return 1
  "$bb" tail -c "$3" "$work/prefix" > "$work/range" || return 1
  [ "$("$bb" stat -c %s "$work/range")" = "$3" ]
}
# Copy before inspecting, to avoid a check/use mismatch.
"$bb" cp "$input" "$work/original" || fail 'Cannot copy source'
original=$work/original
source_hash=$(lhdc_sha256 "$original") || fail 'Cannot hash source'
echo "Input SHA256=$source_hash size=$("$bb" stat -c %s "$original")" >&2
selected=''
for candidate in "$moddir"/profiles/*; do
  [ -d "$candidate" ] || continue
  ok=1
  while read -r off len expected label; do
    if ! extract "$original" "$off" "$len"; then
      fail "Cannot extract guard $label at $off ($len bytes)"
    fi
    actual=$(lhdc_sha256 "$work/range") || fail "Cannot hash guard $label at $off"
    if [ "$actual" != "$expected" ]; then
      echo "Profile ${candidate##*/}: incompatible $label at $off (expected $expected, got $actual)" >&2
      ok=0; break
    fi
  done < "$candidate/guards"
  if [ "$ok" = 1 ]; then
    [ -z "$selected" ] || fail 'Ambiguous compatibility profiles'
    selected=$candidate
  fi
done
[ -n "$selected" ] || fail 'No compatible layout; original remains untouched'
read -r reference_src reference_dst < "$selected/reference"
"$bb" cp "$original" "$work/patched" || fail 'Cannot stage'
last=0
while read -r off len chunk; do
  [ "$off" -ge "$last" ] && [ "$len" -gt 0 ] || fail 'Invalid patch ranges'
  old="$selected/$chunk.before"; new="$selected/$chunk.after"
  [ "$("$bb" stat -c %s "$old")" = "$len" ] && [ "$("$bb" stat -c %s "$new")" = "$len" ] || fail 'Bad patch chunk length'
  extract "$original" "$off" "$len" && "$bb" cmp -s "$work/range" "$old" || fail "Original bytes mismatch at $off"
  "$bb" dd if="$new" of="$work/patched" bs=1 seek="$off" conv=notrunc 2>"$work/dd.log" || { cat "$work/dd.log" >&2; fail "Write failed at $off"; }
  extract "$work/patched" "$off" "$len" && "$bb" cmp -s "$work/range" "$new" || fail "Patch verification failed at $off"
  last=$((off+len))
done < "$selected/edits.list"
[ "$("$bb" stat -c %s "$original")" = "$("$bb" stat -c %s "$work/patched")" ] || fail 'File size changed'
# Reverse all edits on a scratch copy. Matching the source digest proves that
# no byte outside the intended edits changed during patching.
"$bb" cp "$work/patched" "$work/reversed" || fail 'Cannot create verification copy'
while read -r off len chunk; do
  "$bb" dd if="$selected/$chunk.before" of="$work/reversed" bs=1 seek="$off" conv=notrunc 2>"$work/dd.log" || { cat "$work/dd.log" >&2; fail 'Reverse verification write failed'; }
done < "$selected/edits.list"
[ "$(lhdc_sha256 "$work/reversed")" = "$source_hash" ] || fail 'Unexpected binary modification'
patched_hash=$(lhdc_sha256 "$work/patched") || fail 'Cannot hash output'
if [ "$source_hash" = "$reference_src" ]; then
  [ "$patched_hash" = "$reference_dst" ] || fail 'Known reference output mismatch'
fi
[ "$(lhdc_sha256 "$input")" = "$source_hash" ] || fail 'Input changed during patching'
[ ! -e "$output" ] && [ ! -L "$output" ] || fail 'Output unexpectedly exists'
"$bb" mv "$work/patched" "$output" || fail 'Cannot publish patched copy'
echo "PROFILE=${selected##*/} SOURCE=$source_hash PATCHED=$patched_hash" >&2
