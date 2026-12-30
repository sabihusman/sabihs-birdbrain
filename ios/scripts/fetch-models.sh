#!/usr/bin/env bash
# Puts the bird model into the iPhone app and checks it (DECISIONS.md #151, #231). Not in git, as the web app's
# weights are not (#56, #133): BirdNET+ V3.0, the web app's own files in models/birdnet-v3.0 (Apache 2.0, 182 MB), fetched by the web app's
#     scripts/fetch-model-v3.sh when they are not there yet, and copied under names that say which model they are.
#
#   bash ios/scripts/fetch-models.sh
#
# labels.json is the web app's V2.4 list: names only, so the migration map finds a bird by its older name (#222).
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
dest="$repo/ios/Birdbrain/Birdbrain/Models"
mkdir -p "$dest"
rm -f "$dest"/BirdNET_GLOBAL_6K_V2.4_*.tflite # V2.4 is no longer in the app
cp "$repo/public/models/birdnet-v2.4/labels.json" "$dest/labels.json"
if [ ! -f "$repo/models/birdnet-v3.0/audio.onnx" ] || [ ! -f "$repo/models/birdnet-v3.0/geo.onnx" ]; then
  bash "$repo/scripts/fetch-model-v3.sh"
fi
cp "$repo/models/birdnet-v3.0/audio.onnx" "$dest/birdnet-v3.0-audio.onnx"
cp "$repo/models/birdnet-v3.0/geo.onnx" "$dest/birdnet-v3.0-geo.onnx"
cp "$repo/public/models/birdnet-v3.0/labels.json" "$dest/birdnet-v3.0-labels.json"
cp "$repo/public/models/birdnet-v3.0/v24-names.json" "$dest/birdnet-v3.0-v24-names.json" # for importing web exports (#158)
(cd "$dest" && shasum -a 256 -c "$here/models.sha256")
