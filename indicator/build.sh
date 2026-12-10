#!/bin/bash
# usage: indicator/build.sh OUT: builds the menu-bar icon for Apple silicon and Intel, macOS 13 or later.
set -euo pipefail

out="${1:?usage: indicator/build.sh OUT}"
src="$(dirname "${BASH_SOURCE[0]}")/WakeUpJeffIndicator.swift"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -target "$arch-apple-macos13.0" "$src" -o "$tmp/$arch"
done
lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$out"
# Apple silicon won't run it unsigned. This needs no Apple account.
codesign --force --sign - "$out"
