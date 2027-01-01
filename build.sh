#!/bin/zsh
# Builds "Calendar Widget.app" into ./build. Needs only the Command Line Tools.
#   ./build.sh          for this Mac
#   ./build.sh --share  for Apple silicon and Intel, zipped into ./dist
set -e
cd "${0:A:h}"
APP="build/Calendar Widget.app"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS"
cat > "$APP/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.calendar-widget</string>
<key>CFBundleName</key><string>Calendar Widget</string>
<key>CFBundleExecutable</key><string>CalendarWidget</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSUIElement</key><true/>
<key>NSLocationUsageDescription</key><string>Finds the local forecast. Only a rounded location is sent to the weather service.</string>
<key>NSLocationWhenInUseUsageDescription</key><string>Finds the local forecast. Only a rounded location is sent to the weather service.</string>
<key>NSAppleEventsUsageDescription</key><string>Lists your recent notes and saves new ones to Apple Notes.</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>local.calendar-widget</string><key>CFBundleURLSchemes</key><array><string>calendar-widget</string></array></dict></array>
<key>NSCalendarsFullAccessUsageDescription</key><string>Shows your events on the desktop calendar.</string>
<key>NSRemindersFullAccessUsageDescription</key><string>Shows reminders due on the selected day and lets you tick them off.</string>
</dict></plist>
P
BIN="$APP/Contents/MacOS/CalendarWidget"
if [[ "$1" == --share ]]; then ARCHS=(arm64 x86_64); else ARCHS=($(uname -m)); fi
for A in $ARCHS; do swiftc -O -swift-version 5 -target "$A-apple-macosx15.0" Sources/*.swift -o "build/bin-$A" & PIDS+=($!); done
for P in $PIDS; do wait $P; done
lipo -create build/bin-${^ARCHS} -output "$BIN"
# A stable local certificate keeps macOS permissions across rebuilds; without it, sign ad hoc.
ID=$(security find-certificate -c "Calendar Widget Local Signing" -Z 2>/dev/null | awk '/SHA-1/{print $3}')
codesign --force --sign "${ID:--}" "$APP"
echo "Built $APP"
if [[ "$1" == --share ]]; then
  mkdir -p dist
  ditto -c -k --keepParent "$APP" "dist/Calendar Widget.zip"
  echo "Zipped dist/Calendar Widget.zip"
fi
