#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
export WEBP_PREFIX="${WEBP_PREFIX:-$(brew --prefix webp)}"
test -f "$WEBP_PREFIX/lib/libwebp.a" || { echo "Install webp with Homebrew." >&2; exit 1; }
jobs=${KEYLIGHT_BUILD_JOBS:-4}
if [ "${KEYLIGHT_SWIFTPM_NO_SANDBOX:-0}" = 1 ]; then
    swift build --disable-sandbox -c release -j "$jobs"
else
    swift build -c release -j "$jobs"
fi
app="$PWD/dist/Keylight.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Keylight "$app/Contents/MacOS/Keylight"
cp "$WEBP_PREFIX/COPYING" "$app/Contents/Resources/WebP-LICENSE.txt"
cp -R Resources/. "$app/Contents/Resources/"
cp scripts/toggle-dark-mode.sh "$app/Contents/Resources/"
iconwork=$(mktemp -d "${TMPDIR:-/tmp}/Keylight-icon.XXXXXX")
trap 'rm -rf "$iconwork"' EXIT
xcrun actool \
    --compile "$app/Contents/Resources" \
    --platform macosx \
    --minimum-deployment-target 26.0 \
    --app-icon Keylight \
    --output-partial-info-plist "$iconwork/icon-info.plist" \
    "$PWD/Assets/Keylight.icon" >/dev/null
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Keylight</string>
<key>CFBundleDisplayName</key><string>Keylight</string>
<key>CFBundleExecutable</key><string>Keylight</string>
<key>CFBundleIdentifier</key><string>com.alex.Keylight</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.32</string>
<key>CFBundleVersion</key><string>41</string>
<key>CFBundleIconFile</key><string>Keylight</string>
<key>CFBundleIconName</key><string>Keylight</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSAppleEventsUsageDescription</key><string>Keylight uses Finder to empty Trash after your confirmation and System Events for Toggle Dark Mode.</string>
</dict></plist>
PLIST
codesign --force --sign "${KEYLIGHT_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict --verbose=2 "$app"
