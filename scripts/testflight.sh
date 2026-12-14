#!/bin/bash
# Archive Even and upload it to App Store Connect for TestFlight.
#   scripts/testflight.sh [build-number]
# The build number defaults to the current UTC time (YYYYMMDDHHMM), so every
# upload is newer than the last. App Store Connect rejects builds from beta
# Xcodes, so this uses the stable Xcode in EVEN_XCODE (default
# ~/Applications/Xcode-27.app). Signing and upload use the Apple account signed
# in to that Xcode (automatic signing with the local distribution certificate);
# the API key can't use cloud-managed certificates. After Apple finishes
# processing the build, run `node scripts/testflight-setup.mjs`.
set -euo pipefail
cd "$(dirname "$0")/.."

BUILD="${1:-$(date -u +%Y%m%d%H%M)}"
export DEVELOPER_DIR="${EVEN_XCODE:-$HOME/Applications/Xcode-27.app}/Contents/Developer"
AUTH=(-allowProvisioningUpdates)
OUT="build/testflight/$BUILD"
xcodebuild -version | head -1

(cd ios && xcodegen generate --quiet)
xcodebuild -project ios/Even.xcodeproj -scheme Even -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/Even.xcarchive" \
  CURRENT_PROJECT_VERSION="$BUILD" "${AUTH[@]}" archive | tail -5
xcodebuild -exportArchive -archivePath "$OUT/Even.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$OUT/export" "${AUTH[@]}" | tail -5
echo "Uploaded Even build $BUILD."
