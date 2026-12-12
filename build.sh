#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
work="$PWD/.build"
# Pin a development identity per checkout without committing local credentials.
identity="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$identity" && -d .git ]]; then
    identity="$(git config --local --get panefold.signingIdentity || true)"
fi
identity="${identity:--}"
mkdir -p "$work"
stage="$(mktemp -d "$work/build.XXXXXXXX")"
app="$stage/PaneFold.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"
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
codesign --force --sign "$identity" "$app"
codesign --verify --strict --all-architectures "$app"

# Signing can fail if a key is locked or a certificate has expired. Only replace
# the previous build after the entire staged application passes verification.
target="$PWD/PaneFold.app"
if [[ "${1:-}" == "--stage-only" ]]; then
    echo "$app"
    exit 0
fi
if [[ -e "$target" ]]; then
    mv "$target" "$stage/previous"
fi
if ! mv "$app" "$target"; then
    if [[ -d "$stage/previous" ]]; then mv "$stage/previous" "$target"; fi
    exit 1
fi
echo "$target"
