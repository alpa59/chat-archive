#!/bin/bash
# Builds, signs and checks dist/Chat Archive.app
set -euo pipefail
cd "$(dirname "$0")/.."

app="dist/Chat Archive.app"

swift build -c release --product ChatArchive
program="$(swift build -c release --show-bin-path)/ChatArchive"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp packaging/Info.plist "$app/Contents/Info.plist"
cp "$program" "$app/Contents/MacOS/ChatArchive"
codesign --force --sign - --entitlements packaging/ChatArchive.entitlements "$app"

entitlements="$(codesign -d --entitlements - --xml "$app" 2>/dev/null)"
if [[ "$entitlements" == *com.apple.security.network* ]]; then
    echo "error: the app has a network entitlement" >&2
    exit 1
fi

"$app/Contents/MacOS/ChatArchive" --self-check
