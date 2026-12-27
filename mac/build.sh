#!/bin/bash
# Builds "PurrKeep Helper.app" for Apple silicon and Intel Macs, plus a zip to share.
# Usage: mac/build.sh <output folder>
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "${1:?output folder}"
out=$(cd "$1" && pwd)
app="$out/PurrKeep Helper.app"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/AppIcon.iconset"
for arch in arm64 x86_64; do
  goarch=${arch/x86_64/amd64}
  (cd helper && CGO_ENABLED=0 GOOS=darwin GOARCH=$goarch go build -trimpath -ldflags="-s -w" -o "$work/helper-$arch" .)
  xcrun -sdk macosx swiftc -O -parse-as-library -target "$arch-apple-macos14.0" \
    mac/PurrKeepHelper.swift App/PurrKeep/Views/CatFace.swift -o "$work/app-$arch"
done
for size in 16 32 128 256 512; do
  sips -z $size $size mac/icon.png --out "$work/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) mac/icon.png --out "$work/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done

rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp mac/Info.plist "$app/Contents/Info.plist"
lipo -create "$work"/app-* -output "$app/Contents/MacOS/PurrKeep Helper"
lipo -create "$work"/helper-* -output "$app/Contents/MacOS/purrkeep-helper"
iconutil -c icns "$work/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"

# Signed for this build only ("-"). Set SIGN_IDENTITY to a Developer ID to sign it properly.
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app/Contents/MacOS/purrkeep-helper"
codesign --force --options runtime --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --deep --strict "$app"

rm -f "$out/PurrKeep-Helper.zip"
ditto -c -k --keepParent "$app" "$out/PurrKeep-Helper.zip"
echo "Built $app"
