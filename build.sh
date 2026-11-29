#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

ROOT="$(pwd)"
DIST="$ROOT/dist"
APP="$DIST/LUTHFI WIRELES ERASE PASCODE V1.1 - REGISTRASI.app"
PKG="$DIST/LUTHFI WIRELES ERASE PASCODE V1.1 - REGISTRASI.pkg"

rm -rf "$APP" "$PKG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/tools" "$DIST"

echo "==> Building helper tools (universal: arm64 + x86_64)..."
if ! make CFLAGS="-fobjc-arc -fblocks -Wall -Wextra -arch arm64 -arch x86_64"; then
  echo "==> Universal tools failed; building for this Mac only."
  make CFLAGS="-fobjc-arc -fblocks -Wall -Wextra"
fi

make check

echo "==> Building app (universal: arm64 + x86_64)..."
if ! swift build -c release --arch arm64 --arch x86_64; then
  echo "==> Universal app failed; building for this Mac only."
  swift build -c release
fi

APPBIN="$ROOT/.build/apple/Products/Release/LuthfiEraseWireless"
if [ ! -f "$APPBIN" ]; then APPBIN="$ROOT/.build/release/LuthfiEraseWireless"; fi
if [ ! -f "$APPBIN" ]; then APPBIN="$(find "$ROOT/.build" -type f -name LuthfiEraseWireless | head -n 1)"; fi
if [ -z "${APPBIN:-}" ] || [ ! -f "$APPBIN" ]; then
  echo "ERROR: app binary not found"
  exit 1
fi

cp "$APPBIN" "$APP/Contents/MacOS/LuthfiEraseWireless"
echo "==> App architectures: $(lipo -archs "$APP/Contents/MacOS/LuthfiEraseWireless" 2>/dev/null || echo unknown)"

cp build/luthfi_probe build/luthfi_basicconfig build/luthfi_eacs build/luthfi_eacs_gui "$APP/Contents/Resources/tools/"
cp assets/logo.png "$APP/Contents/Resources/Logo.png"
cp assets/WhatsApp.png "$APP/Contents/Resources/WhatsApp.png"

ICONSET="$ROOT/.build/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
for S in 16 32 128 256 512; do
  D=$((S * 2))
  sips -z "$S" "$S" assets/logo.png --out "$ICONSET/icon_${S}x${S}.png" >/dev/null
  sips -z "$D" "$D" assets/logo.png --out "$ICONSET/icon_${S}x${S}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

printf "APPL????" > "$APP/Contents/PkgInfo"
cp resources/Info.app.plist "$APP/Contents/Info.plist"

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

PKGROOT="$ROOT/.build/pkgroot"
rm -rf "$PKGROOT"
mkdir -p "$PKGROOT"
cp -R "$APP" "$PKGROOT/"
pkgbuild --root "$PKGROOT" --identifier local.luthfi.eraserasepascode.registration --version 1.1 --install-location /Applications "$PKG"

echo ""
echo "DONE"
echo "File: $PKG"
echo "App architectures: $(lipo -archs "$APP/Contents/MacOS/LuthfiEraseWireless" 2>/dev/null || echo unknown)"
echo "How to use: read HOW-TO-USE.txt"
