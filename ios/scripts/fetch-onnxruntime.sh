#!/usr/bin/env bash
# Puts Microsoft's ONNX Runtime for iOS into ios/Packages/OnnxRuntime/ (DECISIONS.md #151), for BirdNET+ V3.0.
#
#   bash ios/scripts/fetch-onnxruntime.sh            # downloads the NuGet package (160 MB)
#   ORT_NUPKG=/path/to/file.nupkg bash ios/scripts/fetch-onnxruntime.sh   # or uses one already downloaded
#
# Source: the official NuGet package Microsoft.ML.OnnxRuntime, the same version as the web app's onnxruntime-web
# (package.json). Microsoft's Swift package repository and its download host stopped working in November 2026, so
# the iOS framework comes from runtimes/ios/native/ in the NuGet package. The package's SHA-512 is pinned below
# (it is the hash nuget.org publishes for this version). The framework is a static library without a Swift module
# map; this script adds one to each slice. Not in git (46 MB per slice).
set -euo pipefail
VERSION="1.31.1"
SHA512_BASE64="QvE8+JyhEccfOL7Oz1m+cSXZGYd4QK7/BtsdoCan0eaF2qqgOSVDV/H7hN5D5JJGesJ5vINCDLDVdHLnO0xjJw=="
here="$(cd "$(dirname "$0")" && pwd)"
dest="$here/../Packages/OnnxRuntime"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

nupkg="${ORT_NUPKG:-}"
if [ -z "$nupkg" ]; then
  nupkg="$tmp/ort.nupkg"
  echo "Downloading Microsoft.ML.OnnxRuntime $VERSION from nuget.org (160 MB)"
  curl --proto '=https' --tlsv1.2 -fsSL --retry 3 -o "$nupkg" \
    "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$VERSION/microsoft.ml.onnxruntime.$VERSION.nupkg"
fi
actual="$(openssl dgst -sha512 -binary "$nupkg" | base64)"
if [ "$actual" != "$SHA512_BASE64" ]; then
  echo "The NuGet package's SHA-512 does not match the pinned one for $VERSION: not using it." >&2
  exit 1
fi

rm -rf "$dest/onnxruntime.xcframework"
unzip -p "$nupkg" runtimes/ios/native/onnxruntime.xcframework.zip > "$tmp/xcf.zip"
unzip -q "$tmp/xcf.zip" -d "$dest"
for fw in "$dest"/onnxruntime.xcframework/*/onnxruntime.framework; do
  mkdir -p "$fw/Modules"
  cat > "$fw/Modules/module.modulemap" <<'MAP'
framework module onnxruntime {
  header "onnxruntime_c_api.h"
  header "coreml_provider_factory.h"
  export *
}
MAP
done
echo "ONNX Runtime $VERSION for iOS is in ios/Packages/OnnxRuntime/onnxruntime.xcframework"
