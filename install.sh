#!/bin/bash
# Arregla la Samsung SCX-3400 en Mac Apple Silicon. Ejecutar con: sudo bash install.sh
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Ejecuta con sudo"; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
F=/Library/Printers/Samsung/UPD/Filters
SRCPPD="/Library/Printers/PPDs/Contents/Resources/Samsung SCX-3400 Series.gz"
BK=/Library/Printers/Samsung/UPD/backup-scx3400-fix
mkdir -p "$BK"

# 1) Filtro parcheado (guardando el original)
[ -f "$BK/rastertosec" ] || cp -p "$F/rastertosec" "$BK/rastertosec"
python3 "$HERE/patch_rastertosec.py" "$BK/rastertosec" /tmp/rastertosec.patched
xattr -c /tmp/rastertosec.patched
chflags nouchg "$F" 2>/dev/null || true
chmod u+w "$F"
install -o root -g wheel -m 755 /tmp/rastertosec.patched "$F/rastertosec"
chmod 555 "$F"
rm -f /tmp/rastertosec.patched

# 2) PPDs: la ruta de la libreria de color (SCMS) esta mal en el driver
fixppd() { sed -i '' 's#/UPD/Filters/SCMS/#/UPD/SCMS/#g' "$1"; }
for p in /etc/cups/ppd/Samsung_SCX_3400*.ppd; do
  [ -f "$p" ] || continue
  [ -f "$BK/$(basename "$p")" ] || cp -p "$p" "$BK/"
  fixppd "$p"
done
if [ -f "$SRCPPD" ]; then
  [ -f "$BK/source.ppd.gz" ] || cp -p "$SRCPPD" "$BK/source.ppd.gz"
  gunzip -c "$BK/source.ppd.gz" > /tmp/scx.ppd && fixppd /tmp/scx.ppd && gzip -c /tmp/scx.ppd > "$SRCPPD" && rm /tmp/scx.ppd
fi

# 3) Reactivar la cola (los trabajos pendientes se reintentan) y reiniciar CUPS
for q in $(lpstat -p 2>/dev/null | awk '/Samsung_SCX_3400/{print $2}'); do
  cupsenable "$q" || true
done
launchctl kickstart -k system/org.cups.cupsd
echo "Listo. Backups en $BK"
