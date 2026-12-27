#!/bin/bash
set -eu
cd "$(dirname "$0")"

version="${VERSION:-0.1.0}"
# Sparkle compares CFBundleVersion (strictly numeric dot-separated components for macOS).
build_number="${BUILD_NUMBER:-${version%%-*}}"
sparkle_version="2.11.1"
sparkle_dir=".build/deps/sparkle-${sparkle_version}"
sparkle_zip=".build/deps/sparkle-${sparkle_version}.zip"
sparkle_fw_src="${sparkle_dir}/Sparkle.xcframework/macos-arm64_x86_64"
app=".build/CodexBarCalendar.app"
feed_url="https://github.com/imanuragbanerjee/codexbar-calendar/releases/latest/download/appcast.xml"
sparkle_public_key="${SPARKLE_PUBLIC_KEY:-}"

rm -rf "$app" .build/AppIcon.iconset
mkdir -p "$app/Contents/MacOS" "$app/Contents/Helpers" "$app/Contents/Frameworks" "$app/Contents/Resources" .build/cache .build/AppIcon.iconset .build/deps

if [[ ! -d "${sparkle_fw_src}/Sparkle.framework" ]]; then
    echo "Downloading Sparkle ${sparkle_version}..."
    if [[ -f ".build/deps/sparkle.zip" ]]; then
        cp ".build/deps/sparkle.zip" "$sparkle_zip"
    else
        curl -fsSL "https://github.com/sparkle-project/Sparkle/releases/download/${sparkle_version}/Sparkle-for-Swift-Package-Manager.zip" -o "$sparkle_zip"
    fi
    rm -rf "$sparkle_dir"
    mkdir -p "$sparkle_dir"
    unzip -q "$sparkle_zip" -d "$sparkle_dir"
fi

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
    <string>${build_number}</string>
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
    <key>SUFeedURL</key>
    <string>${feed_url}</string>
    <key>SUPublicEDKey</key>
    <string>${sparkle_public_key}</string>
    <key>SUEnableAutomaticChecks</key>
    <true/>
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

echo "Embedding Sparkle.framework..."
ditto "${sparkle_fw_src}/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"

echo "Building CodexBarCalendar.app..."
swiftc -target arm64-apple-macos14.0 -module-cache-path .build/cache -O \
    -F "${sparkle_fw_src}" \
    -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks \
    Sources/Models.swift \
    Sources/EventPlanner.swift \
    Sources/CodexBarBridge.swift \
    Sources/CalendarStore.swift \
    Sources/SyncController.swift \
    Sources/Updater.swift \
    Sources/SettingsView.swift \
    Sources/App.swift \
    -o "$app/Contents/MacOS/CodexBarCalendar"

echo "Building CodexBarCalendarHook helper..."
swiftc -parse-as-library -target arm64-apple-macos14.0 -module-cache-path .build/cache -O \
    Sources/HookRelayMain.swift \
    -o "$app/Contents/Helpers/CodexBarCalendarHook"

identity="${CODEXBAR_CAL_SIGN_IDENTITY:--}"
sign_sparkle() {
    local fw="$app/Contents/Frameworks/Sparkle.framework/Versions/B"
    local args=("--force" "--sign" "$identity")
    if [[ "$identity" != "-" ]]; then
        args=("--force" "--options" "runtime" "--timestamp" "--sign" "$identity")
    fi
    codesign "${args[@]}" "${fw}/XPCServices/Installer.xpc"
    codesign "${args[@]}" --preserve-metadata=entitlements "${fw}/XPCServices/Downloader.xpc"
    codesign "${args[@]}" "${fw}/Autoupdate"
    codesign "${args[@]}" "${fw}/Updater.app"
    codesign "${args[@]}" "$app/Contents/Frameworks/Sparkle.framework"
}

if [[ "$identity" != "-" ]]; then
    sign_sparkle
    codesign --force --options runtime --timestamp --sign "$identity" "$app/Contents/Helpers/CodexBarCalendarHook"
    codesign --force --options runtime --timestamp --sign "$identity" --entitlements .build/Entitlements.plist "$app"
else
    sign_sparkle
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
