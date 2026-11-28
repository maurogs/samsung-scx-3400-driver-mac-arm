#!/bin/bash
# Builds SCX-3400-macOS-arm-<version>.pkg (unsigned).
# Needs (on the build machine only): Xcode Command Line Tools, Homebrew with cmake, libusb, jpeg-turbo, libpng.
# Usage: /bin/bash packaging/build-pkg.sh [version]
set -euo pipefail

VERSION="${1:-1.0.0}"
SANE_VER=1.4.0
SANE_URL="https://gitlab.com/-/project/429008/uploads/843c156420e211859e974f78f64c3ea3/sane-backends-$SANE_VER.tar.gz"
SANE_SHA256=f99205c903dfe2fb8990f0c531232c9a00ec9c2c66ac7cb0ce50b4af9f407a72
AIRSANE_TAG=v0.4.16
MINOS=13.0

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
OUT="$REPO/dist"
W="$(mktemp -d)"
cleanup() {
  local rc=$?
  if [ $rc -ne 0 ]; then
    echo "Build failed (exit $rc). Last log lines:" >&2
    for l in "$W"/*.log; do [ -f "$l" ] && { echo "--- $l" >&2; tail -15 "$l" >&2; }; done
  fi
  rm -rf "$W"
}
trap cleanup EXIT
BREW="$(brew --prefix)"
export MACOSX_DEPLOYMENT_TARGET=$MINOS
CFLAGS_COMMON="-O2 -arch arm64 -mmacosx-version-min=$MINOS"

for f in cmake libusb jpeg-turbo libpng; do
  brew list --formula "$f" >/dev/null 2>&1 || { echo "Missing build dependency: brew install $f"; exit 1; }
done

echo "==> SANE $SANE_VER (static, xerox_mfp backend only)"
curl -fsSL -o "$W/sane.tar.gz" "$SANE_URL"
echo "$SANE_SHA256  $W/sane.tar.gz" | shasum -a 256 -c -
tar xzf "$W/sane.tar.gz" -C "$W"
(
  cd "$W/sane-backends-$SANE_VER"
  PKG_CONFIG_PATH="$BREW/opt/libusb/lib/pkgconfig:$BREW/opt/jpeg-turbo/lib/pkgconfig" \
  ./configure --prefix="$W/sane" --sysconfdir=/usr/local/etc/airsane \
    --disable-shared --enable-static BACKENDS=xerox_mfp \
    --with-usb --without-snmp --without-avahi --without-gphoto2 --without-v4l --without-systemd \
    --without-libcurl --without-poppler-glib --disable-locking --disable-nls \
    CFLAGS="$CFLAGS_COMMON -Wno-incompatible-function-pointer-types" \
    CPPFLAGS="-I$BREW/opt/jpeg-turbo/include" LDFLAGS="-L$BREW/opt/jpeg-turbo/lib" >"$W/sane-configure.log" 2>&1
  make -j"$(sysctl -n hw.ncpu)" >"$W/sane-make.log" 2>&1
  # The compiled-in config dir stays /usr/local/etc/airsane/sane.d; only the install
  # destination of the sample config files is redirected to a scratch dir.
  make install sysconfdir="$W/sane-etc" configdir="$W/sane-etc/sane.d" >"$W/sane-install.log" 2>&1
)
[ -f "$W/sane/lib/libsane.a" ] || { echo "libsane.a not built"; exit 1; }

echo "==> AirSane $AIRSANE_TAG (statically linked)"
git clone -q -c advice.detachedHead=false --depth 1 --branch "$AIRSANE_TAG" https://github.com/SimulPiscator/AirSane.git "$W/airsane"
mkdir -p "$W/static"
cp "$W/sane/lib/libsane.a" "$BREW/opt/jpeg-turbo/lib/libjpeg.a" "$BREW/opt/libpng/lib/libpng.a" \
   "$BREW/opt/libusb/lib/libusb-1.0.a" "$W/static/"
cmake -S "$W/airsane" -B "$W/airsane-build" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=$MINOS \
  -DCMAKE_CXX_FLAGS="-I$W/sane/include" \
  -DCMAKE_EXE_LINKER_FLAGS="-L$W/static -lz -lxml2 -framework IOKit -framework CoreFoundation -framework Security" \
  >"$W/airsane-cmake.log" 2>&1
make -C "$W/airsane-build" -j"$(sysctl -n hw.ncpu)" >"$W/airsane-make.log" 2>&1
if otool -L "$W/airsane-build/airsaned" | tail -n +2 | grep -vqE "^\s+/(usr/lib|System)/"; then
  echo "airsaned links non-system libraries:"; otool -L "$W/airsane-build/airsaned"; exit 1
fi

echo "==> Our tools"
clang $CFLAGS_COMMON -o "$W/scxpatch" "$REPO/scxpatch.c"
clang $CFLAGS_COMMON -o "$W/scxstatusfilter" "$REPO/scxstatusfilter.c" -framework IOKit -framework CoreFoundation

echo "==> Payloads"
PR="$W/root-printer"; SR="$W/root-scanner"
install -d "$PR/Library/Printers/Samsung/UPD/SCX3400Fix"
install -m 755 "$W/scxpatch" "$W/scxstatusfilter" "$PR/Library/Printers/Samsung/UPD/SCX3400Fix/"
install -m 755 "$REPO/uninstall.sh" "$PR/Library/Printers/Samsung/UPD/SCX3400Fix/uninstall-printer-fix.sh"

SHARE="$SR/usr/local/share/scx3400-airsane"
install -d "$SR/usr/local/sbin" "$SHARE/sane.d" "$SR/Library/LaunchDaemons"
install -m 755 "$W/airsane-build/airsaned" "$SR/usr/local/sbin/airsaned"
install -m 644 "$W/airsane/etc/access.conf" "$W/airsane/etc/ignore.conf" "$W/airsane/etc/options.conf" \
               "$W/airsane/etc/Gnome-scanner.png" "$SHARE/"
echo "xerox_mfp" > "$SHARE/sane.d/dll.conf"
install -m 644 "$W/sane-backends-$SANE_VER/backend/xerox_mfp.conf" "$SHARE/sane.d/"
install -m 755 "$REPO/uninstall-scanner.sh" "$SHARE/uninstall-scanner.sh"
install -m 644 "$HERE/org.simulpiscator.airsaned.plist" "$SR/Library/LaunchDaemons/"
for f in "$W/scxpatch" "$W/scxstatusfilter" "$SR/usr/local/sbin/airsaned"; do codesign -f -s - "$f" 2>/dev/null || true; done
codesign -f -s - "$PR/Library/Printers/Samsung/UPD/SCX3400Fix/scxpatch" "$PR/Library/Printers/Samsung/UPD/SCX3400Fix/scxstatusfilter"
codesign -f -s - "$SR/usr/local/sbin/airsaned"
chmod 755 "$HERE"/scripts/*/*

echo "==> Packages"
mkdir -p "$W/pkgs" "$OUT"
pkgbuild --root "$PR" --scripts "$HERE/scripts/printer" --identifier io.github.maurogs.scx3400.printer \
         --version "$VERSION" --install-location / "$W/pkgs/printer.pkg" >/dev/null
pkgbuild --root "$SR" --scripts "$HERE/scripts/scanner" --identifier io.github.maurogs.scx3400.scanner \
         --version "$VERSION" --install-location / "$W/pkgs/scanner.pkg" >/dev/null
sed "s/@VERSION@/$VERSION/g" "$HERE/distribution.xml" > "$W/distribution.xml"
PKG="$OUT/SCX-3400-macOS-arm-$VERSION.pkg"
productbuild --distribution "$W/distribution.xml" --resources "$HERE/resources" \
             --package-path "$W/pkgs" "$PKG" >/dev/null
shasum -a 256 "$PKG"
echo "Built $PKG"
