#!/bin/sh
# Run on macOS with Xcode installed. No device or running overlay is required.
set -eu
cd "$(dirname "$0")/.."
mac=mac-native/OverlayMac
ipad=ipad-app/IpadOverlay
tmp="$(mktemp -d)"
trap 'rm -f "$tmp/eraser-test"; rmdir "$tmp"' EXIT

xcrun swiftc -swift-version 5 -parse-as-library \
    -target "$(uname -m)-apple-macos14.0" \
    "$ipad/Canvas/StrokeJournal.swift" \
    "$mac"/Wire/*.swift "$mac"/Ink/*.swift "$mac"/Support/*.swift \
    "$mac/AppState.swift" "$mac/OverlayCanvasView.swift" \
    "$mac/OverlayWindow.swift" "$mac/PairPanel.swift" \
    tests/EraserRegression.swift -o "$tmp/eraser-test"
"$tmp/eraser-test"
