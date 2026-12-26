#!/bin/bash
# Reuse the runtime's startup gate and Apple pack reader on a compiled app.
set -euo pipefail
APP="${1:?compiled simulator app required}"
SOURCE="${2:?exact source commit required}"
REPORT="${3:?report path required}"
SRC=Apps/NYC-iOS/NativeV8
OUT="$(mktemp -d "${REPORT}.tmp.XXXXXXXX")"
trap 'rm -r "$OUT"' EXIT
swiftc -O -D V15_NATIVE_PACK_REPLAY \
  "$SRC/NYCV13OfflineAssets.swift" "$SRC/NYCV8ChunkTypes.swift" "$SRC/NYCV8LinePack.swift" \
  Tests/Native/OfflineWorldBundleHarness/main.swift -o "$OUT/readback"
"$OUT/readback" --app "$APP" "$SOURCE" > "$OUT/report.json"
mv "$OUT/report.json" "$REPORT"
