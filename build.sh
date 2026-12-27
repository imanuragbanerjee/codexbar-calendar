#!/bin/bash
set -eu
cd "$(dirname "$0")"

version="${VERSION:-0.1.0}"
app=".build/CodexBarCalendar.app"
rm -rf "$app" .build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Resources" .build/cache .build/AppIcon.iconset

echo "Generating AppIcon.icns..."
swift -module-cache-path .build/cache Scripts/Icon.swift .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.anurag.CodexBarCalendar</string>
    <key>CFBundleName</key>
    <string>CodexBar Calendar</string>
    <key>CFBundleDisplayName</key>
    <string>CodexBar Calendar</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleShortVersionString</key>
    <string>${version}</string>
    <key>CFBundleExecutable</key>
    <string>CodexBarCalendar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon.icns</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSCalendarsUsageDescription</key>
    <string>CodexBar Calendar creates and updates quota reset and 5-hour window events in a dedicated calendar.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>CodexBar Calendar creates and updates quota reset and 5-hour window events in a dedicated calendar.</string>
</dict>
</plist>
PLIST

cat > .build/Entitlements.plist <<'ENTITLEMENTS'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>com.apple.security.personal-information.calendars</key>
    <true/>
</dict>
</plist>
ENTITLEMENTS

echo "Building CodexBarCalendar.app..."
swiftc -target arm64-apple-macos14.0 -module-cache-path .build/cache -O \
    Sources/Models.swift \
    Sources/EventPlanner.swift \
    Sources/CodexBarBridge.swift \
    Sources/CalendarStore.swift \
    Sources/SyncController.swift \
    Sources/SettingsView.swift \
    Sources/App.swift \
    -o "$app/Contents/MacOS/CodexBarCalendar"

echo "Building CodexBarCalendarHook helper..."
swiftc -parse-as-library -target arm64-apple-macos14.0 -module-cache-path .build/cache -O \
    Sources/HookRelayMain.swift \
    -o "$app/Contents/Helpers/CodexBarCalendarHook"

identity="${CODEXBAR_CAL_SIGN_IDENTITY:--}"
if [[ "$identity" != "-" ]]; then
    codesign --force --options runtime --timestamp --sign "$identity" "$app/Contents/Helpers/CodexBarCalendarHook"
    codesign --force --options runtime --timestamp --sign "$identity" --entitlements .build/Entitlements.plist "$app"
else
    codesign --force --sign - "$app/Contents/Helpers/CodexBarCalendarHook"
    codesign --force --sign - --entitlements .build/Entitlements.plist "$app"
fi
codesign --verify --strict --deep "$app"

echo "Built: $PWD/$app"

if [[ "${1:-}" == "release" ]]; then
    archive=".build/CodexBarCalendar-${version}-arm64.zip"
    rm -f "$archive"
    ditto -c -k --keepParent "$app" "$archive"
    echo "Archive: $PWD/$archive"
    echo -n "SHA256:  "
    shasum -a 256 "$archive" | awk '{print $1}'
fi
