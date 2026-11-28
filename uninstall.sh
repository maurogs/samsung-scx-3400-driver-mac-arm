#!/bin/bash
# Restores the original Samsung printer files (undoes install.sh or the .pkg's printer component).
# Run with: sudo /bin/bash uninstall.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
BK=/Library/Printers/Samsung/UPD/backup-scx3400-fix; F=/Library/Printers/Samsung/UPD/Filters
[ -f "$BK/rastertosec" ] || { echo "No backup found in $BK; nothing to restore."; exit 1; }
chmod u+w "$F"
cp -p "$BK/rastertosec" "$F/rastertosec"
rm -f "$F/scxstatusfilter"
chmod 555 "$F"
for p in "$BK"/Samsung_SCX_3400*.ppd; do [ -f "$p" ] && cp -p "$p" /etc/cups/ppd/; done
[ -f "$BK/source.ppd.gz" ] && cp -p "$BK/source.ppd.gz" "/Library/Printers/PPDs/Contents/Resources/Samsung SCX-3400 Series.gz"
launchctl kickstart -k system/org.cups.cupsd
pkgutil --forget io.github.maurogs.scx3400.printer >/dev/null 2>&1 || true
echo "Restored."
rm -rf /Library/Printers/Samsung/UPD/SCX3400Fix
