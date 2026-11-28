#!/bin/bash
# Removes the AirSane service installed by install-scanner.sh. Run with: sudo bash uninstall-scanner.sh
# (Homebrew's sane-backends is left installed; remove it with `brew uninstall sane-backends` if you like.)
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo"; exit 1; }
LABEL=org.simulpiscator.airsaned
launchctl bootout system/$LABEL 2>/dev/null || true
rm -f /Library/LaunchDaemons/$LABEL.plist /usr/local/sbin/airsaned
rm -rf /usr/local/etc/airsane
echo "AirSane removed."
