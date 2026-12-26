#!/bin/bash
# Release-equivalent NativeRC simulator build and V15 P2/P4 evidence (no IPA).
# Mirrors the existing pinned-artifact staging used by the Apple SDK workflow:
# unsigned simulator build, resource checks, app evidence, preservation audit,
# effective settings audit, -O/-O2 harness regression and readiness report.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
REPO="Righteous1776/VeilLink-NYC"
API="https://api.github.com/repos/${REPO}"
APP="Build/V14NovaSDK/Build/Products/NativeRC-iphonesimulator/VeilLinkNYC.app"
mkdir -p Build/ReadinessLogs Build/NativeWorld

fetch_artifact_id() {
  local artifact_id="$1"
  local dest="$2"
  test ! -e "$dest" && test ! -L "$dest" || {
    echo "artifact destination already exists: $dest" >&2
    return 1
  }
  mkdir -p "$dest"
  curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
    "${API}/actions/artifacts/${artifact_id}/zip" -o "/tmp/nyc-artifact-${artifact_id}.zip"
  unzip -q -o "/tmp/nyc-artifact-${artifact_id}.zip" -d "$dest"
}

lookup_run_artifact() {
  local run_id="$1"
  local name="$2"
  curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
    "${API}/actions/runs/${run_id}/artifacts?per_page=100" | python3 -c '
import json, sys
want = sys.argv[1]
data = json.load(sys.stdin)
for row in data.get("artifacts", []):
    if row.get("name") == want and not row.get("expired"):
        print(row["id"])
        break
' "$name"
}

command -v xcodegen >/dev/null || brew install xcodegen

fetch_artifact_id 16676115842 Build/NativeWorld/V15AerospacePreview
fetch_artifact_id 16676157058 Build/NativeWorld/V15AerospaceExhibits
fetch_artifact_id 16711543698 Build/NativeWorld/V15ParkingMetal
python3 Tools/CI/verify-v15-parking-bundle.py Build/NativeWorld/V15ParkingMetal
fetch_artifact_id 16752101676 Build/NativeWorld/V15Walker
python3 Tools/CI/verify-v15-walker-pack.py Build/NativeWorld/V15Walker \
  --lock Tools/CI/v15-scenes-lock.json --receipt Build/WalkerBefore.json
echo "fce06d15804dbc93b2f6d171c2a9b9b806b9c0d21a0789f37f29c89760e31bfc  Build/WalkerBefore.json" | shasum -a 256 -c -

ROAD_RECEIPT=Build/RoadRuntimeStaging.json
: "${ROAD_ARTIFACT_ID:?same-workflow producer artifact ID required}"
: "${ROAD_ARTIFACT_DIGEST:?same-workflow producer archive digest required}"
# upload-artifact v4 returns SHA256; accept its optional "sha256:" prefix.
ROAD_ARTIFACT_DIGEST="${ROAD_ARTIFACT_DIGEST#sha256:}"
if ! curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
  "${API}/actions/runs/${GITHUB_RUN_ID}/artifacts?per_page=100" -o /tmp/road-artifacts.json; then
  echo "same-workflow road artifact listing API failed" >&2
  exit 1
fi
python3 Tools/CI/v15-road-runtime-staging.py stage --repo . \
  --source-commit "$GITHUB_SHA" --run-id "$GITHUB_RUN_ID" \
  --artifact-name NYC-V15-Road-Runtime-Rebuilt \
  --rebuilt-artifact-id "$ROAD_ARTIFACT_ID" --rebuilt-archive-digest "$ROAD_ARTIFACT_DIGEST" \
  --artifacts-json /tmp/road-artifacts.json \
  --destination Build/NativeWorld/V15RoadRuntime \
  --output "$ROAD_RECEIPT" | tee Build/ReadinessLogs/road-runtime-stage.log

