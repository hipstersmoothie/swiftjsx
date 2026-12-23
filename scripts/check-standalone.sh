#!/bin/sh
# Exports gadgets as Xcode projects ("Export as an App") and builds them as the App Store
# would (Release), against the engine in this checkout, to see that what's written compiles.
#
#   scripts/check-standalone.sh                       # everything, water, calculator
#   scripts/check-standalone.sh habits weather        # these, from miniapps/
#
# "everything" is a made-up gadget with as many widgets, toggles and actions as fit. The
# projects are left in build/standalone, to open and run. The first build compiles the
# engine (a few minutes); after that each takes seconds.
set -eu
cd "$(dirname "$0")/.."
OUT=$PWD/build/standalone
[ $# -gt 0 ] || set -- everything water calculator

# Projects of earlier runs (the engine's build, in dd, stays).
for project in "$OUT"/*/*.xcodeproj; do [ -e "$project" ] && rm -rf "$(dirname "$project")"; done
mkdir -p "$OUT/data"
echo '{"items":{},"pending":{}}' > "$OUT/data/gadget-data.json"
echo '{"secret":"mine"}' > "$OUT/data/localStorage.json"
GADGAT_EXPORT_TO=$OUT GADGAT_EXPORT=$(echo "$*" | tr ' ' ,) GADGAT_EXPORT_DATA=$OUT/data \
  swift test --filter writeProjectsToBuild > "$OUT/export.log" 2>&1 || { tail -20 "$OUT/export.log"; exit 1; }

failed=0
for project in "$OUT"/*/*.xcodeproj; do
  name=$(basename "$project" .xcodeproj)
  if xcodebuild build -project "$project" -scheme "$name" -configuration Release -derivedDataPath "$OUT/dd" \
      -destination 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGN_IDENTITY=- > "$OUT/$name.log" 2>&1; then
    app=$OUT/dd/Build/Products/Release-iphonesimulator/$name.app
    [ -f "$app/Gadget/manifest.json" ] || { echo "$name: no gadget in the app"; failed=1; }
    # What the person kept in it must never be in a build other people get.
    [ ! -e "$app/MyData" ] || { echo "$name: MyData is in the Release build"; failed=1; }
    [ -d "$OUT/$name/MyData" ] || { echo "$name: the project has no MyData, so that proved nothing"; failed=1; }
    echo "$name: builds"
  else
    echo "$name: failed ($OUT/$name.log)"
    grep -E "error:" "$OUT/$name.log" | sort -u | head -10
    failed=1
  fi
done
exit $failed
