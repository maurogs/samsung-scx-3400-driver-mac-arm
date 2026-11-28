#!/bin/bash
# Fixes the Samsung SCX-3400 on Apple Silicon Macs. Run with: sudo bash install.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
F=/Library/Printers/Samsung/UPD/Filters
SRCPPD="/Library/Printers/PPDs/Contents/Resources/Samsung SCX-3400 Series.gz"
BK=/Library/Printers/Samsung/UPD/backup-scx3400-fix
mkdir -p "$BK"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

# 1) Patched Samsung filter (original kept in the backup dir)
[ -f "$BK/rastertosec" ] || cp -p "$F/rastertosec" "$BK/rastertosec"
xcrun clang -O2 -o "$TMP/scxpatch" "$HERE/scxpatch.c"
"$TMP/scxpatch" "$BK/rastertosec" "$TMP/rastertosec"
codesign -f -s - "$TMP/rastertosec"

# 2) Status wrapper filter (reports "out of paper" etc. to macOS)
xcrun clang -O2 -o "$TMP/scxstatusfilter" "$HERE/scxstatusfilter.c" -framework IOKit -framework CoreFoundation
codesign -f -s - "$TMP/scxstatusfilter"

xattr -c "$TMP/rastertosec" "$TMP/scxstatusfilter"
chmod u+w "$F"
install -o root -g wheel -m 755 "$TMP/rastertosec" "$F/rastertosec"
install -o root -g wheel -m 755 "$TMP/scxstatusfilter" "$F/scxstatusfilter"
chmod 555 "$F"

# 3) PPDs: fix the SCMS library path and route raster jobs through the wrapper
fixppd() {
  sed -i '' -e 's#/UPD/Filters/SCMS/#/UPD/SCMS/#g' \
            -e '/^\*cupsFilter:.*vnd.cups-raster/s#/Filters/rastertosec"#/Filters/scxstatusfilter"#' "$1"
}
for p in /etc/cups/ppd/Samsung_SCX_3400*.ppd; do
  [ -f "$p" ] || continue
  [ -f "$BK/$(basename "$p")" ] || cp -p "$p" "$BK/"
  fixppd "$p"
done
if [ -f "$SRCPPD" ]; then
  [ -f "$BK/source.ppd.gz" ] || cp -p "$SRCPPD" "$BK/source.ppd.gz"
  gunzip -c "$BK/source.ppd.gz" > "$TMP/scx.ppd" && fixppd "$TMP/scx.ppd" && gzip -c "$TMP/scx.ppd" > "$SRCPPD"
fi

# 4) Re-enable the queue (pending jobs are retried) and restart CUPS
for q in $(lpstat -p 2>/dev/null | awk '/Samsung_SCX_3400/{print $2}'); do
  cupsenable "$q" || true
done
launchctl kickstart -k system/org.cups.cupsd
echo "Done. Backups in $BK"
