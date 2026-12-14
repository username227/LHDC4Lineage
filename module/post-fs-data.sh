#!/system/bin/sh
MODDIR=${0%/*}
{
  echo "Early boot: uptime $(cat /proc/uptime)"
  "$MODDIR/apply.sh" early
  rc=$?
  case "$rc" in
    0) echo 'Early mount committed; late service will verify inheritance';;
    10) echo 'Early attempt deferred; late service will retry';;
    *) echo "Early attempt failed ($rc); late service will check staging";;
  esac
} > "$MODDIR/boot.log" 2>&1
exit 0
