#!/system/bin/sh
# Intentionally no early mounting. The late service checks the live APEX.
printf "Early boot: deferred to guarded late-start patcher\n" > "${0%/*}/boot.log"
