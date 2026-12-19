#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-release}
swift build -c "$mode"
# File providers can reattach Finder metadata in Documents. Sign in a clean staging folder.
stage=$(mktemp -d "${TMPDIR:-/tmp}/pulse.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Pulse.app"
mkdir -p .build/Pulse.iconset
swift Scripts/Icon.swift
iconutil -c icns .build/Pulse.iconset -o .build/Pulse.icns
mkdir -p "$app/Contents/"{MacOS,Resources}
cp ".build/$mode/Pulse" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp .build/Pulse.icns Resources/Stats-LICENSE.txt "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
mkdir -p dist
ditto --norsrc "$app" dist/Pulse.app
ditto -c -k --norsrc --keepParent "$app" dist/Pulse.zip
codesign --verify dist/Pulse.app
echo "Built dist/Pulse.app and dist/Pulse.zip"
