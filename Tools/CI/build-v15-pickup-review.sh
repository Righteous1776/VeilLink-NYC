#!/usr/bin/env bash
# Consume this job's verified original transport conversion and road pack.
# Recreate both former graft candidates, native evidence, source previews and
# the intact (review-only) pack. Do not start another source conversion.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${GITHUB_RUN_ID:?exact run required}"
: "${GITHUB_SHA:?exact checkout required}"
test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
test -f Build/V15RoadProfiles.json
test -f Build/V15Transport/CONVERSION_MANIFEST.json
test -f Build/V15Transport/GPU/GPU_TEXTURE_MANIFEST.json
road=Build/NativeWorld/V15RoadRuntime
recipe="$(python3 Tools/CI/v15-road-rebuild-provenance.py .)"
python3 Tools/CI/verify-v15-road-bundle.py "$road" "$GITHUB_RUN_ID" \
  --producer-commit "$GITHUB_SHA" --recipe-sha256 "$recipe"
python3 Tests/Native/test-v15-pickup-graft.py
python3 Tests/Native/test-v15-pickup-review.py
python3 Tools/CI/test-v15-road-runtime-staging.py
python3 Tools/CI/test-v15-pickup-rebuild.py
python3 Tools/CI/graft-v15-pickup-wheels.py Build/V15Transport Build/V15RoadProfiles.json Build/PickupGraft
python3 Tools/CI/graft-v15-pickup-wheels.py Build/V15Transport Build/V15RoadProfiles.json Build/PickupGraftExact --exact
swiftc -O Apps/NYC-iOS/NativeV8/NYCV14IndexedVehicle.swift Apps/NYC-iOS/NativeV8/NYCV14GPUTexture.swift Apps/NYC-iOS/NativeV8/NYCV14VehicleDrawPlan.swift Tests/Native/PickupGraftHarness/main.swift -o /tmp/pickup-graft
/tmp/pickup-graft Build/PickupGraft Build/V15Transport/GPU/GPU_TEXTURE_MANIFEST.json
/tmp/pickup-graft Build/PickupGraftExact Build/V15Transport/GPU/GPU_TEXTURE_MANIFEST.json
python3 Tools/CI/render-v15-pickup-review.py Build/V15Transport Build/PickupGraft Build/PickupGraftExact Build/PickupReview
python3 Tools/CI/stage-v15-pickup-review.py Build/PickupGraftExact Build/V15Transport/GPU Build/PickupReviewPack \
  --run-id "$GITHUB_RUN_ID" --producer-commit "$GITHUB_SHA" --road-pack "$road"
python3 Tools/CI/verify-v15-pickup-review.py Build/PickupReviewPack \
  --run-id "$GITHUB_RUN_ID" --producer-commit "$GITHUB_SHA" --road-pack "$road"
swiftc -O Apps/NYC-iOS/NativeV8/NYCV14IndexedVehicle.swift Apps/NYC-iOS/NativeV8/NYCV14GPUTexture.swift Apps/NYC-iOS/NativeV8/NYCV14VehicleDrawPlan.swift Apps/NYC-iOS/NativeV8/NYCV15PickupReviewBudget.swift Apps/NYC-iOS/NativeV8/NYCV15PickupReviewPack.swift Apps/NYC-iOS/NativeV8/NYCV15RoadAssetBinding.swift Apps/NYC-iOS/NativeV8/NYCV15RoadResidency.swift Tests/Native/PickupReviewPackHarness/main.swift -o /tmp/pickup-review-pack
/tmp/pickup-review-pack Build/PickupReviewPack Build/V15RoadProfiles.json "$road"
