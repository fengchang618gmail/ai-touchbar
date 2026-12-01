#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$root/Info.plist")"
"$root/build.sh"
mkdir -p "$root/dist"
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
ditto --norsrc --noextattr --noqtn "$root/build/Codex Touch Bar.app" "$staging/Codex Touch Bar.app"
ln -s /Applications "$staging/Applications"
cp "$root/Resources/使用说明.html" "$staging/先读我.html"
cp "$root/LICENSE" "$staging/LICENSE.txt"
codesign --verify --strict --deep "$staging/Codex Touch Bar.app"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  ditto -c -k --keepParent "$staging/Codex Touch Bar.app" "$staging/notary.zip"
  xcrun notarytool submit "$staging/notary.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$staging/Codex Touch Bar.app"
  rm "$staging/notary.zip"
fi
hdiutil create -volname "Codex Touch Bar" -srcfolder "$staging" -ov -format UDZO \
  "$root/dist/Codex-Touch-Bar-$version-universal.dmg"
python3 "$root/scripts/zip-app.py" "$staging/Codex Touch Bar.app" \
  "$root/dist/Codex-Touch-Bar-$version-universal.zip"
cd "$root/dist"
shasum -a 256 "Codex-Touch-Bar-$version-universal.dmg" "Codex-Touch-Bar-$version-universal.zip" > SHA256SUMS.txt
cat SHA256SUMS.txt
