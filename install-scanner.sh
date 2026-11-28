#!/bin/bash
# Makes the SCX-3400 scanner show up natively in macOS (Printers & Scanners,
# Image Capture, Preview) by serving it over AirScan/eSCL with SANE + AirSane.
#
# Run as your normal user (NOT with sudo):   bash install-scanner.sh
# It asks for your admin password only for the final install step.
set -euo pipefail

AIRSANE_TAG=v0.4.16
LABEL=org.simulpiscator.airsaned

if [ "$(id -u)" = 0 ]; then
  echo "Run this without sudo (Homebrew refuses to run as root). You'll be asked for your password."
  exit 1
fi
command -v brew >/dev/null || { echo "Homebrew is required: https://brew.sh"; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "Install the Xcode Command Line Tools first: xcode-select --install"; exit 1; }

# Runs a command as root: sudo when we have a terminal, otherwise the macOS password dialog.
asroot() {
  if [ -t 0 ]; then
    sudo bash -c "$1"
  else
    local esc=${1//\\/\\\\}; esc=${esc//\"/\\\"}
    osascript -e "do shell script \"$esc\" with administrator privileges"
  fi
}

echo "==> Installing SANE and build dependencies"
brew install sane-backends cmake libpng jpeg-turbo

echo "==> Looking for the scanner"
if scanimage -L 2>/dev/null | grep -qi "SCX-3400"; then
  scanimage -L | grep -i "SCX-3400"
else
  echo "WARNING: SANE does not see an SCX-3400 right now (is it on and connected by USB?). Continuing anyway."
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "==> Building AirSane $AIRSANE_TAG"
git clone -q --depth 1 --branch "$AIRSANE_TAG" https://github.com/SimulPiscator/AirSane.git "$WORK/src"
cmake -S "$WORK/src" -B "$WORK/build" -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_PREFIX_PATH="$(brew --prefix);$(brew --prefix jpeg-turbo)" >/dev/null
make -C "$WORK/build" -j"$(sysctl -n hw.ncpu)" >/dev/null

echo "==> Installing the AirSane service (admin password needed)"
asroot "launchctl bootout system/$LABEL 2>/dev/null || true
make -C '$WORK/build' install >/dev/null
launchctl bootstrap system /Library/LaunchDaemons/$LABEL.plist
launchctl enable system/$LABEL"

ok=0
for _ in $(seq 1 20); do
  if curl -fsS http://localhost:8090/eSCL/ScannerCapabilities 2>/dev/null | grep -q MakeAndModel; then ok=1; break; fi
  sleep 1
done
if [ $ok = 1 ]; then
  echo "Done. The scanner should now appear in Image Capture, Preview (File > Import from Scanner)"
  echo "and System Settings > Printers & Scanners as a 'Bonjour Scanner'."
  echo "If macOS asks whether 'airsaned' may accept incoming network connections, click Allow."
else
  echo "AirSane is installed but isn't publishing the scanner yet. Make sure the printer is on, then"
  echo "restart the service: sudo launchctl kickstart -k system/$LABEL"
  echo "Status page: http://localhost:8090/"
fi
