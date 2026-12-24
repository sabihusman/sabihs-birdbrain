#!/usr/bin/env bash
# Builds Birdbrain for TestFlight and uploads it to App Store Connect (DECISIONS.md #214).
#
#   bash ios/scripts/upload-testflight.sh --check     # everything but the upload: leaves a signed .ipa
#   bash ios/scripts/upload-testflight.sh             # and uploads it
#   ARCHIVE=/path/to/Birdbrain.xcarchive bash ios/scripts/upload-testflight.sh   # uses an archive already built
#
# Before each upload raise CURRENT_PROJECT_VERSION in the app and the widget: Apple takes a build number once.
# Xcode must be signed in with the developer account. OUT is where the build goes (default: a new temporary folder).
#
# Two libraries need a correction Apple's upload check asks for, made in the archive (the export signs them again):
#  - ONNX Runtime is a static library; the small framework Xcode embeds for it is built for the app's iOS version,
#    while Microsoft's Info.plist names an older one. The two must agree.
#  - LiteRT also carries an arm64e copy built with an old SDK, which Apple refuses. The app is arm64 and never uses it.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
destination="upload"
[ "${1:-}" = "--check" ] && destination="export"
OUT="${OUT:-$(mktemp -d)}"
mkdir -p "$OUT"

archive="$OUT/Birdbrain.xcarchive"
if [ -n "${ARCHIVE:-}" ]; then
  [ "$ARCHIVE" = "$archive" ] || ditto "$ARCHIVE" "$archive"
else
  echo "Building (log: $OUT/archive.log)"
  xcodebuild archive -project "$here/../Birdbrain/Birdbrain.xcodeproj" -scheme Birdbrain -configuration Release \
    -destination "generic/platform=iOS" -archivePath "$archive" -derivedDataPath "$OUT/dd" \
    -allowProvisioningUpdates > "$OUT/archive.log" 2>&1
fi

app="$archive/Products/Applications/Birdbrain.app"
ort="$app/Frameworks/onnxruntime.framework"
litert="$app/Frameworks/CLiteRT.framework/CLiteRT"
minos="$(xcrun vtool -arch arm64 -show-build "$ort/onnxruntime" | awk '$1 == "minos" { print $2 }')"
[ -n "$minos" ] || { echo "Could not read ONNX Runtime's iOS version" >&2; exit 1; }
plutil -replace MinimumOSVersion -string "$minos" "$ort/Info.plist"
if lipo -archs "$litert" | grep -qw arm64e; then lipo "$litert" -remove arm64e -output "$litert"; fi
echo "Version $(plutil -extract CFBundleShortVersionString raw "$app/Info.plist") build $(plutil -extract CFBundleVersion raw "$app/Info.plist"); ONNX Runtime iOS $minos; LiteRT $(lipo -archs "$litert")"

cat > "$OUT/options.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>$destination</string>
<key>signingStyle</key><string>automatic</string>
</dict></plist>
PLIST
echo "Signing, then: $destination (log: $OUT/$destination.log)"
if ! xcodebuild -exportArchive -archivePath "$archive" -exportPath "$OUT/$destination" \
  -exportOptionsPlist "$OUT/options.plist" -allowProvisioningUpdates > "$OUT/$destination.log" 2>&1; then
  grep "error:" "$OUT/$destination.log" >&2
  exit 1
fi
echo "Done: $destination"
