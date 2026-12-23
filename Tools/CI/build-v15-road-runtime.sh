#!/usr/bin/env bash
# Rebuild original transport assets, qualify all existing road binding
# variants, and stage the four unchanged LOD2 runtime families.
# No downloaded conversion/binding result is trusted or needed.
set -euo pipefail
cd "$(dirname "$0")/../.."
: "${GITHUB_RUN_ID:?exact producer run required}"
: "${GITHUB_SHA:?exact producer checkout required}"
test "$(git rev-parse HEAD)" = "$GITHUB_SHA"
test "$(git -C staging rev-parse HEAD)" = 9687180c5d3c71562059e5bb9ef8c6aff6a208ec
mkdir -p Build
test ! -e Build/V15TransportSource
test ! -e Build/V15Transport
test ! -e Build/NativeWorld/V15RoadRuntime
npm ci --ignore-scripts --no-audit --no-fund
python3 Tools/CI/prepare-v15-transport.py staging/third_party/asset_staging Build/V15TransportSource
node Tools/CI/convert-v15-transport.mjs Build/V15TransportSource Build/V15Transport
swiftc Apps/NYC-iOS/NativeV8/NYCV14IndexedVehicle.swift Tests/Native/TransportAssetHarness/main.swift -o /tmp/v15-transport
/tmp/v15-transport Build/V15Transport
node Tools/CI/transcode-v15-transport.mjs Build/V15Transport
clang++ -std=c++20 -Wall -Wextra -Werror Tests/Native/RoadFleetProfileDump.cpp -o /tmp/v15-profile-dump
/tmp/v15-profile-dump > Build/V15RoadProfiles.json
/usr/bin/python3 Tools/CI/extend-v15-road-textures.py Build/V15Transport
swiftc -O Apps/NYC-iOS/NativeV8/NYCV14IndexedVehicle.swift Apps/NYC-iOS/NativeV8/NYCV14GPUTexture.swift Apps/NYC-iOS/NativeV8/NYCV14VehicleDrawPlan.swift Apps/NYC-iOS/NativeV8/NYCV15RoadAssetBinding.swift Tests/Native/RoadAssetBindingHarness/main.swift -o /tmp/v15-road-binding
/tmp/v15-road-binding Build/V15Transport Build/V15RoadProfiles.json Build/V15RoadBindingReport.json
python3 Tools/CI/stage-v15-road-runtime.py Build/V15Transport Build Build/NativeWorld/V15RoadRuntime "$GITHUB_RUN_ID" --producer-commit "$GITHUB_SHA"
recipe="$(python3 Tools/CI/v15-road-rebuild-provenance.py .)"
python3 Tools/CI/verify-v15-road-bundle.py Build/NativeWorld/V15RoadRuntime "$GITHUB_RUN_ID" --producer-commit "$GITHUB_SHA" --recipe-sha256 "$recipe"
swiftc -O Apps/NYC-iOS/NativeV8/NYCV14IndexedVehicle.swift Apps/NYC-iOS/NativeV8/NYCV14GPUTexture.swift Apps/NYC-iOS/NativeV8/NYCV14VehicleDrawPlan.swift Apps/NYC-iOS/NativeV8/NYCV15PickupReviewBudget.swift Apps/NYC-iOS/NativeV8/NYCV15PickupReviewPack.swift Apps/NYC-iOS/NativeV8/NYCV15RoadAssetBinding.swift Apps/NYC-iOS/NativeV8/NYCV15RoadResidency.swift Tests/Native/RoadRebuildHarness/main.swift -o /tmp/v15-road-rebuild-inventory
/tmp/v15-road-rebuild-inventory Build/NativeWorld/V15RoadRuntime "$GITHUB_SHA" "$GITHUB_RUN_ID"