RAIL_RECEIPT=Build/RailRuntimeStaging.json
: "${RAIL_ARTIFACT_ID:?same-workflow rail artifact ID required}"
: "${RAIL_ARTIFACT_DIGEST:?same-workflow rail archive digest required}"
: "${RAIL_CONVERSION_DIGEST:?same-workflow conversion receipt digest required}"
[[ "$RAIL_ARTIFACT_ID" =~ ^[0-9]+$ ]]
curl -fsSL -H "Authorization: Bearer ${GH_TOKEN}" -H "Accept: application/vnd.github+json" \
  "${API}/actions/artifacts/${RAIL_ARTIFACT_ID}" -o /tmp/rail-artifact.json
python3 Tools/CI/v15-rail-runtime-staging.py stage \
  --source-commit "$GITHUB_SHA" --run-id "$GITHUB_RUN_ID" \
  --conversion-manifest-digest "$RAIL_CONVERSION_DIGEST" \
  --artifact-id "$RAIL_ARTIFACT_ID" --archive-digest "${RAIL_ARTIFACT_DIGEST#sha256:}" \
  --metadata /tmp/rail-artifact.json --listing /tmp/road-artifacts.json \
  --root Build/NativeWorld/V15TransportRuntime --output "$RAIL_RECEIPT" \
  | tee Build/ReadinessLogs/rail-runtime-stage.log

fetch_artifact_id 16841158186 Build/NativeWorld/V15RegionalCandidate
fetch_artifact_id 16841087524 Build/RegionalEvidenceReceipt

python3 Tools/WorldCompiler/prepare-app-icon.py
xcodegen generate --spec project.yml
set -o pipefail
xcodebuild -project VeilLinkNYC.xcodeproj -scheme VeilLinkNYC -configuration NativeRC \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO NYC_BUILD_COMMIT="$GITHUB_SHA" \
  -derivedDataPath Build/V14NovaSDK build
python3 Tests/Native/check-rc-plist.py "$APP"

python3 Tools/CI/v15-static-resource-membership.py . --app "$APP" \
  --source-commit "$GITHUB_SHA" --output Build/StaticResourceEvidence.json
python3 Tools/CI/verify-v15-aerospace-preview.py "$APP/NativeWorld/V15AerospacePreview"
python3 Tools/CI/verify-v15-aerospace-preview.py "$APP/NativeWorld/V15AerospaceExhibits" exhibits
python3 Tools/CI/verify-v15-parking-bundle.py "$APP/NativeWorld/V15ParkingMetal"
python3 Tools/CI/verify-v15-walker-pack.py "$APP/NativeWorld/V15Walker" \
  --lock Tools/CI/v15-scenes-lock.json --receipt Build/WalkerAfter.json
cmp Build/WalkerBefore.json Build/WalkerAfter.json
python3 Tools/CI/v15-road-runtime-staging.py finalize --repo . \
  --source-commit "$GITHUB_SHA" --app "$APP" --receipt "$ROAD_RECEIPT" \
  --output "$ROAD_RECEIPT" | tee Build/ReadinessLogs/road-runtime-finalize.log
python3 Tools/CI/v15-rail-runtime-staging.py finalize \
  --source-commit "$GITHUB_SHA" --run-id "$GITHUB_RUN_ID" \
  --conversion-manifest-digest "$RAIL_CONVERSION_DIGEST" \
  --app "$APP" --receipt "$RAIL_RECEIPT" --output "$RAIL_RECEIPT" \
  | tee Build/ReadinessLogs/rail-runtime-finalize.log
ROAD_STATUS="$(python3 -c 'import json; print(json.load(open("Build/RoadRuntimeStaging.json"))["status"])')"
test "$ROAD_STATUS" = "staged-verified"
echo "road_runtime_staged=1 road_runtime_status=staged-verified"

args=()
if [ -d "$APP.dSYM" ]; then
  args+=(--dsym "$APP.dSYM")
fi
python3 Tools/CI/v15-audit-app-evidence.py "$APP" --source-commit "$GITHUB_SHA" \
  "${args[@]}" \
  --region Build/NativeWorld/V15RegionalCandidate \
  --region-receipt Build/RegionalEvidenceReceipt/receipt.json \
  --require-predictive-v2 --require-installed-region \
  --region-producer-run 49458105456 \
  --region-artifact-id 16841158186 --region-receipt-artifact-id 16841087524 \
  --output-dir Build/ActualAppEvidence

