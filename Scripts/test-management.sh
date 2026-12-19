#!/bin/bash
# Exercise real quit requests only on the two throwaway applications launched by the test.
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d "${TMPDIR:-/tmp}/pulse-fixture.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
contents="$stage/PulseFixture.app/Contents"
mkdir -p "$contents/MacOS"
cat > "$stage/main.swift" <<'SWIFT'
import AppKit
let app = NSApplication.shared
app.setActivationPolicy(.regular)
DispatchQueue.main.asyncAfter(deadline: .now() + 20) { NSApp.terminate(nil) }
app.run()
SWIFT
cat > "$contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PulseFixture</string>
<key>CFBundleIdentifier</key><string>local.pulse.disposable</string>
<key>CFBundleName</key><string>PulseFixture</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
swiftc "$stage/main.swift" -o "$contents/MacOS/PulseFixture"
codesign --force --sign - "$stage/PulseFixture.app"
PULSE_TEST_FIXTURE="$stage" swift test "$@"
