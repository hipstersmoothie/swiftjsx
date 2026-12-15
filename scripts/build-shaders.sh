#!/bin/bash
# Compiles the built-in shader effects (Sources/SwiftJSX/Shaders/*.metal) into
# one metallib per SDK under Sources/SwiftJSX/Resources/shaders, which are
# committed, so building SwiftJSX doesn't need the Metal toolchain. Run after
# changing a shader. Needs: xcodebuild -downloadComponent MetalToolchain
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Sources/SwiftJSX/Shaders"
OUT="$ROOT/Sources/SwiftJSX/Resources/shaders"
TMP="$(mktemp -d)"
mkdir -p "$OUT"
for sdk in iphoneos iphonesimulator macosx; do
  case $sdk in
    iphoneos) target=air64-apple-ios18.0 ;;
    iphonesimulator) target=air64-apple-ios18.0-simulator ;;
    macosx) target=air64-apple-macos15.0 ;;
  esac
  airs=()
  for f in "$SRC"/*.metal; do
    air="$TMP/$sdk-$(basename "$f" .metal).air"
    xcrun -sdk $sdk metal -target $target -fno-fast-math -c "$f" -o "$air"
    airs+=("$air")
  done
  xcrun -sdk $sdk metallib "${airs[@]}" -o "$OUT/effects-$sdk.metallib"
done
rm -rf "$TMP"
ls -l "$OUT"
