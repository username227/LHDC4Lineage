# Executed by Magisk installer. No live Bluetooth changes.
ui_print '- Installing exact-build LHDCv5 256-1000 + adaptive EXPERIMENTAL patch (44.1/48/96 kHz only)'
ui_print '- Keep LHDC Quality Test v3 enabled in LSPosed (Bluetooth only)'
ui_print '- Existing LHDC audio policy module is not modified'
ui_print '- Reboot to apply; disable this module and reboot to undo'
set_perm "$MODPATH/apply.sh" 0 0 0755
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755

set_perm "$MODPATH/payload" 0 0 0755
set_perm "$MODPATH/payload/libbluetooth_jni.so" 0 0 0600
ui_print '- Includes checksum-verified EXPERIMENTAL native binary; not device-tested'
ui_print '- 900/1000 fixed may stutter; adaptive option 1; do not use 192 kHz'
