#!/usr/bin/env zsh
# Build Handzoff.app from the SPM package (Command Line Tools only, no Xcode needed)
# Version: HANDZOFF_VERSION env var, or git describe, or "dev"
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${HANDZOFF_VERSION:-$(git describe --tags --always 2>/dev/null || echo dev)}"

# The linker records the deployment target as the SDK version unless told
# otherwise, and macOS then runs the app in compatibility mode: no Liquid
# Glass toolbars, no scroll edge blur under them. Name the real SDK.
SDK_VERSION="$(xcrun --show-sdk-version)"
swift build -c release \
  -Xlinker -platform_version -Xlinker macos -Xlinker 13.0 -Xlinker "$SDK_VERSION"

APP="Handzoff.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/handzoff-app "$APP/Contents/MacOS/Handzoff"
[[ -f build/AppIcon.icns ]] && cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat >"$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>dev.kain.handzoff</string>
    <key>CFBundleName</key>
    <string>Handzoff</string>
    <key>CFBundleDisplayName</key>
    <string>Handzoff</string>
    <key>CFBundleExecutable</key>
    <string>Handzoff</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${VERSION}</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>dev.kain.handzoff</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>handzoff</string>
            </array>
        </dict>
    </array>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
EOF

codesign --force --sign - "$APP"
echo "built: $(pwd)/$APP (version ${VERSION})"
echo "run:   open $APP"
