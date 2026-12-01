#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun clang -c -fobjc-arc "$root/Sources/SystemTouchBar.m" -o "$tmp/bridge.o"
sources=()
for path in "$root"/Sources/*.swift; do
  if [[ "$(basename "$path")" != main.swift ]]; then sources+=("$path"); fi
done
xcrun swiftc -import-objc-header "$root/Sources/SystemTouchBar.h" "${sources[@]}" "$root/Tests/main.swift" \
  "$tmp/bridge.o" -framework AppKit -framework ServiceManagement -lsqlite3 -o "$tmp/tests"
"$tmp/tests"
