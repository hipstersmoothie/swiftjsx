#!/bin/bash
# Runs gadg.at on this Mac: the iPad app, as the App Store gives it to Apple silicon Macs
# ("Designed for iPad"). Builds it, wraps it as macOS wants an iOS app, and opens it.
#
#   scripts/mac.sh [arguments…]                 # e.g. scripts/mac.sh --demo-agent --new
#   SHOTS=/tmp/shots scripts/mac.sh --shots 6   # the window as a PNG after 6 s, then quits
#   NOBUILD=1 …                                 # what was built last time
#
# It needs an Apple Development certificate (TEAM: whose). Its data is its own container on
# this Mac, the App Store copy's too, so take care with one you use.
set -euo pipefail
cd "$(dirname "$0")/../Apps/Host"
TEAM="${TEAM:-PP9G8NL7E7}"
DD=build/dd-mac
APP=build/mac/gadgat.app

if [ -z "${NOBUILD:-}" ]; then
  xcodegen generate >/dev/null
  xcodebuild build -quiet -project Host.xcodeproj -scheme Host \
    -destination 'platform=macOS,arch=arm64,variant=Designed for iPad' \
    -derivedDataPath "$DD" DEVELOPMENT_TEAM="$TEAM" > build/mac.log 2>&1 \
    || { grep -E "error:" build/mac.log | sort -u | head -20; echo "build failed: Apps/Host/build/mac.log"; exit 1; }
fi
pkill -f "$APP/Wrapper/Host.app|/d/Wrapper/Host.app/Host" 2>/dev/null && sleep 1 || true
rm -rf "$APP"
mkdir -p "$APP/Wrapper"
cp -R "$DD/Build/Products/Debug-iphoneos/Host.app" "$APP/Wrapper/"
ln -s Wrapper/Host.app "$APP/WrappedBundle"

if [ -z "${SHOTS:-}" ]; then
  open -n "$APP" --args "$@"
  exit 0
fi
mkdir -p "$SHOTS"
OUT=$(mktemp)
open -n --stdout "$OUT" "$APP" --args "$@"
# As many pictures as there are waits after --shots.
want=0; counting=
for arg in "$@"; do
  case "$arg" in --shots) counting=1 ;; --*) counting= ;; *) if [ -n "$counting" ]; then want=$((want + 1)); fi ;; esac
done
for _ in $(seq 1 90); do
  [ "$(grep -c '^SHOT ' "$OUT" || true)" -ge "$want" ] && break
  sleep 1
done
n=0
while read -r _ png; do
  n=$((n + 1))
  echo "$png" | base64 -d > "$SHOTS/${NAME:-mac}-$n.png"
  echo "$SHOTS/${NAME:-mac}-$n.png"
done < <(grep '^SHOT ' "$OUT")
pkill -f "/d/Wrapper/Host.app/Host" 2>/dev/null || true
rm -f "$OUT"
[ "$n" -ge "$want" ]
