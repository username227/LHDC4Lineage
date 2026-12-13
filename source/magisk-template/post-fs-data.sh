#!/system/bin/sh
MODDIR=${0%/*}
# Non-waiting early attempt. APEX may not be activated at this stage.
# Avoid doing any work before both APEX paths exist.
{
  echo "Early boot: $(date)"
  if [ -f /apex/com.android.bt/lib64/libbluetooth_jni.so ] && [ -f /apex/com.android.bt@370399999/lib64/libbluetooth_jni.so ]; then
    "$MODDIR/apply.sh" early
    echo "Early exit: $?"
  else
    echo 'APEX not ready; deferring to late-start service'
  fi
} > "$MODDIR/boot.log" 2>&1
