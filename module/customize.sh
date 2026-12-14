ui_print '- Installing LHDCv5 test14 guarded patcher'
ui_print '- Patches the current APEX only after compatibility checks'
ui_print '- Use current LineageOS 24 and LHDC Control scoped in LSPosed'
ui_print '- Reboot; disable this module and reboot to roll back'
set_perm "$MODPATH/apply.sh" 0 0 0755
set_perm "$MODPATH/patch-library.sh" 0 0 0755
set_perm "$MODPATH/service.sh" 0 0 0755
set_perm "$MODPATH/post-fs-data.sh" 0 0 0755
set_perm_recursive "$MODPATH/profiles" 0 0 0755 0644
set_perm "$MODPATH/zygote.sh" 0 0 0644
set_perm "$MODPATH/patch-dispatch.sh" 0 0 0755
set_perm "$MODPATH/native-patcher" 0 0 0755
