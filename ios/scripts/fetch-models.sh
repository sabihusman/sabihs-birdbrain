#!/usr/bin/env bash
# Downloads the official BirdNET V2.4 TFLite models into the iPhone app (DECISIONS.md #149) and checks them.
# They are not in git (CC BY-NC-SA 4.0 weights, 66 MB), as the web app's weights are not (#56).
#
#   bash ios/scripts/fetch-models.sh
#
# Source: birdnet-team/BirdNET-Analyzer at tag v1.5.1, the tag the web app's TF.js models come from (#1).
# The species list is the web app's own public/models/birdnet-v2.4/labels.json, copied so both apps use one list.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
dest="$repo/ios/Birdbrain/Birdbrain/Models"
base="https://raw.githubusercontent.com/birdnet-team/BirdNET-Analyzer/v1.5.1/birdnet_analyzer/checkpoints/V2.4"
mkdir -p "$dest"
for f in BirdNET_GLOBAL_6K_V2.4_Model_FP32.tflite BirdNET_GLOBAL_6K_V2.4_MData_Model_V2_FP16.tflite; do
  if [ ! -f "$dest/$f" ]; then
    echo "Downloading $f"
    curl -fL --retry 3 -o "$dest/$f.part" "$base/$f"
    mv "$dest/$f.part" "$dest/$f"
  fi
done
cp "$repo/public/models/birdnet-v2.4/labels.json" "$dest/labels.json"
(cd "$dest" && shasum -a 256 -c "$here/models.sha256")
