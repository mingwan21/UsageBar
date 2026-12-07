#!/bin/bash
# Builds UsageBar.app into ./build and signs it ad hoc.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release

APP=build/UsageBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/UsageBar "$APP/Contents/MacOS/UsageBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"

echo "built: $APP"
