#!/bin/sh
# The pictures of the examples in the library's gallery (Apps/Host/Host/Assets.xcassets/ExampleShots):
# runs the host app installed on a simulator with --example-shots, in light then dark, and
# makes an imageset of each (a dark appearance included). Each example runs fresh, with no data.
#
#   scripts/example-shots.sh <simulator udid> [example folder…]
set -e
DEV=${1:?usage: scripts/example-shots.sh <simulator udid> [example…]}
shift
cd "$(dirname "$0")/.."
OUT=Apps/Host/Host/Assets.xcassets/ExampleShots
DATA=$(xcrun simctl get_app_container "$DEV" at.gadg.app data)
WAS=$(xcrun simctl ui "$DEV" appearance)
rm -rf "$DATA/tmp/example-shots"

for look in light dark; do
  xcrun simctl ui "$DEV" appearance "$look"
  rm -f "$DATA/Documents/host.log"
  xcrun simctl launch --terminate-running-process "$DEV" at.gadg.app --example-shots "$@" >/dev/null
  printf '%s…' "$look"
  until grep -q "example-shots: wrote" "$DATA/Documents/host.log" 2>/dev/null; do sleep 2; done
  grep "example-shots" "$DATA/Documents/host.log" | sed 's/^/  /'
done
xcrun simctl ui "$DEV" appearance "$WAS"

mkdir -p "$OUT"
printf '{\n  "info" : { "author" : "xcode", "version" : 1 },\n  "properties" : { "provides-namespace" : false }\n}\n' > "$OUT/Contents.json"
for f in "$DATA"/tmp/example-shots/*.jpg; do
  name=$(basename "$f" .jpg)
  case $name in *-dark) continue ;; esac
  set="$OUT/shot-$name.imageset"
  rm -rf "$set" && mkdir -p "$set"
  # About 500 points wide at 2x: the gallery's cards are half the screen.
  sips -Z 1100 -s format jpeg -s formatOptions 68 "$f" --out "$set/light.jpg" >/dev/null
  dark=""
  if [ -f "${f%.jpg}-dark.jpg" ]; then
    sips -Z 1100 -s format jpeg -s formatOptions 68 "${f%.jpg}-dark.jpg" --out "$set/dark.jpg" >/dev/null
    dark=',
    { "appearances" : [ { "appearance" : "luminosity", "value" : "dark" } ], "filename" : "dark.jpg", "idiom" : "universal" }'
  fi
  cat > "$set/Contents.json" <<EOF
{
  "images" : [
    { "filename" : "light.jpg", "idiom" : "universal" }$dark
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
EOF
done
du -sh "$OUT"
