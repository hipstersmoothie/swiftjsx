#!/bin/sh
# Archives gadg.at (the app, its widgets and share extension) for the App Store and
# uploads it to TestFlight.
#
#   scripts/testflight.sh            # archive and upload
#   scripts/testflight.sh --archive  # archive only (build/testflight/gadgat.xcarchive)
#
# Signing is automatic for team PP9G8NL7E7, with the capabilities on (App Group,
# Associated Domains, HealthKit): Xcode registers the App IDs, turns those on and makes
# the distribution certificate and profiles. It needs either Xcode signed in to an
# account on the team (Xcode > Settings > Accounts), or an App Store Connect API key
# (Admin) in ASC_KEY_PATH (the .p8), ASC_KEY_ID and ASC_ISSUER_ID.
#
# The upload needs the app in App Store Connect first (Apps > + > New App, bundle ID
# at.gadg.app; the archive step registers it). The build number is the time, so every
# run uploads a new build of MARKETING_VERSION (project.yml). An upload has to be a commit
# that's on GitHub: "Export as an App" points the projects it makes at it.
set -eu
cd "$(dirname "$0")/../Apps/Host"

TEAM=PP9G8NL7E7
BUILD=$(date -u +%Y%m%d%H%M)
OUT=build/testflight
ARCHIVE=$OUT/gadgat.xcarchive

# Apps that people export get the engine from GitHub at this commit, so it has to be there,
# and has to be what's being built.
REVISION=$(git rev-parse HEAD)
if [ "${1:-}" != "--archive" ]; then
  [ -z "$(git status --porcelain)" ] || { echo "commit first: exported apps use the engine at HEAD, without your changes"; exit 1; }
  git fetch -q origin
  [ -n "$(git branch -r --contains "$REVISION")" ] || { echo "push first: exported apps get the engine from GitHub at $REVISION"; exit 1; }
fi

AUTH=""
if [ -n "${ASC_KEY_PATH:-}" ]; then
  AUTH="-authenticationKeyPath $ASC_KEY_PATH -authenticationKeyID $ASC_KEY_ID -authenticationKeyIssuerID $ASC_ISSUER_ID"
fi

xcodegen generate >/dev/null
rm -rf "$ARCHIVE"
mkdir -p "$OUT"
# shellcheck disable=SC2086
xcodebuild archive -project Host.xcodeproj -scheme Host -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -derivedDataPath "$OUT/dd" \
  -allowProvisioningUpdates $AUTH \
  DEVELOPMENT_TEAM=$TEAM CURRENT_PROJECT_VERSION="$BUILD" SWIFTJSX_REVISION="$REVISION" \
  GADGAT_ENTITLEMENTS=Host.entitlements GADGAT_WIDGET_ENTITLEMENTS=Widgets/Widgets.entitlements \
  GADGAT_SHARE_ENTITLEMENTS=Share/Share.entitlements > "$OUT/archive.log" 2>&1 \
  || { grep -E "error:" "$OUT/archive.log" | head -20; echo "archive failed: $OUT/archive.log"; exit 1; }
echo "archived build $BUILD: $ARCHIVE"
[ "${1:-}" = "--archive" ] && exit 0

cat > "$OUT/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
  <key>testFlightInternalTestingOnly</key><false/>
</dict>
</plist>
EOF
# shellcheck disable=SC2086
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -allowProvisioningUpdates $AUTH
echo "uploaded build $BUILD: it shows up in App Store Connect > TestFlight after processing (5-30 min)"
