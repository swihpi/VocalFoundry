#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/Build-0.9.3/VocalFoundry.app"
if [[ "${1:-}" != --build ]] && pgrep -f "^$app/Contents/MacOS/VocalFoundry" >/dev/null; then
 osascript -e 'tell application id "ro.myprofile.VocalFoundry" to quit'
fi
swift build -c release --disable-sandbox -Xswiftc -module-cache-path -Xswiftc "$PWD/.cache"
if [[ ! -f Artwork.icns || script/icon.swift -nt Artwork.icns ]];then
 swift -module-cache-path "$PWD/.cache" script/icon.swift
 iconutil -c icns Artwork.iconset
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Engine"
cp .build/release/VocalFoundry "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
cp Artwork.icns "$app/Contents/Resources/"
cp Engine/*.py "$app/Contents/Resources/Engine/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ "${1:-}" == --build ]];then exit;fi
open -n "$app"
if [[ "${1:-}" == --verify ]];then sleep 3; pgrep -x VocalFoundry;fi
