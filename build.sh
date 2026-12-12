#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$PWD/.build"
app="$PWD/PaneFold.app"
contents="$app/Contents"
mkdir -p "$work" "$contents/MacOS" "$contents/Resources"
flags=(-swift-version 5 -module-cache-path "$work/cache" -sdk "$(xcrun --sdk macosx --show-sdk-path)")
xcrun swiftc "${flags[@]}" Tools/DrawIcon.swift -o "$work/draw-icon"
"$work/draw-icon" "$contents/Resources/AppIcon.icns"
cp Resources/Info.plist "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
for arch in arm64 x86_64; do
    echo "Building PaneFold for ${arch}..."
    xcrun swiftc "${flags[@]}" -O -whole-module-optimization -target "$arch-apple-macos15.0" \
        Sources/*.swift -o "$work/PaneFold-$arch"
done
xcrun lipo -create "$work/PaneFold-arm64" "$work/PaneFold-x86_64" -output "$contents/MacOS/PaneFold"
codesign --force --sign "${CODE_SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "$app"
