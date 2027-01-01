#!/bin/bash
# Builds build/Notch.app. With --install, also copies it to ~/Applications and opens it. With --dmg, makes build/Notch.dmg to give to others.
set -euo pipefail
cd "$(dirname "$0")/.."

# Small code is quicker to load, and nothing in here is a long calculation.
swift build -c release --product Notch -Xswiftc -Osize
app=build/Notch.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Helpers"
cp "$(swift build -c release --show-bin-path)/Notch" "$app/Contents/MacOS/Notch"
# Half of it is names only a debugger needs.
strip "$app/Contents/MacOS/Notch"
# SwiftPM marks the app as made for the oldest macOS it runs on, and macOS then gives it that version's controls.
sdk=$(xcrun --sdk macosx --show-sdk-version)
xcrun vtool -set-build-version macos 14.0 "$sdk" -replace -output "$app/Contents/MacOS/Notch" "$app/Contents/MacOS/Notch"
# Runs inside the system's perl, which may ask for either kind.
clang -dynamiclib -fobjc-arc -Os -framework Foundation -framework ImageIO -framework CoreGraphics -arch arm64 -arch arm64e -mmacosx-version-min=14.0 Helper/media.m -o "$app/Contents/Frameworks/NotchMedia.dylib"
strip -x "$app/Contents/Frameworks/NotchMedia.dylib"
# Writes down calls. A program of its own, so none of it is in memory between them.
swift build -c release --package-path CallHelper -Xswiftc -Osize
cp "$(swift build -c release --package-path CallHelper --show-bin-path)/NotchCalls" "$app/Contents/Helpers/NotchCalls"
strip "$app/Contents/Helpers/NotchCalls"
mkdir -p "$app/Contents/Resources"
cp Helper/Icon/Notch.icns Helper/Shortcuts/*.shortcut "$app/Contents/Resources/"
# The licenses of what's inside go along with it.
licenses="$app/Contents/Resources/Licenses"
mkdir -p "$licenses/FluidAudio"
cp LICENSE "$licenses/Notch.txt"
cp -R CallHelper/.build/checkouts/FluidAudio/LICENSE CallHelper/.build/checkouts/FluidAudio/ThirdPartyLicenses "$licenses/FluidAudio/"
chmod -R u+w "$licenses"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.bihibar.notch</string>
    <key>CFBundleName</key><string>Notch</string>
    <key>CFBundleExecutable</key><string>Notch</string>
    <key>CFBundleIconFile</key><string>Notch</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.3</string>
    <key>CFBundleVersion</key><string>4</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>Notch listens when you ask it something or dictate, and to your side of a call you ask it to transcribe.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>Notch turns what you say into text.</string>
    <key>NSAudioCaptureUsageDescription</key><string>Notch transcribes the other side of a call when you ask it to.</string>
    <key>NSCalendarsFullAccessUsageDescription</key><string>Notch checks and adds events when you ask.</string>
    <key>NSLocationUsageDescription</key><string>Notch looks where you are when you ask about the weather, places nearby or the way somewhere.</string>
    <key>NSRemindersFullAccessUsageDescription</key><string>Notch adds reminders when you ask.</string>
    <key>NSAppleEventsUsageDescription</key><string>Notch controls Music and Spotify, and sends your replies to agents in Terminal, iTerm and Ghostty.</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# With a developer certificate macOS remembers permissions across rebuilds. Without one it asks again each time.
identity=$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development|Developer ID Application/ { print $2; exit }')
# An Apple Development certificate has its owner's email address in it, and other Macs don't trust it anyway.
if [ "${1:-}" = "--dmg" ]; then identity=; fi
codesign --force --sign "${identity:--}" "$app/Contents/Frameworks/NotchMedia.dylib" "$app/Contents/Helpers/NotchCalls"
codesign --force --sign "${identity:--}" "$app"

if [ "${1:-}" = "--install" ]; then
    pkill -x Notch || true
    mkdir -p ~/Applications
    rm -rf ~/Applications/Notch.app
    cp -R "$app" ~/Applications/
    open ~/Applications/Notch.app
    echo "Installed. Hover over the notch."
elif [ "${1:-}" = "--dmg" ]; then
    folder=$(mktemp -d)
    trap 'rm -rf "$folder"' EXIT
    cp -R "$app" "$folder/"
    ln -s /Applications "$folder/Applications"
    # How its window looks in Finder. Helper/Disk says how the two are made.
    mkdir "$folder/.background"
    cp Helper/Disk/window.jpg "$folder/.background/"
    cp Helper/Disk/layout "$folder/.DS_Store"
    hdiutil create -quiet -volname Notch -srcfolder "$folder" -fs HFS+ -format ULFO -ov build/Notch.dmg
    echo "Made build/Notch.dmg"
else
    echo "Built $app"
fi
