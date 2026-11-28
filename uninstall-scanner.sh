#!/bin/bash
# Removes the AirSane scanner service (installed by install-scanner.sh or the .pkg).
# Run with: sudo /bin/bash uninstall-scanner.sh
# (Homebrew's sane-backends, if you installed it, is left alone: `brew uninstall sane-backends`.)
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
LABEL=org.simulpiscator.airsaned
launchctl bootout system/$LABEL 2>/dev/null || true
rm -f /Library/LaunchDaemons/$LABEL.plist /usr/local/sbin/airsaned
rm -rf /usr/local/etc/airsane
pkgutil --forget io.github.maurogs.scx3400.scanner >/dev/null 2>&1 || true
echo "AirSane removed. You can also remove the 'Bonjour Scanner' entry in Printers & Scanners."
rm -rf /usr/local/share/scx3400-airsane
