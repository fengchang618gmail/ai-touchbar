#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ $# -ne 2 ]]; then
  echo "Usage: $0 OUTPUT_DIRECTORY LIVE_BRIDGE_STATUS_JSON" >&2
  exit 64
fi
output="$1"
status="$2"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Readme Preview.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$output"
cp "$root"/Resources/*.png "$app/Contents/Resources/"
cp "$root/Info.plist" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.codex.touchbar.readme-preview' "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleExecutable ReadmePreview' "$app/Contents/Info.plist"
cp "$root/scripts/readme-previews.swift" "$tmp/main.swift"
xcrun swiftc "$root/Sources/AgentCard.swift" "$root/Sources/Approvals.swift" \
  "$root/Sources/Models.swift" "$root/Sources/Usage.swift" "$tmp/main.swift" \
  -framework AppKit -framework ImageIO -framework UniformTypeIdentifiers -lsqlite3 -o "$app/Contents/MacOS/ReadmePreview"
"$app/Contents/MacOS/ReadmePreview" "$output" "$status"
