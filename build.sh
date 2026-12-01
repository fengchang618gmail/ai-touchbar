#!/bin/bash
set -euo pipefail
project_dir="$(cd "$(dirname "$0")" && pwd)"
output_dir="${1:-$project_dir/build}"
app="$output_dir/Codex Touch Bar.app"
build_dir="$(mktemp -d)"
trap 'rm -rf "$build_dir"' EXIT
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$project_dir"/Resources/*.png "$app/Contents/Resources/"
cp "$project_dir"/Resources/*.icns "$app/Contents/Resources/"
cp "$project_dir"/Resources/*.html "$app/Contents/Resources/"
cp "$project_dir/Info.plist" "$app/Contents/Info.plist"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
# Build both CPU slices. End users do not need Xcode, Python, Homebrew, or Rosetta.
for arch in ${ARCHS:-arm64 x86_64}; do
  xcrun clang -c -O2 -fobjc-arc -arch "$arch" -isysroot "$sdk" -mmacosx-version-min=13.0 \
    "$project_dir/Sources/SystemTouchBar.m" -o "$build_dir/SystemTouchBar-$arch.o"
  xcrun swiftc -O -sdk "$sdk" -target "$arch-apple-macosx13.0" \
    -import-objc-header "$project_dir/Sources/SystemTouchBar.h" \
    "$project_dir"/Sources/*.swift "$build_dir/SystemTouchBar-$arch.o" \
    -framework AppKit -framework ServiceManagement -lsqlite3 -o "$build_dir/CodexTouchBar-$arch"
done
xcrun lipo -create "$build_dir"/CodexTouchBar-* -output "$app/Contents/MacOS/CodexTouchBar"
codesign --force --options runtime --sign "${CODE_SIGN_IDENTITY:--}" "$app"
printf '%s\n' "$app"
