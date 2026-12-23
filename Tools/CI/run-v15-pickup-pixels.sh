#!/usr/bin/env bash
# Real Metal readback with the two exact same-run packs, no device/IPA.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${GITHUB_SHA:?commit required}"
: "${GITHUB_RUN_ID:?run required}"
: "${GH_TOKEN:?read-only Actions token required}"
: "${ROAD_ARTIFACT_ID:?road artifact ID required}"
: "${ROAD_ARTIFACT_DIGEST:?road archive digest required}"
: "${PICKUP_ARTIFACT_ID:?pickup artifact ID required}"
: "${PICKUP_ARTIFACT_DIGEST:?pickup archive digest required}"
mkdir -p Build/PickupPixelEvidence
receipt=Build/PickupPixelEvidence/PickupSimulatorInputs.json
curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
  "https://api.github.com/repos/Righteous1776/VeilLink-NYC/actions/runs/${GITHUB_RUN_ID}/artifacts?per_page=100" \
  -o Build/PickupPixelEvidence/artifacts.json
python3 Tools/CI/v15-pickup-simulator-inputs.py stage --repo . \
  --source-commit "$GITHUB_SHA" --run-id "$GITHUB_RUN_ID" --receipt "$receipt" \
  --artifacts-json Build/PickupPixelEvidence/artifacts.json \
  --road-id "$ROAD_ARTIFACT_ID" --road-sha256 "${ROAD_ARTIFACT_DIGEST#sha256:}" \
  --pickup-id "$PICKUP_ARTIFACT_ID" --pickup-sha256 "${PICKUP_ARTIFACT_DIGEST#sha256:}"
python3 Tests/Native/test-v15-pickup-review.py
python3 Tools/CI/verify-v15-pickup-review.py --workflow
brew list xcodegen >/dev/null 2>&1 || brew install xcodegen
python3 Tools/WorldCompiler/prepare-app-icon.py
xcodegen generate --spec project.yml
UDID=$(xcrun simctl list devices available -j | python3 -c 'import sys,json; d=json.load(sys.stdin)["devices"]; print(next(x["udid"] for k,v in reversed(list(d.items())) if ".iOS-" in k for x in v if x.get("isAvailable") and x["name"].startswith("iPhone")))')
# Run the unchanged real GPU test. Artifact membership is checked again
# against the actual built app, not the source-side staging directory.
xcodebuild -project VeilLinkNYC.xcodeproj -scheme NYCV10UI -configuration NativeRC \
  -destination "platform=iOS Simulator,id=$UDID" -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath Build/PickupPixelDerived -resultBundlePath Build/PickupPixel.xcresult \
  NYC_BUILD_COMMIT="$GITHUB_SHA" -only-testing:NYCV10UITests/V15PickupPixelUITests/testIntactPickupPixels test
python3 Tools/CI/v15-pickup-simulator-inputs.py finalize --repo . \
  --source-commit "$GITHUB_SHA" --run-id "$GITHUB_RUN_ID" --receipt "$receipt" \
  --app Build/PickupPixelDerived/Build/Products/NativeRC-iphonesimulator/VeilLinkNYC.app
