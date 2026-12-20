#!/usr/bin/env bash
# Puts the bird models into the iPhone app and checks them (DECISIONS.md #149, #151). Not in git, as the web app's
# weights are not (#56, #133):
#   - BirdNET V2.4, the official TFLite models (CC BY-NC-SA 4.0, 66 MB), downloaded here;
#   - BirdNET+ V3.0, the web app's own files in models/birdnet-v3.0 (Apache 2.0, 182 MB), fetched by the web app's
#     scripts/fetch-model-v3.sh when they are not there yet, and copied under names that say which model they are.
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
if [ ! -f "$repo/models/birdnet-v3.0/audio.onnx" ] || [ ! -f "$repo/models/birdnet-v3.0/geo.onnx" ]; then
  bash "$repo/scripts/fetch-model-v3.sh"
fi
cp "$repo/models/birdnet-v3.0/audio.onnx" "$dest/birdnet-v3.0-audio.onnx"
cp "$repo/models/birdnet-v3.0/geo.onnx" "$dest/birdnet-v3.0-geo.onnx"
cp "$repo/public/models/birdnet-v3.0/labels.json" "$dest/birdnet-v3.0-labels.json"
cp "$repo/public/models/birdnet-v3.0/v24-names.json" "$dest/birdnet-v3.0-v24-names.json" # for importing web exports (#158)
(cd "$dest" && shasum -a 256 -c "$here/models.sha256")
