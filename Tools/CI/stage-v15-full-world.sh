#!/bin/bash
# Stage the retained city and exact same-run venue inputs before XcodeGen.
set -euo pipefail

evidence_dir="${1:?world evidence directory required}"
: "${SCENE_ARTIFACT_ID:?same-run scene artifact required}"
: "${SCENE_ARTIFACT_DIGEST:?same-run scene archive digest required}"
mkdir -p "$evidence_dir"

python3 Tools/CI/stage-v15-retained-world.py Build/NativeWorld "$evidence_dir/retained-world.json"
python3 Tools/CI/stage-v15-scene-artifact.py \
  --artifact-id "$SCENE_ARTIFACT_ID" --digest "${SCENE_ARTIFACT_DIGEST#sha256:}" \
  --run-id "$GITHUB_RUN_ID" --commit "$GITHUB_SHA" \
  --destination Build/V15SceneConverted --receipt "$evidence_dir/scene-artifact.json"

for kind in retail aid care civic; do
  case "$kind" in
    retail) folder=V15RetailProps ;;
    aid) folder=V15AidProps ;;
    care) folder=V15CareProps ;;
    civic) folder=V15CivicProps ;;
  esac
  test ! -e "Build/NativeWorld/$folder"
  python3 Tools/CI/stage-v15-retail-props.py Build/V15SceneConverted/V15Scenes "Build/NativeWorld/$folder" "$kind"
done
python3 Tools/CI/analyze-v15-care-navigation.py Build/NativeWorld/V15CareProps
python3 Tools/CI/analyze-v15-civic.py Build/NativeWorld/V15CivicProps
rm -rf Build/V15SceneConverted

python3 - "$GITHUB_SHA" "$evidence_dir" <<'PY'
import json
from pathlib import Path
import runpy
import sys

commit, evidence = sys.argv[1], Path(sys.argv[2])
provenance = runpy.run_path("Tools/CI/v15-release-provenance.py")
members = [{"path": "NativeWorld/" + row["path"], "bytes": row["bytes"], "sha256": row["sha256"]}
           for row in provenance["inventory"](Path("Build/NativeWorld"))]
with (evidence / "staged-world-members.json").open("x", encoding="utf-8") as output:
    json.dump({"sourceCommit": commit, "members": members}, output, sort_keys=True, indent=2)
    output.write("\n")
PY
