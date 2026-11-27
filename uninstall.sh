#!/bin/bash
# Restores the original Samsung files. Run with: sudo bash uninstall.sh
set -euo pipefail
BK=/Library/Printers/Samsung/UPD/backup-scx3400-fix; F=/Library/Printers/Samsung/UPD/Filters
chmod u+w "$F"
cp -p "$BK/rastertosec" "$F/rastertosec"
rm -f "$F/scxstatusfilter"
chmod 555 "$F"
for p in "$BK"/Samsung_SCX_3400*.ppd; do [ -f "$p" ] && cp -p "$p" /etc/cups/ppd/; done
[ -f "$BK/source.ppd.gz" ] && cp -p "$BK/source.ppd.gz" "/Library/Printers/PPDs/Contents/Resources/Samsung SCX-3400 Series.gz"
launchctl kickstart -k system/org.cups.cupsd
echo "Restored."