python3 Tools/CI/test-v15-package-input-inventory.py 2>&1 | tee Build/ReadinessLogs/package-input-inventory-selftest.log
python3 Tools/CI/test-v15-prepack-estimate.py 2>&1 | tee Build/ReadinessLogs/prepack-estimate-selftest.log
python3 Tools/CI/test-v15-resource-closure-model.py 2>&1 | tee Build/ReadinessLogs/resource-closure-selftest.log
python3 Tools/CI/test-v15-rail-runtime-staging.py 2>&1 | tee Build/ReadinessLogs/rail-staging-selftest.log
python3 Tools/CI/test-v15-road-runtime-staging.py 2>&1 | tee Build/ReadinessLogs/road-staging-selftest.log
python3 Tools/CI/test-v15-road-rebuild.py 2>&1 | tee Build/ReadinessLogs/road-rebuild-selftest.log
python3 Tools/CI/test-v15-release-equivalent-regression.py 2>&1 | tee Build/ReadinessLogs/regression-tool-selftest.log
world_inventory=()
prepack_scope=()
if [ -f Build/FullWorldEvidence/staged-world-members.json ]; then
  world_inventory+=(--world-staging Build/FullWorldEvidence/staged-world-members.json)
  prepack_scope+=(--require-tracked-world)
  bash Tools/CI/check-v15-offline-world-bundle.sh "$APP" "$GITHUB_SHA" Build/FullWorldEvidence/offline-readback.json
fi
python3 Tools/CI/v15-package-input-inventory.py --repo . --app "$APP" \
  --app-evidence-dir Build/ActualAppEvidence --source-commit "$GITHUB_SHA" \
  --rail-staging "$RAIL_RECEIPT" "${world_inventory[@]}" \
  --output Build/PackageInputInventory.json | tee Build/ReadinessLogs/package-input-inventory.log
prepack_status=0
python3 Tools/CI/v15-prepack-estimate.py --app-evidence-dir Build/ActualAppEvidence \
  --source-commit "$GITHUB_SHA" --package-inventory Build/PackageInputInventory.json \
  "${prepack_scope[@]}" --output Build/PrepackEstimate.json \
  | tee Build/ReadinessLogs/prepack-estimate.log || prepack_status=$?

python3 Tools/CI/test-v15-preservation-audit.py | tee Build/ReadinessLogs/preservation-selftest.log
python3 Tools/CI/test-v15-protection-readiness.py | tee Build/ReadinessLogs/readiness-selftest.log
python3 Tools/CI/audit-v15-preservation.py . --source-commit "$GITHUB_SHA" \
  --output Build/PreservationAudit.json | tee Build/ReadinessLogs/preservation-audit.log

xcodebuild -project VeilLinkNYC.xcodeproj -scheme VeilLinkNYC -configuration NativeRC \
  -sdk iphonesimulator CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  NYC_BUILD_COMMIT="$GITHUB_SHA" -showBuildSettings -json > Build/ReleaseSettingsRaw.json
python3 Tools/CI/v15-release-settings.py Build/ReleaseSettingsRaw.json \
  --source-commit "$GITHUB_SHA" --configuration NativeRC --platform iphonesimulator \
  --output Build/ReleaseSettingsAudit.json | tee Build/ReadinessLogs/release-settings.log

python3 Tools/CI/v15-release-equivalent-regression.py --repo . \
  --source-commit "$GITHUB_SHA" --output Build/ReleaseEquivalentRegression.json \
  | tee Build/ReadinessLogs/release-regression.log

python3 Tools/CI/v15-protection-readiness.py --repo . --app "$APP" \
  --app-evidence-dir Build/ActualAppEvidence --source-commit "$GITHUB_SHA" \
  --preservation Build/PreservationAudit.json \
  --settings Build/ReleaseSettingsAudit.json \
  --regression Build/ReleaseEquivalentRegression.json \
  --road-staging Build/RoadRuntimeStaging.json \
  --output Build/ProtectionReadiness.json | tee Build/ReadinessLogs/protection-readiness.log
exit "$prepack_status"
