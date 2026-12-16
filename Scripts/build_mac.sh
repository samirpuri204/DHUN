#!/bin/zsh
# Dựng bản macOS: biên dịch, lắp .app, ký ad-hoc, (tuỳ chọn) nén .zip và mở app.
#   Scripts/build_mac.sh            → build/DHUN.app
#   Scripts/build_mac.sh --install  → dựng xong rồi mở app
#   Scripts/build_mac.sh --zip      → dựng xong rồi nén build/DHUN-mac.zip
set -e
cd "$(dirname "$0")/.."

APP=build/DHUN.app
BIN=.build/release/DHUN

echo "→ kiểm tra bản dịch (l10n)"
python3 Scripts/l10n.py check

echo "→ dựng Resources/en.lproj/Localizable.strings"
python3 Scripts/en_strings.py > /dev/null

echo "→ biên dịch bản release (universal)"
swift build -c release --arch arm64 --arch x86_64 2>&1 | tail -3
[ -x "$BIN" ] || { echo "✗ không thấy $BIN"; exit 1; }

echo "→ lắp $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/DHUN"
cp -R Resources/en.lproj Resources/vi.lproj "$APP/Contents/Resources/"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
[ -f build/AppIcon.icns ] && cp build/AppIcon.icns "$APP/Contents/Resources/"
[ -d Resources/Songs ] && cp -R Resources/Songs "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>vi</string>
    <key>CFBundleDisplayName</key><string>DHUN</string>
    <key>CFBundleExecutable</key><string>DHUN</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>np.samirpuri.dhun</string>
    <key>CFBundleLocalizations</key><array><string>vi</string><string>en</string></array>
    <key>CFBundleName</key><string>DHUN</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.music</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>© 2026 Samir Puri · samirpuri.com.np</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST

echo "→ ký ad-hoc"
codesign --force --deep --sign - "$APP" 2>&1 | tail -1

if [[ "$*" == *--zip* ]]; then
  echo "→ nén build/DHUN-mac.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" build/DHUN-mac.zip
  ls -lh build/DHUN-mac.zip
fi

echo "✓ xong: $APP"

if [[ "$*" == *--install* ]]; then
  pkill -x DHUN 2>/dev/null || true
  sleep 1
  cp -Rc "$APP" /Applications/DHUN.app
  open /Applications/DHUN.app
  echo "✓ đã cài /Applications/DHUN.app"
fi
