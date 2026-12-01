#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$root/Info.plist")"
"$root/build.sh"
mkdir -p "$root/dist"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
ditto --norsrc --noextattr --noqtn "$root/build/ai-touchbar.app" "$staging/ai-touchbar.app"
ln -s /Applications "$staging/Applications"
cp "$root/Resources/使用说明.html" "$staging/先读我.html"
cp "$root/LICENSE" "$staging/LICENSE.txt"
codesign --verify --strict --deep "$staging/ai-touchbar.app"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --keepParent "$staging/ai-touchbar.app" "$staging/notary.zip"
  xcrun notarytool submit "$staging/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$staging/ai-touchbar.app"
  rm "$staging/notary.zip"
fi
hdiutil create -volname "ai-touchbar" -srcfolder "$staging" -ov -format UDZO \
  "$root/dist/ai-touchbar-$version-universal.dmg"
python3 "$root/scripts/zip-app.py" "$staging/ai-touchbar.app" \
  "$root/dist/ai-touchbar-$version-universal.zip"
cd "$root/dist"
shasum -a 256 "ai-touchbar-$version-universal.dmg" "ai-touchbar-$version-universal.zip" > SHA256SUMS.txt
cat SHA256SUMS.txt
